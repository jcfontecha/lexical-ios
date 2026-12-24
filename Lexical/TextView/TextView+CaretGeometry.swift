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

/// Where the caret stands, from the letters around it rather than from TextKit's lines.
extension TextView {
  internal func fontMetricsCaretRect(
    atCharacterOffset cursorLocation: Int,
    defaultRect: CGRect,
    usesDefaultVerticalMetrics: Bool = false
  ) -> CGRect {
    // AppKit has these as optionals.
    let layoutManager: NSLayoutManager? = layoutManager, textContainer: NSTextContainer? = textContainer
    guard let textStorage = textStorage as? TextStorage, let layoutManager, let textContainer else { return defaultRect }
    return Self.fontMetricsCaretRect(
      atCharacterOffset: cursorLocation,
      defaultRect: defaultRect,
      usesDefaultVerticalMetrics: usesDefaultVerticalMetrics,
      textStorage: textStorage,
      layoutManager: layoutManager,
      textContainer: textContainer,
      textContainerInset: containerInsets)
  }

  internal static func fontMetricsCaretRect(
    atCharacterOffset cursorLocation: Int,
    defaultRect: CGRect,
    usesDefaultVerticalMetrics: Bool = false,
    textStorage: NSTextStorage,
    layoutManager: NSLayoutManager,
    textContainer: NSTextContainer,
    textContainerInset: PlatformEdgeInsets
  ) -> CGRect {
    guard let characterLocation = caretAttributeLocation(for: cursorLocation, text: textStorage.string as NSString),
          let font = textStorage.attribute(.font, at: characterLocation, effectiveRange: nil) as? PlatformFont else {
      return defaultRect
    }

    var rect = defaultRect
    rect.size.height = font.lineHeight

    let glyphLocation = min(characterLocation, max(textStorage.length - 1, 0))
    guard textStorage.length > 0, glyphLocation >= 0 else {
      return verticallyCenter(rect, in: defaultRect, minimumY: textContainerInset.top)
    }

    layoutManager.ensureLayout(for: textContainer)
    let glyphIndex = layoutManager.glyphIndexForCharacter(at: glyphLocation)
    guard glyphIndex < layoutManager.numberOfGlyphs else {
      return verticallyCenter(rect, in: defaultRect, minimumY: textContainerInset.top)
    }

    // Walks every paragraph above the caret, so only when it is needed.
    func fallbackLineMidY() -> CGFloat {
      caretLineMidY(
        atCharacterOffset: cursorLocation,
        characterLocation: characterLocation,
        textStorage: textStorage)
    }
    rect.origin.x = caretX(
      atCharacterOffset: cursorLocation,
      characterLocation: characterLocation,
      glyphIndex: glyphIndex,
      textStorage: textStorage,
      layoutManager: layoutManager,
      textContainer: textContainer,
      textContainerInset: textContainerInset,
      fallbackX: rect.origin.x)
    let text = textStorage.string as NSString
    let letters: ClosedRange<CGFloat>?
    if cursorLocation >= textStorage.length, isLineBoundary(text.character(at: textStorage.length - 1)) {
      let attributes = (textStorage as? TextStorage)?.extraLineFragmentAttributes ?? [:]
      letters = layoutManager.letterHeightInExtraLine(
        attributes: attributes[.font] != nil ? attributes : textStorage.attributes(at: characterLocation, effectiveRange: nil))
    } else {
      letters = layoutManager.letterHeight(at: characterLocation)
    }
    if let letters {
      rect.origin.y = textContainerInset.top + letters.lowerBound
      rect.size.height = letters.upperBound - letters.lowerBound
    } else {
      rect.origin.y = textContainerInset.top + max(fallbackLineMidY() - rect.height / 2, 0)
    }
    return rect
  }

