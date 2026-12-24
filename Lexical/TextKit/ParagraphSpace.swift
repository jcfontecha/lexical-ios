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

/// Room kept open below a paragraph, with a view of the host's laid over it.
///
/// It is layout and nothing else: not a node, not a character, not in the history and not in what is copied. It stays with its
/// paragraph while the text changes, is closed while the paragraph isn't there, and opens again when an undo brings it back.
public struct ParagraphSpace: Equatable {
  /// The paragraph, or any other block, that the space is below.
  public let key: NodeKey
  public let height: CGFloat
  /// Gets the width of the text and the height of the space. VoiceOver reads its `accessibilityLabel` in its place in the text,
  /// or on macOS has it as an element inside the text view.
  public let view: PlatformView

  public init(key: NodeKey, height: CGFloat, view: PlatformView) {
    self.key = key
    self.height = height
    self.view = view
  }
}

/// Which character ends the paragraph a space is below. The length of the text stands for its empty last line, and nil for a
/// paragraph that isn't there.
internal struct PlacedSpace {
  let space: ParagraphSpace
  var end: Int?
}

extension TextStorage {
  internal func spaceHeight(endingIn characterRange: Range<Int>) -> CGFloat {
    placedSpaces.reduce(0) { height, placed in
      placed.end.map(characterRange.contains) == true ? height + placed.space.height : height
    }
  }

  internal func spaceHeight(endingAt location: Int) -> CGFloat {
    spaceHeight(endingIn: location..<location + 1)
  }

  /// The character that ends the paragraph at a location.
  internal func paragraphEnd(at location: Int) -> Int {
    let paragraph = (string as NSString).paragraphRange(for: NSRange(location: location, length: 0))
    return paragraph.length > 0 ? paragraph.upperBound - 1 : paragraph.location
  }

  #if canImport(UIKit)
  /// The text with what stands in the spaces read in its place.
  internal func readingSpaces(in text: NSAttributedString) -> NSAttributedString {
    guard text.length == length else { return text }
    let result = NSMutableAttributedString(attributedString: text)
    // From the end, so that the places of the others still count.
    for (_, placed) in placedSpaces.enumerated().sorted(by: { ($0.element.end ?? 0, $0.offset) > ($1.element.end ?? 0, $1.offset) }) {
      guard let end = placed.end, let label = placed.space.view.accessibilityLabel, !label.isEmpty else { continue }
      let isAtLineEnd = end == length || Self.endsLine((string as NSString).character(at: end))
      result.insert(NSAttributedString(string: "\n" + label), at: isAtLineEnd ? end : end + 1)
    }
    return result
  }

  private static func endsLine(_ character: unichar) -> Bool {
    character == 0x000A || character == 0x000D || character == 0x2029
  }
  #endif
}
