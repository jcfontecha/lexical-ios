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

#if canImport(UIKit)
class ResponderForNodeSelection: UIResponder, UIKeyInput {

  private weak var editor: Editor?
  private weak var textStorage: TextStorage?
  private weak var textView: UIResponder?

  init(editor: Editor, textStorage: TextStorage, nextResponder: UIResponder) {
    self.editor = editor
    self.textStorage = textStorage
    self.textView = nextResponder
  }

  var hasText: Bool {
    true // if this class is being used, _something_ is selected from a Lexical point of view!
  }

  func insertText(_ text: String) {
    guard let editor, let textStorage else {
      return
    }
    textStorage.mode = TextStorageEditingMode.controllerMode
    editor.dispatchCommand(type: .insertText, payload: text)
    textStorage.mode = TextStorageEditingMode.none
  }

  func deleteBackward() {
    editor?.dispatchCommand(type: .deleteCharacter, payload: true)
  }

  override var canBecomeFirstResponder: Bool {
    return true
  }

  override var next: UIResponder? {
    get {
      textView
    }
  }
}
#else
class ResponderForNodeSelection: NSResponder {

  private weak var editor: Editor?
  private weak var textStorage: TextStorage?

  init(editor: Editor, textStorage: TextStorage, nextResponder: NSResponder) {
    self.editor = editor
    self.textStorage = textStorage
    super.init()
    self.nextResponder = nextResponder
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func isFirstResponder(in window: NSWindow?) -> Bool { window?.firstResponder === self }

  override var acceptsFirstResponder: Bool { true }

  override func keyDown(with event: NSEvent) {
    interpretKeyEvents([event])
  }

  override func insertText(_ insertString: Any) {
    guard let editor, let textStorage, let text = insertString as? String else { return }
    textStorage.mode = TextStorageEditingMode.controllerMode
    editor.dispatchCommand(type: .insertText, payload: text)
    textStorage.mode = TextStorageEditingMode.none
  }

  override func deleteBackward(_ sender: Any?) {
    editor?.dispatchCommand(type: .deleteCharacter, payload: true)
  }

  override func insertNewline(_ sender: Any?) {
    insertText("\n")
  }
}
#endif
