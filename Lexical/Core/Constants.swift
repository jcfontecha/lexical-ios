/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

public struct NodeType: Hashable, RawRepresentable {
  public init(rawValue: String) {
    self.rawValue = rawValue
  }
  public var rawValue: String

  public static let unknown = NodeType(rawValue: "unknown")
  public static let root = NodeType(rawValue: "root")
  public static let text = NodeType(rawValue: "text")
  public static let paragraph = NodeType(rawValue: "paragraph")
  public static let element = NodeType(rawValue: "element")
  public static let heading = NodeType(rawValue: "heading")
  public static let quote = NodeType(rawValue: "quote")
  public static let linebreak = NodeType(rawValue: "linebreak")
  public static let code = NodeType(rawValue: "code")
  public static let codeHighlight = NodeType(rawValue: "code-highlight")
}

public enum Mode: String, Codable {
  case normal
  case token
  case segmented
  case inert
}

enum LexicalConstants {
  // If we provide a systemFont as our default, it causes trouble for modifying font family.
  // Apple sets a private key NSCTFontUIUsageAttribute on the font descriptor, and that
  // key overrides any face or family key that we set. Hence we provide a default font of
  // Helvetica instead. Note that we need a fallback to something non-optional, hence
  // we do use system font if Helvetica cannot be found. This should never happen.
  static let defaultFont = PlatformFont(name: "Helvetica", size: 15.0) ?? PlatformFont.systemFont(ofSize: 15.0)

  static let defaultColor: PlatformColor = {
    if #available(iOS 13.0, *) {
      return PlatformColor.platformLabel
    } else {
      return PlatformColor.black
    }
  }()

  // Sigil value used during node initialization
  static let uninitializedNodeKey = "uninitializedNodeKey"

  static let pasteboardIdentifier = "x-lexical-nodes"
}

public typealias DirtyNodeMap = [NodeKey: DirtyStatusCause]

public typealias NodeTransform = (_ node: Node) throws -> Void

public enum DirtyStatusCause {
  case userInitiated
  case editorInitiated
}

public enum DirtyType {
  case noDirtyNodes
  case hasDirtyNodes
  case fullReconcile
}

@objc public enum TextFormatType: Int {
  case bold
  case italic
  case underline
  case strikethrough
  case code
  case subScript
  case superScript
}

enum Direction: String, Codable {
  case ltr
  case rtl
}

public enum Destination: Codable {
  case clone
  case html
}

enum TextStorageEditingMode {
  case none
  case controllerMode
}

public struct CommandType: RawRepresentable, Hashable {
  public var rawValue: String
  public init(rawValue: String) {
    self.rawValue = rawValue
  }

  public static let selectionChange = CommandType(rawValue: "selectionChange")
  public static let click = CommandType(rawValue: "click")
  public static let deleteCharacter = CommandType(rawValue: "deleteCharacter")
  public static let insertLineBreak = CommandType(rawValue: "insertLineBreak")
  public static let insertParagraph = CommandType(rawValue: "insertParagraph")
  public static let insertText = CommandType(rawValue: "insertText")
  public static let paste = CommandType(rawValue: "paste")
  public static let cut = CommandType(rawValue: "cut")
  public static let copy = CommandType(rawValue: "copy")
  public static let removeText = CommandType(rawValue: "removeText")
  public static let deleteWord = CommandType(rawValue: "deleteWord")
  public static let deleteLine = CommandType(rawValue: "deleteLine")
  public static let formatText = CommandType(rawValue: "formatText")
  public static let keyArrowRight = CommandType(rawValue: "keyArrowRight")
  public static let keyArrowLeft = CommandType(rawValue: "keyArrowLeft")
  public static let keyArrowUp = CommandType(rawValue: "keyArrowUp")
  public static let keyArrowDown = CommandType(rawValue: "keyArrowDown")
  public static let keyEnter = CommandType(rawValue: "keyEnter")
  public static let keyBackspace = CommandType(rawValue: "keyBackspace")
  public static let keyEscape = CommandType(rawValue: "keyEscape")
  public static let keyDelete = CommandType(rawValue: "keyDelete")
  public static let keyTab = CommandType(rawValue: "keyTab")
  public static let clearEditor = CommandType(rawValue: "clearEditor")
  public static let linkTapped = CommandType(rawValue: "linkTapped")
  public static let truncationIndicatorTapped = CommandType(rawValue: "truncationIndicatorTapped")
  public static let readOnlyViewTapped = CommandType(rawValue: "readOnlyViewTapped")
  public static let indentContent = CommandType(rawValue: "indentContent")
  public static let outdentContent = CommandType(rawValue: "outdentContent")
  public static let updatePlaceholderVisibility = CommandType(rawValue: "updatePlaceholderVisibility")
}

@objc public enum CommandPriority: Int {
  case Editor
  case Low
  case Normal
  case High
  case Critical
}

