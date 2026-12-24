/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

class LayoutManagerDelegate: NSObject, NSLayoutManagerDelegate {
  /// The space this delegate adds to the top of the document's first line
  /// fragment — inside its used rect — so the first block's spacing-before
  /// occupies real layout space. That fragment's glyphs start this far below
  /// its used rect's top. Zero for layout managers this delegate doesn't lay out.
  static func firstLineFragmentSpacingBefore(in layoutManager: NSLayoutManager) -> CGFloat {
    guard layoutManager.delegate is LayoutManagerDelegate,
      let textStorage = layoutManager.textStorage,
      textStorage.length > 0,
      let paragraphStyle = textStorage.attribute(
        .paragraphStyle,
        at: 0,
        effectiveRange: nil
      ) as? NSParagraphStyle
    else { return 0 }
    return paragraphStyle.paragraphSpacingBefore
  }

  /// Where the letters of a line stand that is higher than they are. TextKit would put all of the extra height above them.
  private static func centredBaseline(forGlyphRange glyphRange: NSRange, in layoutManager: NSLayoutManager, textStorage: NSTextStorage) -> CGFloat? {
    let characterRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
    guard characterRange.length > 0,
      let lineHeight = AttributeUtils.coerceCGFloat(textStorage.attribute(.fixedLineHeight, at: characterRange.location, effectiveRange: nil))
    else { return nil }

    var font: PlatformFont?
    textStorage.enumerateAttribute(.font, in: characterRange) { value, _, _ in
      if let value = value as? PlatformFont, value.pointSize > font?.pointSize ?? 0 { font = value }
    }
    return font.map { (lineHeight - $0.lineHeight) / 2 + $0.ascender }
  }

  func layoutManager(
    _ layoutManager: NSLayoutManager,
    shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<CGRect>,
    lineFragmentUsedRect: UnsafeMutablePointer<CGRect>,
    baselineOffset: UnsafeMutablePointer<CGFloat>,
    in textContainer: NSTextContainer,
    forGlyphRange glyphRange: NSRange
  ) -> Bool {
    guard let textStorage = layoutManager.textStorage,
      textStorage.length > 0
    else { return false }

    var changed = false

    if let baseline = Self.centredBaseline(forGlyphRange: glyphRange, in: layoutManager, textStorage: textStorage) {
      baselineOffset.pointee = baseline
      changed = true
    }

    if glyphRange.location == 0 {
      let spacingBefore = Self.firstLineFragmentSpacingBefore(in: layoutManager)
      if spacingBefore != 0 {
        lineFragmentRect.pointee.size.height += spacingBefore
        lineFragmentUsedRect.pointee.size.height += spacingBefore
        baselineOffset.pointee += spacingBefore
        changed = true
      }
    }

    if glyphRange.upperBound == layoutManager.numberOfGlyphs,
      let terminalBlock = (textStorage as? TextStorage)?.terminalBlockLayout,
      !terminalBlock.isEmpty,
      let blockLevelAttributes = terminalBlock.attributes
    {
      let spacingAfter =
        blockLevelAttributes.marginBottom
        + blockLevelAttributes.paddingBottom
      if spacingAfter != 0 {
        lineFragmentRect.pointee.size.height += spacingAfter
        lineFragmentUsedRect.pointee.size.height += spacingAfter
        changed = true
      }
    }

    if let textStorage = textStorage as? TextStorage, !textStorage.placedSpaces.isEmpty,
      let characterRange = Range(layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil))
    {
      let height = textStorage.spaceHeight(endingIn: characterRange)
      if height != 0 {
        lineFragmentRect.pointee.size.height += height
        changed = true
      }
    }

