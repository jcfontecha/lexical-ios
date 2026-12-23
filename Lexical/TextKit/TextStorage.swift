/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

import UIKit

internal struct TerminalBlockLayout {
  let attributes: BlockLevelAttributes?
  let isEmpty: Bool
}

/// Attributes that change how a stretch of text is drawn and nothing else: not its nodes, not its layout, and not what is
/// copied. Only attributes that don't change the size of text make sense, such as colors and those of custom drawing.
public struct RenderingAttributes {
  public let range: NSRange
  public let attributes: [NSAttributedString.Key: Any]

  public init(range: NSRange, attributes: [NSAttributedString.Key: Any]) {
    self.range = range
    self.attributes = attributes
  }
}

public class TextStorage: NSTextStorage {

  internal typealias CharacterLocation = Int
  @objc internal var decoratorPositionCache: [NodeKey: CharacterLocation] = [:]

  private var backingAttributedString: NSMutableAttributedString
  var mode: TextStorageEditingMode
  weak var editor: Editor?
  internal var terminalBlockLayout: TerminalBlockLayout?

  /// What text looks like on top of its own attributes, while it is drawn.
  internal private(set) var renderingAttributes: [RenderingAttributes] = []
  internal var isDrawing = false
  /// Text looked different that isn't part of the edit. It can't be drawn again before the layout managers know of the edit.
  private var needsDisplay = false

  override public init() {
    backingAttributedString = NSMutableAttributedString()
    mode = TextStorageEditingMode.none
    super.init()
  }

  convenience init(editor: Editor) {
    self.init()
    self.editor = editor
    self.backingAttributedString = NSMutableAttributedString()
    self.mode = TextStorageEditingMode.none
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("\(#function) has not been implemented")
  }

  override open var string: String {
    return backingAttributedString.string
  }

  override open func attributes(
    at location: Int,
    effectiveRange range: NSRangePointer?
  ) -> [NSAttributedString.Key: Any] {
    if backingAttributedString.length <= location {
      editor?.log(.NSTextStorage, .error, "Index out of range")
      return [:]
    }
    guard isDrawing, !renderingAttributes.isEmpty else {
      return backingAttributedString.attributes(at: location, effectiveRange: range)
    }

    var effectiveRange = NSRange()
    var attributes = backingAttributedString.attributes(at: location, effectiveRange: &effectiveRange)
    for rendering in renderingAttributes {
      if rendering.range.contains(location) {
        attributes.merge(rendering.attributes) { $1 }
        effectiveRange = NSIntersectionRange(effectiveRange, rendering.range)
      } else if rendering.range.location > location {
        effectiveRange.length = min(effectiveRange.upperBound, rendering.range.location) - effectiveRange.location
      } else {
        let start = max(effectiveRange.location, rendering.range.upperBound)
        effectiveRange = NSRange(location: start, length: effectiveRange.upperBound - start)
      }
    }
    range?.pointee = effectiveRange
    return attributes
  }

  internal func setRenderingAttributes(_ new: [RenderingAttributes]) {
    guard !new.isEmpty || !renderingAttributes.isEmpty else { return }
    let old = renderingAttributes
    let whole = NSRange(location: 0, length: length)
    renderingAttributes = new.compactMap {
      let range = NSIntersectionRange($0.range, whole)
      return range.length > 0 ? RenderingAttributes(range: range, attributes: $0.attributes) : nil
    }
    // Nothing is laid out again: only what is drawn changes.
    for range in (old + renderingAttributes).map({ NSIntersectionRange($0.range, whole) }) where range.length > 0 {
      layoutManagers.forEach { $0.invalidateDisplay(forCharacterRange: range) }
    }
  }

  override open func processEditing() {
    super.processEditing()
    guard needsDisplay else { return }
    needsDisplay = false
    layoutManagers.forEach { $0.invalidateDisplay(forCharacterRange: NSRange(location: 0, length: length)) }
  }

  override open func replaceCharacters(in range: NSRange, with attrString: NSAttributedString) {
    if mode == .none {
      // If mode is none (i.e. an update that hasn't gone through either controller or non-controlled mode yet),
      // we discard attribute information here. This applies to e.g. autocomplete, but it lets us handle it
      // using Lexical's own attribute persistence logic rather than UIKit's. The reason for doing it this way
      // is to avoid UIKit stomping on our custom attributes.
      editor?.log(.NSTextStorage, .verboseIncludingUserContent, "Replace characters mode=none, string length \(self.backingAttributedString.length), range \(range), replacement \(attrString.string)")
      performControllerModeUpdate(attrString.string, range: range)
      return
    }
    // Since we're in either controller or non-controlled mode, call super -- this will in turn call
    // both replaceCharacters and replaceAttributes.
    super.replaceCharacters(in: range, with: attrString)
  }

  override open func replaceCharacters(in range: NSRange, with str: String) {
    if mode == .none {
      performControllerModeUpdate(str, range: range)
      return
    }

    // Mode is not none, so this change has already passed through Lexical
    beginEditing()
    backingAttributedString.replaceCharacters(in: range, with: str)
    if !renderingAttributes.isEmpty {
      renderingAttributes = []
      needsDisplay = true
    }
    edited(.editedCharacters, range: range, changeInLength: (str as NSString).length - range.length)
    endEditing()
  }

  private func performControllerModeUpdate(_ str: String, range: NSRange) {
    mode = .controllerMode
    defer {
      mode = .none
    }

    do {
      guard let editor, let frontend = editor.frontend else { return }

      let nativeSelection = NativeSelection(range: range, affinity: .forward)
      try editor.update {
        guard let editorState = getActiveEditorState() else {
          return
        }
        if !(try getSelection() is RangeSelection) {
          guard let newSelection = RangeSelection(nativeSelection: nativeSelection) else {
            return
          }
          editorState.selection = newSelection
        }

        guard let selection = try getSelection() as? RangeSelection else {
          return // we should have a range selection by now, so this is unexpected
        }
        try selection.applyNativeSelection(nativeSelection)
        // A corrected word looks like the one it takes the place of.
        try selection.excludeEmptyEdges()
        try selection.insertText(str)
      }
      try editor.read {
        guard let updatedSelection = try getSelection() as? RangeSelection else {
          return
        }
        let updatedNativeSelection = try createNativeSelection(from: updatedSelection, editor: editor)
        try frontend.updateNativeSelection(from: updatedSelection)
        frontend.syncTypingAttributesFromCaret()
        frontend.interceptNextSelectionChangeAndReplaceWithRange = updatedNativeSelection.range
      }

      frontend.showPlaceholderText()
      editor.dispatchCommand(type: .selectionChange)
    } catch {
      print("\(error)")
    }
    return
  }

  override open func setAttributes(_ attrs: [NSAttributedString.Key: Any]?, range: NSRange) {
    if mode != .controllerMode {
      return
    }

    beginEditing()
    backingAttributedString.setAttributes(attrs, range: range)
    edited(.editedAttributes, range: range, changeInLength: 0)
    endEditing()
  }

  public var extraLineFragmentAttributes: [NSAttributedString.Key: Any]? {
    didSet {
      beginEditing()
      if backingAttributedString.length > 0 {
        edited(.editedAttributes, range: NSRange(location: backingAttributedString.length - 1, length: 1), changeInLength: 0)
      }
      endEditing()
    }
  }
}