public typealias UpdateListener = (_ activeEditorState: EditorState, _ previousEditorState: EditorState, _ dirtyNodes: DirtyNodeMap) -> Void
public typealias TextContentListener = (_ text: String) -> Void
public typealias CommandListener = (_ payload: Any?) -> Bool
public typealias ErrorListener = (_ activeEditorState: EditorState, _ previousEditorState: EditorState, _ error: Error) -> Void

struct Listeners {
  var update: [UUID: UpdateListener] = [:]
  var textContent: [UUID: TextContentListener] = [:]
  var errors: [UUID: ErrorListener] = [:]
}

public struct CommandListenerWithMetadata {
  let listener: CommandListener
  let shouldWrapInUpdateBlock: Bool
}
struct CommandListenerEntry {
  let token: UUID
  let metadata: CommandListenerWithMetadata
}
typealias Commands = [CommandType: [CommandPriority: [CommandListenerEntry]]]

// enum is used in setting theme
public enum TextTransform: String {
  case lowercase = "lowercase"
  case uppercase = "uppercase"
  case none = "none"
}

public enum CustomDrawingLayer {
  case background
  case text
}

public enum CustomDrawingGranularity {
  case characterRuns
  case singleParagraph
  case contiguousParagraphs
}

/// See <doc:CustomDrawing> for description of the parameters
public typealias CustomDrawingHandler = (
  _ attributeKey: NSAttributedString.Key,
  _ attributeValue: Any,
  _ layoutManager: LayoutManager,
  _ attributeRunCharacterRange: NSRange,
  _ granularityExpandedCharacterRange: NSRange,
  _ glyphRange: NSRange,
  _ rect: CGRect,
  _ firstLineFragment: CGRect
) -> Void

/// Additional spacing around the first and last TextKit paragraphs in a block.
///
/// Values are measured in points and are added to the paragraph spacing
/// supplied by the theme.
@objc public class BlockLevelAttributes: NSObject {
  /// Creates block spacing. Omitted values default to zero.
  public init(
    marginTop: CGFloat = 0,
    marginBottom: CGFloat = 0,
    paddingTop: CGFloat = 0,
    paddingBottom: CGFloat = 0
  ) {
    self.marginTop = marginTop
    self.marginBottom = marginBottom
    self.paddingTop = paddingTop
    self.paddingBottom = paddingBottom
  }

  /// Spacing outside the block's top edge.
  public let marginTop: CGFloat
  /// Spacing outside the block's bottom edge.
  public let marginBottom: CGFloat
  /// Spacing inside the block's top edge.
  public let paddingTop: CGFloat
  /// Spacing inside the block's bottom edge.
  public let paddingBottom: CGFloat

  internal func adding(_ other: BlockLevelAttributes?) -> BlockLevelAttributes {
    guard let other else { return self }
    return BlockLevelAttributes(
      marginTop: marginTop + other.marginTop,
      marginBottom: marginBottom + other.marginBottom,
      paddingTop: paddingTop + other.paddingTop,
      paddingBottom: paddingBottom + other.paddingBottom
    )
  }

  override public func isEqual(_ object: Any?) -> Bool {
    if let object = object as? BlockLevelAttributes {
      return self.marginTop == object.marginTop && self.marginBottom == object.marginBottom && self.paddingTop == object.paddingTop && self.paddingBottom == object.paddingBottom
    }
    return false
  }

  override public var hash: Int {
    var hasher = Hasher()
    hasher.combine(marginTop)
    hasher.combine(marginBottom)
    hasher.combine(paddingTop)
    hasher.combine(paddingBottom)
    return hasher.finalize()
  }
}

/// The current TextKit geometry for an attached Lexical node.
///
/// ``rect`` is expressed in the owning ``LexicalView``'s bounds coordinate
/// space. It reflects the view's current scroll offset and insets at the time
/// of the query. Geometry is a snapshot; query again after a layout change.
public struct NodeGeometry: Equatable {
  /// The attached node represented by this snapshot.
  public let nodeKey: NodeKey
  /// The node's reconciled UTF-16 range in the editor's text storage.
  public let characterRange: NSRange
  /// The union of the node's line fragments in the owning Lexical view.
  public let rect: CGRect

  internal init(nodeKey: NodeKey, characterRange: NSRange, rect: CGRect) {
    self.nodeKey = nodeKey
    self.characterRange = characterRange
    self.rect = rect
  }
}

/// A delivered change that may affect node geometry.
///
/// Changes are scoped to one ``LexicalView`` and are delivered asynchronously
/// on the main thread. Use the geometry query APIs to read current rectangles.
public struct LexicalLayoutChange: Equatable {
  /// A monotonically increasing value for deliveries from one Lexical view.
  public let generation: UInt64
  /// The reconciled UTF-16 range affected by text layout, or `nil` when the
  /// change may affect the whole document, such as a width or inset change.
  public let affectedCharacterRange: NSRange?

  internal init(generation: UInt64, affectedCharacterRange: NSRange?) {
    self.generation = generation
    self.affectedCharacterRange = affectedCharacterRange
  }
}
