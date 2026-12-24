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

/// Where letters stand in their lines, from the ascender to the descender of their font.
///
/// TextKit's line fragments also hold the line height, the line spacing and the space around paragraphs. The caret and the ends of
/// a selection are measured from the baseline instead, so none of that makes them taller than the words they are at.
/// Everything here is in the coordinates of the text container.
extension NSLayoutManager {
  /// - Returns: Nil when the character isn't laid out, or has no font.
  internal func letterHeight(at characterLocation: Int) -> ClosedRange<CGFloat>? {
    guard let textStorage, characterLocation >= 0, characterLocation < textStorage.length else { return nil }
    let attributes = textStorage.attributes(at: characterLocation, effectiveRange: nil)
    let glyph = glyphIndexForCharacter(at: characterLocation)
    guard glyph < numberOfGlyphs, let font = attributes[.font] as? PlatformFont else { return nil }
    var line = NSRange()
    let used = lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: &line)
    guard !used.isEmpty else { return nil }
    // A line with nothing but its line break has no baseline: TextKit gives the bottom of the line.
    if line.length == 1, propertyForGlyph(at: glyph) == .controlCharacter {
      let before = line.location == 0 ? LayoutManagerDelegate.firstLineFragmentSpacingBefore(in: self) : 0
      return Self.letterHeight(inEmptyLineFrom: used.minY + before, attributes: attributes)
    }
    let baseline = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + location(forGlyphAt: glyph).y
    return Self.letterHeight(of: font, from: baseline - font.ascender)
  }

  /// The same for the empty last line.
  internal func letterHeightInExtraLine(attributes: [NSAttributedString.Key: Any]) -> ClosedRange<CGFloat>? {
    guard extraLineFragmentRect.height > 0 else { return nil }
    return Self.letterHeight(inEmptyLineFrom: extraLineFragmentUsedRect.minY, attributes: attributes)
  }

  /// Where the first letter would stand.
  private static func letterHeight(inEmptyLineFrom top: CGFloat, attributes: [NSAttributedString.Key: Any]) -> ClosedRange<CGFloat>? {
    guard let font = attributes[.font] as? PlatformFont else { return nil }
    if let lineHeight = AttributeUtils.coerceCGFloat(attributes[.fixedLineHeight]) {
      return letterHeight(of: font, from: top + (lineHeight - font.lineHeight) / 2)
    }
    let lineHeight = (attributes[.paragraphStyle] as? NSParagraphStyle)?.minimumLineHeight ?? 0
    return letterHeight(of: font, from: top + max(lineHeight - font.lineHeight, 0))
  }

  private static func letterHeight(of font: PlatformFont, from top: CGFloat) -> ClosedRange<CGFloat> { top...(top + font.lineHeight) }

  /// The lines with selected characters whose letters are in a rect, and how much of each a highlight covers: the letters, and
  /// between lines that follow on each other also what is between them. The space around a paragraph is left out.
  ///
  /// UIKit only asks for what is on screen of a long selection, so the other lines aren't looked at.
  internal func selectedLines(in range: NSRange, within rect: CGRect, extraLineAttributes: [NSAttributedString.Key: Any]) -> [SelectedLine] {
    guard let textStorage, let textContainer = textContainers.first, range.length > 0 else { return [] }
    // Reaches into the lines above and below, to know whether they follow on.
    let area = CGRect(x: 0, y: rect.minY - 2, width: textContainer.size.width, height: rect.height + 4)
    let glyphs = NSIntersectionRange(
      glyphRange(forCharacterRange: range, actualCharacterRange: nil), glyphRange(forBoundingRect: area, in: textContainer))
    var lines: [SelectedLine] = [], end = -CGFloat.infinity

    func add(_ letters: ClosedRange<CGFloat>, used: CGRect) {
      var line = SelectedLine(letters: letters, highlight: letters)
      if let last = lines.last, used.minY - end < 1 {
        lines[lines.count - 1].highlight = last.highlight.lowerBound...max(used.minY, last.highlight.lowerBound)
        line.highlight = used.minY...max(letters.upperBound, used.minY)
      }
      lines.append(line)
      end = used.maxY
    }

    enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, glyphs, _ in
      let selected = NSIntersectionRange(self.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil), range)
      var letters: ClosedRange<CGFloat>?
      textStorage.enumerateAttributes(in: selected) { attributes, run, _ in
        // An attachment stands in the line with a height of its own.
        let height = attributes[.attachment] == nil ? self.letterHeight(at: run.location) : used.minY...used.maxY
        guard let height else { return }
        letters = letters.map { min($0.lowerBound, height.lowerBound)...max($0.upperBound, height.upperBound) } ?? height
      }
      add(letters ?? used.minY...used.maxY, used: used)
    }
    if range.upperBound == textStorage.length, extraLineFragmentRect.intersects(area), let letters = letterHeightInExtraLine(attributes: extraLineAttributes) {
      add(letters, used: extraLineFragmentUsedRect)
    }
    return lines.filter { line in
      let middle = (line.letters.lowerBound + line.letters.upperBound) / 2
      return rect.minY <= middle && middle <= rect.maxY
    }
  }
}

internal struct SelectedLine {
  let letters: ClosedRange<CGFloat>
  var highlight: ClosedRange<CGFloat>
}

extension [SelectedLine] {
  /// From where to where they are highlighted, with lines that follow on each other as one.
  internal var highlights: [ClosedRange<CGFloat>] {
    reduce(into: []) { parts, line in
      if let last = parts.last, line.highlight.lowerBound <= last.upperBound {
        parts[parts.count - 1] = last.lowerBound...Swift.max(last.upperBound, line.highlight.upperBound)
      } else {
        parts.append(line.highlight)
      }
    }
  }
}
