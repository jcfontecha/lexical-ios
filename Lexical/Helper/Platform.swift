/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

// The few names that UIKit and AppKit have for the same thing, so that everything below the views is written once.
// On iOS these are other names for UIKit's own types and nothing else.

#if canImport(UIKit)
import UIKit

public typealias PlatformBezierPath = UIBezierPath
public typealias PlatformColor = UIColor
public typealias PlatformEdgeInsets = UIEdgeInsets
public typealias PlatformFont = UIFont
public typealias PlatformImage = UIImage
public typealias PlatformMenu = UIMenu
public typealias PlatformMenuElement = UIMenuElement
public typealias PlatformPasteboard = UIPasteboard
public typealias PlatformView = UIView
/// Forward when the selection was made from its start to its end.
public typealias TextStorageDirection = UITextStorageDirection
public typealias TextGranularity = UITextGranularity

public typealias TextStorageEditActions = NSTextStorage.EditActions

typealias PlatformFontDescriptor = UIFontDescriptor

extension PlatformColor {
  /// What text is set in when nothing else is said.
  public static var platformLabel: UIColor { .label }
}

extension CGContext {
  /// The one that is drawn in now.
  static var current: CGContext? { UIGraphicsGetCurrentContext() }
}

extension UIEdgeInsets {
  func isSame(as other: UIEdgeInsets) -> Bool { self == other }
}

extension CGRect {
  func fillWithCurrentColor() { UIRectFill(self) }
}
#else
import AppKit

public typealias PlatformBezierPath = NSBezierPath
public typealias PlatformColor = NSColor
public typealias PlatformEdgeInsets = NSEdgeInsets
public typealias PlatformFont = NSFont
public typealias PlatformImage = NSImage
public typealias PlatformMenu = NSMenu
public typealias PlatformMenuElement = NSMenuItem
public typealias PlatformPasteboard = NSPasteboard
public typealias PlatformView = NSView

/// Forward when the selection was made from its start to its end.
@frozen public enum TextStorageDirection: Int, Sendable {
  case forward, backward
}

@frozen public enum TextGranularity: Int, Sendable {
  case character, word, sentence, paragraph, line, document
}

public typealias TextStorageEditActions = NSTextStorageEditActions

typealias PlatformFontDescriptor = NSFontDescriptor

extension PlatformColor {
  /// What text is set in when nothing else is said.
  public static var platformLabel: NSColor { .textColor }
}

extension NSFontDescriptor.SymbolicTraits {
  static var traitBold: Self { .bold }
  static var traitItalic: Self { .italic }
}

extension NSFont {
  /// From the ascender to the descender, as UIFont has it.
  public var lineHeight: CGFloat { ascender - descender }
}

extension NSBezierPath {
  public convenience init(roundedRect rect: CGRect, cornerRadius: CGFloat) {
    self.init(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
  }
}

extension NSView {
  func setNeedsLayout() { needsLayout = true }
  func layoutIfNeeded() { layoutSubtreeIfNeeded() }
}

extension NSEdgeInsets {
  static var zero: NSEdgeInsets { NSEdgeInsets() }
  func isSame(as other: NSEdgeInsets) -> Bool { NSEdgeInsetsEqual(self, other) }
}

extension CGContext {
  /// The one that is drawn in now.
  static var current: CGContext? { NSGraphicsContext.current?.cgContext }
}

extension CGRect {
  func fillWithCurrentColor() { fill() }
}
#endif
