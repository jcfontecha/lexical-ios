/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#if !canImport(UIKit)
import AppKit

extension TextView {
  /// Where the caret is before a character, as high as the letters there. The line height and the space around the paragraph
  /// aren't in it.
  public func caretRect(at location: Int) -> CGRect {
    caretRect(at: location, affinity: .downstream)
  }

  /// - Parameter affinity: Where a line wraps, `.upstream` is its end, and `.downstream` the start of the next one.
  internal func caretRect(at location: Int, affinity: NSSelectionAffinity) -> CGRect {
    guard let layoutManager, let textContainer, let textStorage else { return .zero }
    layoutManager.ensureLayout(for: textContainer)
    let start = CGRect(x: textContainerInsets.left + textContainer.lineFragmentPadding, y: textContainerInsets.top, width: 1, height: 0)
    guard textStorage.length > 0 else {
      guard let letters = layoutManager.letterHeightInExtraLine(attributes: extraLineAttributes) else { return start }
      return CGRect(x: start.minX, y: start.minY + letters.lowerBound, width: 1, height: letters.upperBound - letters.lowerBound)
    }
    let location = min(max(location, 0), textStorage.length)
    if affinity == .upstream, let end = lineEndCaretRect(at: location) { return end }
    return fontMetricsCaretRect(atCharacterOffset: location, defaultRect: start)
  }

  /// The end of the line above, where the text wraps.
  private func lineEndCaretRect(at location: Int) -> CGRect? {
    guard let layoutManager, let textStorage, location > 0, location < textStorage.length,
      !Self.isLineBoundary((textStorage.string as NSString).character(at: location - 1))
    else { return nil }
    let last = layoutManager.glyphIndexForCharacter(at: location - 1)
    let line = layoutManager.lineFragmentRect(forGlyphAt: last, effectiveRange: nil)
    guard line != layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: location), effectiveRange: nil),
      let letters = layoutManager.letterHeight(at: location - 1)
    else { return nil }
    return CGRect(
      x: textContainerInsets.left + layoutManager.lineFragmentUsedRect(forGlyphAt: last, effectiveRange: nil).maxX,
      y: textContainerInsets.top + letters.lowerBound,
      width: 1,
      height: letters.upperBound - letters.lowerBound)
  }

  /// What is highlighted when a range is selected.
  internal func highlight(of range: NSRange) -> [CGRect] {
    guard let layoutManager = layoutManager as? LayoutManager, let textContainer else { return [] }
    var count = 0
    let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
    let rects = layoutManager.rectArray(forGlyphRange: glyphs, withinSelectedGlyphRange: glyphs, in: textContainer, rectCount: &count)
    let all = rects.map { Array(UnsafeBufferPointer(start: $0, count: count)) } ?? []
    return layoutManager.highlight(all, for: range).map { $0.offsetBy(dx: textContainerInsets.left, dy: textContainerInsets.top) }
  }
}

extension LayoutManager {
  /// TextKit highlights whole lines with the space around their paragraphs. This leaves the letters, and what is between lines
  /// that follow on each other.
  internal func highlight(_ rects: [CGRect], for characters: NSRange) -> [CGRect] {
    guard let attributes = (firstTextView as? TextView)?.extraLineAttributes else { return rects }
    return rects.flatMap { rect -> [CGRect] in
      let parts = selectedLines(in: characters, within: rect, extraLineAttributes: attributes).highlights
      guard !parts.isEmpty else { return [rect] }
      return parts.map { CGRect(x: rect.minX, y: $0.lowerBound, width: rect.width, height: $0.upperBound - $0.lowerBound) }
    }
  }

  override public func fillBackgroundRectArray(
    _ rectArray: UnsafePointer<NSRect>, count rectCount: Int, forCharacterRange charRange: NSRange, color: NSColor
  ) {
    // A background the text has itself fills its lines.
    guard let textView = firstTextView as? TextView, NSIntersectionRange(textView.selectedRange(), charRange) == charRange, charRange.length > 0,
      textStorage?.attribute(.backgroundColor, at: charRange.location, effectiveRange: nil) as? NSColor != color
    else {
      return super.fillBackgroundRectArray(rectArray, count: rectCount, forCharacterRange: charRange, color: color)
    }
    let origin = textView.textContainerOrigin
    let rects = UnsafeBufferPointer(start: rectArray, count: rectCount).map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
    let highlight = highlight(rects, for: charRange).map { $0.offsetBy(dx: origin.x, dy: origin.y) }
    super.fillBackgroundRectArray(highlight, count: highlight.count, forCharacterRange: charRange, color: color)
  }
}
#endif
