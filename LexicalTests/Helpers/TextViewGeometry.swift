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
import XCTest

@testable import Lexical

#if canImport(UIKit)
typealias LexicalPlaceholderLabel = UILabel
typealias PlatformImageView = UIImageView
#else
typealias LexicalPlaceholderLabel = PlaceholderLabel
typealias PlatformImageView = NSImageView
#endif

/// What a text view shows, asked for the same way on every platform.
extension LexicalView {
  func caretRect(at location: Int) throws -> CGRect {
    #if canImport(UIKit)
    textView.caretRect(for: try XCTUnwrap(textView.position(from: textView.beginningOfDocument, offset: location)))
    #else
    textView.caretRect(at: location)
    #endif
  }

  func highlight(of range: NSRange) throws -> [CGRect] {
    #if canImport(UIKit)
    let start = try XCTUnwrap(textView.position(from: textView.beginningOfDocument, offset: range.location))
    let end = try XCTUnwrap(textView.position(from: start, offset: range.length))
    return textView.selectionRects(for: try XCTUnwrap(textView.textRange(from: start, to: end))).map(\.rect)
    #else
    textView.highlight(of: range)
    #endif
  }

  /// How high the text is, with the room around it.
  var textHeight: CGFloat {
    #if canImport(UIKit)
    textView.contentSize.height
    #else
    textView.sizeThatFits(textView.bounds.size).height
    #endif
  }

  func scroll(to y: CGFloat) {
    #if canImport(UIKit)
    textView.contentOffset.y = y
    #else
    scrollView.contentView.scroll(to: CGPoint(x: 0, y: y))
    #endif
  }

  var topInset: CGFloat {
    #if canImport(UIKit)
    textView.textContainerInset.top
    #else
    textView.textContainerInsets.top
    #endif
  }
}

/// Draws into a context of its own, from the top down.
func draw(in context: CGContext, _ drawing: () -> Void) {
  #if canImport(UIKit)
  UIGraphicsPushContext(context)
  drawing()
  UIGraphicsPopContext()
  #else
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
  drawing()
  NSGraphicsContext.restoreGraphicsState()
  #endif
}