  private static func caretLineMidY(
    atCharacterOffset cursorLocation: Int,
    characterLocation: Int,
    textStorage: NSTextStorage
  ) -> CGFloat {
    let text = textStorage.string as NSString
    guard text.length > 0 else { return 0 }

    let targetLineStart = lineStartLocation(containing: cursorLocation, text: text)
    var lineStart = 0
    var y: CGFloat = 0

    while lineStart < targetLineStart {
      let lineEnd = nextLineBoundary(startingAt: lineStart, text: text)
      y += lineAdvance(
        atCharacterLocation: max(lineStart, min(lineEnd, text.length - 1)),
        textStorage: textStorage)
      lineStart = min(lineEnd + 1, text.length)
    }

    if targetLineStart > 0 {
      let paragraphStyle = textStorage.attribute(.paragraphStyle, at: characterLocation, effectiveRange: nil) as? NSParagraphStyle
      y += paragraphStyle?.paragraphSpacingBefore ?? 0
    }

    y += (textStorage as? TextStorage)?.spaceHeight(endingIn: 0..<targetLineStart) ?? 0

    let currentLineHeight = lineHeight(
      atCharacterLocation: characterLocation,
      textStorage: textStorage)
    return y + currentLineHeight / 2
  }

  private static func nextLineBoundary(startingAt startLocation: Int, text: NSString) -> Int {
    var location = max(startLocation, 0)
    while location < text.length {
      if isLineBoundary(text.character(at: location)) {
        return location
      }
      location += 1
    }
    return text.length
  }

  private static func lineAdvance(atCharacterLocation characterLocation: Int, textStorage: NSTextStorage) -> CGFloat {
    // Vertical advance per laid-out line, matching how TextKit positions the
    // next line fragment. TextKit places each fragment at the previous
    // fragment's used origin + lineHeight + lineSpacing (always) + paragraphSpacing
    // (when crossing a paragraph boundary). The previous version of this
    // method omitted lineSpacing, so the fallback caret math disagreed with
    // the rendered TextKit position by `lineSpacing` per intervening line.
    // When the caret rect for an empty/anchored block switched between the
    // TextKit usedRect path and this fallback path (e.g. as ZWSP anchors
    // were inserted/elided between successive Enter presses), the caret
    // appeared to jump up or down by N * lineSpacing — perceived as a
    // glitchy cursor on Enter.
    let paragraphStyle = textStorage.attribute(.paragraphStyle, at: characterLocation, effectiveRange: nil) as? NSParagraphStyle
    return lineHeight(atCharacterLocation: characterLocation, textStorage: textStorage)
      + (paragraphStyle?.lineSpacing ?? 0)
      + (paragraphStyle?.paragraphSpacing ?? 0)
  }

  private static func lineHeight(atCharacterLocation characterLocation: Int, textStorage: NSTextStorage) -> CGFloat {
    let font = textStorage.attribute(.font, at: characterLocation, effectiveRange: nil) as? PlatformFont
    let paragraphStyle = textStorage.attribute(.paragraphStyle, at: characterLocation, effectiveRange: nil) as? NSParagraphStyle
    return max(font?.lineHeight ?? LexicalConstants.defaultFont.lineHeight, paragraphStyle?.minimumLineHeight ?? 0)
  }