    return changed
  }

  func layoutManager(
    _ layoutManager: NSLayoutManager,
    didCompleteLayoutFor textContainer: NSTextContainer?,
    atEnd layoutFinishedFlag: Bool
  ) {
    (layoutManager as? LayoutManager)?.didCompleteLayoutPass(
      layoutFinished: layoutFinishedFlag
    )
  }

  func layoutManager(
    _ layoutManager: NSLayoutManager,
    shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
    properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
    characterIndexes: UnsafePointer<Int>,
    font: PlatformFont,
    forGlyphRange glyphRange: NSRange
  ) -> Int {

    guard let textStorage = layoutManager.textStorage else {
      fatalError()
    }

    let incomingGlyphsLength = glyphRange.length
    let firstCharIndex = characterIndexes[0]
    let lastCharIndex = characterIndexes[glyphRange.length - 1]
    let charactersRange = NSRange(location: firstCharIndex, length: lastCharIndex - firstCharIndex + 1)

    var operationRanges: [(range: NSRange, operation: TextTransform)] = []
    var hasOperations = false

    textStorage.enumerateAttribute(.textTransform, in: charactersRange, options: []) { attributeValue, range, _ in
      let transform = TextTransform(rawValue: attributeValue as? String ?? TextTransform.none.rawValue) ?? .none
      operationRanges.append((range: range, operation: transform))
      if transform != .none {
        hasOperations = true
      }
    }

    // bail if no operations. Returning 0 tells NSLayoutManager to use its default implementation
    if hasOperations == false {
      return 0
    }

    var operationResults: [(glyphs: [CGGlyph], properties: [NSLayoutManager.GlyphProperty], characterIndexes: [Int])] = []
    var bufferLength = 0
    var locationWithinIncomingGlyphsRange = 0

    let textStorageString = textStorage.string as NSString
    let ctFont = font as CTFont

    for operationRange in operationRanges {
      // derive the end location for the current string range in terms of the passed in glyph range
      var glyphSubrangeEnd = locationWithinIncomingGlyphsRange + operationRange.range.length // start the search here, it can't be less than that
      while glyphSubrangeEnd <= incomingGlyphsLength {
        let nextCharIndex = characterIndexes[glyphSubrangeEnd + 1]
        if !operationRange.range.contains(nextCharIndex) {
          break
        }
        glyphSubrangeEnd += 1
      }
      let glyphSubrangeLength = glyphSubrangeEnd - locationWithinIncomingGlyphsRange

      if operationRange.operation == .none {
        // copy the original glyphs from the input to this method
        let newGlyphs = Array(UnsafeBufferPointer(start: glyphs + locationWithinIncomingGlyphsRange, count: glyphSubrangeLength))
        let newProperties = Array(UnsafeBufferPointer(start: properties + locationWithinIncomingGlyphsRange, count: glyphSubrangeLength))
        let newCharIndexes = Array(UnsafeBufferPointer(start: characterIndexes + locationWithinIncomingGlyphsRange, count: glyphSubrangeLength))

        operationResults.append((glyphs: newGlyphs, properties: newProperties, characterIndexes: newCharIndexes))
        bufferLength += glyphSubrangeLength
      } else {
        // We now have a transform to do. Do it one character at a time in order to keep our character mapping accurate.
        textStorageString.enumerateSubstrings(in: operationRange.range, options: .byComposedCharacterSequences) { substring, substringRange, enclosingRange, _ in
          guard let substring else {
            return
          }

          // first check if we are one half of a composed character
          let composedNormalisedRange = textStorageString.rangeOfComposedCharacterSequence(at: substringRange.location)
          if composedNormalisedRange != substringRange {
            // for this case, we can't upper or lower case _half_ a character.
            operationResults.append(
              (
                glyphs: [CGGlyph](repeating: CGGlyph(0), count: substringRange.length),
                properties: [NSLayoutManager.GlyphProperty](repeating: .null, count: substringRange.length),
                characterIndexes: Array(substringRange.location...(substringRange.location + substringRange.length))
              ))
            bufferLength += substringRange.length
            return
          }

          // upper case the character
          let modifiedSubstring = operationRange.operation == .lowercase ? substring.lowercased() : substring.uppercased()

          // iterate through this _new_ string, in case upper casing it resulted in more than one composed character
          (modifiedSubstring as NSString).enumerateSubstrings(
            in: NSRange(location: 0, length: modifiedSubstring.lengthAsNSString()),
            options: .byComposedCharacterSequences
          ) { innerSubstring, innerSubstringRange, innerEnclosingRange, _ in
            guard let innerSubstring else {
              return
            }

            // Generate glyphs for the character
            let utf16 = Array(innerSubstring.utf16)
            var newGlyphs = [CGGlyph](repeating: 0, count: utf16.count)
            CTFontGetGlyphsForCharacters(ctFont, utf16, &newGlyphs, utf16.count) // if failure, glyph array will be empty as desired

            // build up our best guess at the glyph properties!
            var newProperties = [NSLayoutManager.GlyphProperty](repeating: .init(rawValue: 0), count: utf16.count)
            if let firstChar = innerSubstring.first, firstChar.isWhitespace {
              // checking the first char for whitespace is a reasonable approximation, because we don't expect there to be more than one character here
              newProperties = [NSLayoutManager.GlyphProperty](repeating: .elastic, count: utf16.count)
            }
            if utf16.count > 1 {
              for i in 1..<utf16.count {
                // Since we're expecting one character here (even in terms of our modified capitalised string), any extra points will be non base characters.
                newProperties[i] = .nonBaseCharacter
              }
            }

            // fill in character indexes incrementing based on substringRange (which is in terms of original string locations).
            var newCharIndexes = [Int](repeating: 0, count: newGlyphs.count)
            for i in 0..<substringRange.length {
              newCharIndexes[i] = i + substringRange.location
            }
            // If we have extra glyphs, repeat the last character index.
            if substringRange.length < newGlyphs.count {
              for i in substringRange.length..<newGlyphs.count {
                newCharIndexes[i] = substringRange.upperBound
              }
            }

            operationResults.append((glyphs: newGlyphs, properties: newProperties, characterIndexes: newCharIndexes))
            bufferLength += newGlyphs.count
          }
        }
      }
      locationWithinIncomingGlyphsRange += glyphSubrangeLength
    }

    let sumGlyphs = operationResults.flatMap { $0.glyphs }
    let sumProps = operationResults.flatMap { $0.properties }
    let sumCharacterIndexes = operationResults.flatMap { $0.characterIndexes }

    var fail = false
    sumGlyphs.withUnsafeBufferPointer { sumGlyphsBuffer in
      sumProps.withUnsafeBufferPointer { sumPropsBuffer in
        sumCharacterIndexes.withUnsafeBufferPointer { sumCharsBuffer in
          guard let sumGlyphsBaseAddress = sumGlyphsBuffer.baseAddress,
            let sumPropsBaseAddress = sumPropsBuffer.baseAddress,
            let sumCharsBaseAddress = sumCharsBuffer.baseAddress
          else {
            fail = true
            return
          }
          layoutManager.setGlyphs(sumGlyphsBaseAddress, properties: sumPropsBaseAddress, characterIndexes: sumCharsBaseAddress, font: font, forGlyphRange: NSRange(location: glyphRange.location, length: bufferLength))
        }
      }
    }

    return fail == true ? 0 : bufferLength
  }
}
