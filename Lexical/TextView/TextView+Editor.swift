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

/// What the text view does the same way on every platform: it keeps itself and the editor on the same page.
extension TextView {
  // MARK: - Selection

  internal func updateNativeSelection(from selection: RangeSelection) throws {
    isUpdatingNativeSelection = true
    defer { isUpdatingNativeSelection = false }
    let nativeSelection = try createNativeSelection(from: selection, editor: editor)

    if let range = nativeSelection.range {
      nativeSelectionUpdateRecorder?(range)
      caretRange = range
    }
  }

  internal func syncNativeSelectionFromLexical() {
    try? editor.read {
      guard let selection = try? getSelection() as? RangeSelection else { return }
      try? updateNativeSelection(from: selection)
    }
    syncTypingAttributesFromCaret()
  }

  internal func syncTypingAttributesFromCaret() {
    guard let textStorage = textStorage as? TextStorage,
      textStorage.length > 0
    else {
      return
    }

    let text = textStorage.string as NSString
    guard let location = Self.caretAttributeLocation(for: caretRange.location, text: text) else {
      return
    }

    typingAttributes = textStorage.attributes(at: location, effectiveRange: nil)
  }

  internal func syncLexicalSelectionFromNativeRange(_ range: NSRange) {
    try? editor.update {
      let nativeSelection = NativeSelection(range: range, affinity: .forward)
      guard let editorState = getActiveEditorState() else { return }

      if !(try getSelection() is RangeSelection) {
        guard let newSelection = RangeSelection(nativeSelection: nativeSelection) else {
          return
        }
        editorState.selection = newSelection
      }

      guard let selection = try getSelection() as? RangeSelection else { return }
      try selection.applyNativeSelection(nativeSelection)
    }
  }

  // MARK: - Marked text

  internal func setMarkedTextInternal(_ markedText: String, selectedRange: NSRange) {
    editor.log(.TextView, .verbose)
    guard let textStorage = textStorage as? TextStorage else {
      // This should never happen, we will always have a custom text storage.
      editor.log(.TextView, .error, "Missing custom text storage")
      return
    }

    if markedText.isEmpty, let markedRange = editor.getNativeSelection().markedRange {
      textStorage.replaceCharacters(in: markedRange, with: "")
      return
    }

    let markedTextOperation = MarkedTextOperation(
      createMarkedText: true,
      selectionRangeToReplace: editor.getNativeSelection().markedRange ?? caretRange,
      markedTextString: markedText,
      markedTextInternalSelection: selectedRange)

    let behaviourModificationMode = UpdateBehaviourModificationMode(suppressReconcilingSelection: true, suppressSanityCheck: true, markedTextOperation: markedTextOperation)

    textStorage.mode = TextStorageEditingMode.controllerMode
    defer {
      textStorage.mode = TextStorageEditingMode.none
    }
    do {
      // set composition key
      try editor.read {
        guard let selection = try getSelection() as? RangeSelection else {
          editor.log(.TextView, .error, "Could not get selection in setMarkedTextInternal()")
          throw LexicalError.invariantViolation("should have selection when starting marked text")
        }

        editor.compositionKey = selection.anchor.key
      }

      // insert text
      try onInsertTextFromUITextView(text: markedText, editor: editor, updateMode: behaviourModificationMode)
    } catch {
      #if canImport(UIKit)
      let language = textInputMode?.primaryLanguage
      #else
      let language = inputContext?.selectedKeyboardInputSource
      #endif
      editor.log(.TextView, .error, "exception thrown, lang \(String(describing: language)): \(String(describing: error))")
      unmarkTextWithoutUpdate()
      return
    }
  }

  /// What was put together stands as text now, and looks as its nodes do.
  internal func finishComposition(in previousMarkedRange: NSRange?) {
    if let previousMarkedRange {
      // find all nodes in selection. Mark dirty. Reconcile. This should correct all the attributes to be what we expect.
      do {
        try editor.update {
          guard let anchor = try pointAtStringLocation(previousMarkedRange.location, searchDirection: .forward, rangeCache: editor.rangeCache),
            let focus = try pointAtStringLocation(previousMarkedRange.location + previousMarkedRange.length, searchDirection: .forward, rangeCache: editor.rangeCache)
          else {
            return
          }

          let markedRangeSelection = RangeSelection(anchor: anchor, focus: focus, format: TextFormat())
          _ = try markedRangeSelection.getNodes().map { node in
            internallyMarkNodeAsDirty(node: node, cause: .userInitiated)
          }

          let committedSelection = RangeSelection(anchor: focus, focus: focus, format: TextFormat())
          getActiveEditorState()?.selection = committedSelection
          editor.compositionKey = nil
        }
      } catch {}
    }
  }

  // MARK: - Spaces

  internal func setSpaces(_ spaces: [ParagraphSpace]) {
    guard let textStorage = textStorage as? TextStorage else { return }
    let old = textStorage.placedSpaces.map(\.space.view)
    textStorage.setSpaces(spaces)
    for view in old where !spaces.contains(where: { $0.view === view }) { view.removeFromSuperview() }
    for view in spaces.map(\.view) where view.superview !== self { addSubview(view) }
    setNeedsLayout()
  }

  /// The views in the spaces that are open.
  internal var spaceViews: [PlatformView] {
    ((textStorage as? TextStorage)?.placedSpaces ?? []).filter { $0.end != nil }.map(\.space.view)
  }

  /// What the empty last line is set in. The character before it is of the paragraph above.
  internal var extraLineAttributes: [NSAttributedString.Key: Any] {
    guard let textStorage = textStorage as? TextStorage else { return typingAttributes }
    if let attributes = textStorage.extraLineFragmentAttributes, attributes[.font] != nil { return attributes }
    return textStorage.length > 0 ? textStorage.attributes(at: textStorage.length - 1, effectiveRange: nil) : typingAttributes
  }

  // MARK: - Placeholder

  func defaultClearEditor() throws {
    editor.resetEditor(pendingEditorState: nil)
    editor.dispatchCommand(type: .clearEditor)
  }

  func setPlaceholderText(_ text: String, textColor: PlatformColor, font: PlatformFont) {
    placeholderLabel.text = text
    placeholderLabel.textColor = textColor
    placeholderLabel.font = font
    self.font = font

    showPlaceholderText()
  }

  func showPlaceholderText() {
    var shouldShow = false
    do {
      try editor.read {
        shouldShow = isRootTextContentEmpty(isEditorComposing: editor.isComposing(), trim: false)
      }
      if !shouldShow {
        hidePlaceholderLabel()
        return
      }
      try editor.read {
        if canShowPlaceholder(isComposing: editor.isComposing()) {
          placeholderLabel.isHidden = false
          layoutIfNeeded()
        }
      }
    } catch {}
  }
}