  private static func caretX(
    atCharacterOffset cursorLocation: Int,
    characterLocation: Int,
    glyphIndex: Int,
    textStorage: NSTextStorage,
    layoutManager: NSLayoutManager,
    textContainer: NSTextContainer,
    textContainerInset: PlatformEdgeInsets,
    fallbackX: CGFloat
  ) -> CGFloat {
    let text = textStorage.string as NSString
    let paragraphStyle = textStorage.attribute(.paragraphStyle, at: characterLocation, effectiveRange: nil) as? NSParagraphStyle
    let lineStartX = textContainerInset.left + textContainer.lineFragmentPadding + (paragraphStyle?.firstLineHeadIndent ?? 0)

    if cursorLocation <= 0 {
      return lineStartX
    }

    let targetOffset = min(max(cursorLocation, 0), textStorage.length)
    let hardLineStart = lineStartLocation(containing: targetOffset, text: text)

    // Find the start of the *visual* line containing the caret. A paragraph
    // can wrap into multiple visual lines without any hard line-break
    // character; if we measure the prefix from the paragraph's hard line
    // start the caret on the second visual line is offset by the full
    // first-line width and lands off-screen. Ask TextKit for the actual
    // line fragment instead.
    var visualLineStart = hardLineStart
    if textStorage.length > 0, glyphIndex >= 0, glyphIndex < layoutManager.numberOfGlyphs {
      var lineFragmentGlyphRange = NSRange(location: 0, length: 0)
      _ = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &lineFragmentGlyphRange)
      if lineFragmentGlyphRange.length > 0 {
        let lineCharacterRange = layoutManager.characterRange(forGlyphRange: lineFragmentGlyphRange, actualGlyphRange: nil)
        // The visual line start sits inside (or equal to) the hard line
        // start, never before it.
        visualLineStart = max(visualLineStart, lineCharacterRange.location)
      }
    }

    // Pick the right indent: paragraphs apply `firstLineHeadIndent` to their
    // first visual line and `headIndent` to subsequent (soft-wrapped) visual
    // lines. Quotes and similar blocks rely on this to keep wrapped text
    // visually indented at the same margin as the first line.
    let isFirstVisualLine = visualLineStart <= hardLineStart
    let lineIndent: CGFloat = isFirstVisualLine
      ? (paragraphStyle?.firstLineHeadIndent ?? 0)
      : (paragraphStyle?.headIndent ?? 0)
    let visualLineLeftX = textContainerInset.left + textContainer.lineFragmentPadding + lineIndent

    guard targetOffset > visualLineStart else {
      return visualLineLeftX
    }

    let characterRange = NSRange(location: visualLineStart, length: targetOffset - visualLineStart)
    if characterRange.length > 0 {
      let linePrefix = textStorage.attributedSubstring(from: characterRange)
      let measuredWidth = linePrefix.boundingRect(
        with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin, .usesFontLeading],
        context: nil
      ).width
      let computedX = visualLineLeftX + measuredWidth
      if computedX.isFinite {
        return computedX
      }
    }

    let glyphLocation = layoutManager.location(forGlyphAt: glyphIndex)
    let computedX = textContainerInset.left + textContainer.lineFragmentPadding + glyphLocation.x
    if computedX.isFinite {
      return computedX
    }

    return fallbackX <= textContainerInset.left + textContainer.lineFragmentPadding ? lineStartX : fallbackX
  }

  private static func lineStartLocation(containing cursorLocation: Int, text: NSString) -> Int {
    guard cursorLocation > 0 else { return 0 }
    var location = min(cursorLocation, text.length)
    while location > 0 {
      let previous = text.character(at: location - 1)
      if isLineBoundary(previous) {
        return location
      }
      location -= 1
    }
    return 0
  }

  internal static func caretAttributeLocation(for cursorLocation: Int, text: NSString) -> Int? {
    let textLength = text.length
    guard textLength > 0 else { return nil }
    if cursorLocation < textLength {
      let characterLocation = max(cursorLocation, 0)
      // At the end of a line. In an empty one the character before is of the line above.
      if cursorLocation > 0, isLineBoundary(text.character(at: characterLocation)), !isLineBoundary(text.character(at: cursorLocation - 1)) {
        return cursorLocation - 1
      }
      return characterLocation
    }
    return textLength - 1
  }

  internal static func isLineBoundary(_ character: unichar) -> Bool {
    character == 0x000A || character == 0x2028 || character == 0x2029
  }

  private static func verticallyCenter(_ rect: CGRect, in defaultRect: CGRect, minimumY: CGFloat) -> CGRect {
    var rect = rect
    rect.origin.y = defaultRect.midY - rect.height / 2
    rect.origin.y = max(rect.origin.y, minimumY)
    return rect
  }
}
