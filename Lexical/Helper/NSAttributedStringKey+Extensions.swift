/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

import Foundation

extension NSAttributedString.Key {
  public static let fontFamily: NSAttributedString.Key = .init(rawValue: "fontFamily")
  public static let fontSize: NSAttributedString.Key = .init(rawValue: "fontSize")
  public static let bold: NSAttributedString.Key = .init(rawValue: "bold")
  public static let italic: NSAttributedString.Key = .init(rawValue: "italic")
  // uppercase or lowercase
  public static let textTransform: NSAttributedString.Key = .init(rawValue: "textTransform")
  public static let paddingHead: NSAttributedString.Key = .init(rawValue: "paddingHead")
  public static let paddingTail: NSAttributedString.Key = .init(rawValue: "paddingTail")
  public static let lineHeight: NSAttributedString.Key = .init(rawValue: "lineHeight")
  /// Every line of the block is exactly this high, with its letters in the middle of it.
  public static let fixedLineHeight: NSAttributedString.Key = .init(rawValue: "fixedLineHeight")
  public static let lineSpacing: NSAttributedString.Key = .init(rawValue: "lineSpacing")
  public static let paragraphSpacingBefore: NSAttributedString.Key = .init(rawValue: "paragraphSpacingBefore")
  public static let paragraphSpacing: NSAttributedString.Key = .init(rawValue: "paragraphSpacing")
  public static let listSpacing: NSAttributedString.Key = .init(rawValue: "listSpacing")
  public static let bulletSizeIncrease: NSAttributedString.Key = .init(rawValue: "bulletSizeIncrease")
  /// Draws the bullet of a list item as a dot of this diameter in the middle of its first line, instead of as a character.
  public static let bulletDiameter: NSAttributedString.Key = .init(rawValue: "bulletDiameter")
  public static let bulletWeight: NSAttributedString.Key = .init(rawValue: "bulletWeight")
  public static let bulletVerticalOffset: NSAttributedString.Key = .init(rawValue: "bulletVerticalOffset")
}
