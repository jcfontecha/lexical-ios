/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#if !canImport(UIKit)
import AppKit
@testable import Lexical
import XCTest

/// What AppKit asks of a text view, and Lexical answers.
final class AppKitTextViewTests: XCTestCase {
  private let nowhere = NSRange(location: NSNotFound, length: 0)
  private var lexicalView: LexicalView!
  private var window: NSWindow!
  private var view: TextView { lexicalView.textView }

  override func setUp() {
    lexicalView = LexicalView(editorConfig: EditorConfig(theme: Theme(), plugins: []), featureFlags: FeatureFlags())
    window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = lexicalView
    lexicalView.layoutSubtreeIfNeeded()
    window.makeFirstResponder(view)
  }

  override func tearDown() {
    window?.close()
    (window, lexicalView) = (nil, nil)
  }

  private func type(_ text: String) {
    for character in text { view.insertText(String(character), replacementRange: nowhere) }
  }

  private var paragraphs: [String] {
    var texts: [String] = []
    try? view.editor.read { texts = getRoot()?.getChildren().map { $0.getTextContent().trimmingCharacters(in: .newlines) } ?? [] }
    return texts
  }

  private func assertInStep(line: UInt = #line) throws {
    try view.editor.read {
      let selection = try XCTUnwrap(getSelection() as? RangeSelection, line: line)
      XCTAssertEqual(try createNativeSelection(from: selection, editor: view.editor).range, view.selectedRange(), line: line)
    }
  }

  // MARK: - Typing

  func testTypingAndReturn() throws {
    type("One")
    view.doCommand(by: #selector(NSResponder.insertNewline))
    type("Two")
    XCTAssertEqual(paragraphs, ["One", "Two"])
    XCTAssertEqual(view.string, "One\nTwo")
    try assertInStep()
  }

  func testDeleting() throws {
    type("One two three\nFour")
    view.doCommand(by: #selector(NSResponder.deleteBackward))
    XCTAssertEqual(paragraphs, ["One two three", "Fou"])
    view.doCommand(by: #selector(NSResponder.deleteToBeginningOfLine))
    XCTAssertEqual(paragraphs, ["One two three", ""])
    view.doCommand(by: #selector(NSResponder.deleteToBeginningOfLine))
    XCTAssertEqual(paragraphs, ["One two three"], "at the start of a line it goes up")
    view.doCommand(by: #selector(NSResponder.deleteWordBackward))
    XCTAssertEqual(paragraphs, ["One two "])
    view.setSelectedRange(NSRange(location: 3, length: 0))
    view.doCommand(by: #selector(NSResponder.deleteWordForward))
    XCTAssertEqual(paragraphs, ["One "])
    view.setSelectedRange(NSRange(location: 0, length: 0))
    view.doCommand(by: #selector(NSResponder.deleteForward))
    XCTAssertEqual(paragraphs, ["ne "])
    try assertInStep()
  }

  func testDeletingWhatIsOneCharacterToAReader() throws {
    type("a👨‍👩‍👧e\u{301}")
    view.doCommand(by: #selector(NSResponder.deleteBackward))
    XCTAssertEqual(paragraphs, ["a👨‍👩‍👧"])
    view.setSelectedRange(NSRange(location: 1, length: 0))
    view.doCommand(by: #selector(NSResponder.deleteForward))
    XCTAssertEqual(paragraphs, ["a"])
    view.doCommand(by: #selector(NSResponder.deleteForward))
    XCTAssertEqual(paragraphs, ["a"], "nothing after it")
    try assertInStep()
  }

  // MARK: - Selection

  func testSelectionCommands() throws {
    type("One two three\nFour five")
    func assertSelection(_ range: NSRange, after commands: Selector..., line: UInt = #line) throws {
      commands.forEach(view.doCommand)
      XCTAssertEqual(view.selectedRange(), range, line: line)
      try assertInStep(line: line)
    }
    try assertSelection(NSRange(location: 0, length: 0), after: #selector(NSResponder.moveToBeginningOfDocument))
    try assertSelection(NSRange(location: 3, length: 0), after: #selector(NSResponder.moveWordRight))
    try assertSelection(
      NSRange(location: 3, length: 5), after: #selector(NSResponder.moveWordRightAndModifySelection), #selector(NSResponder.moveRightAndModifySelection))
    try assertSelection(NSRange(location: 3, length: 4), after: #selector(NSResponder.moveLeftAndModifySelection))
    try assertSelection(NSRange(location: 13, length: 0), after: #selector(NSResponder.moveToRightEndOfLine))
    try assertSelection(NSRange(location: 0, length: 13), after: #selector(NSResponder.moveToLeftEndOfLineAndModifySelection))
    try assertSelection(NSRange(location: 23, length: 0), after: #selector(NSResponder.moveToEndOfDocument))
    try assertSelection(NSRange(location: 0, length: 23), after: #selector(NSResponder.selectAll))
    type("x")
    XCTAssertEqual(paragraphs, ["x"])
  }

  // MARK: - Input methods

  func testMarkedText() throws {
    type("Caf")
    view.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: nowhere)
    XCTAssertTrue(view.hasMarkedText())
    XCTAssertEqual(view.markedRange(), NSRange(location: 3, length: 1))
    XCTAssertEqual(view.string, "Caf´")
    view.insertText("é", replacementRange: nowhere)
    XCTAssertFalse(view.hasMarkedText())
    XCTAssertEqual(paragraphs, ["Café"])

    for text in ["に", "にほ", "にほん", "日本"] {
      view.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0), replacementRange: nowhere)
    }
    XCTAssertEqual(view.string, "Café日本")
    view.unmarkText()
    XCTAssertEqual(paragraphs, ["Café日本"])
    try assertInStep()

    view.setMarkedText("x", selectedRange: NSRange(location: 1, length: 0), replacementRange: nowhere)
    view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: nowhere)
    XCTAssertFalse(view.hasMarkedText())
    XCTAssertEqual(paragraphs, ["Café日本"])
  }

  /// A key held down offers its accents, and says which letter the chosen one is for.
  func testInsertingInPlaceOfALetter() {
    type("cafe")
    view.insertText("é", replacementRange: NSRange(location: 3, length: 1))
    XCTAssertEqual(paragraphs, ["café"])
  }

  /// As spelling and dictation change a word: they ask first, and Lexical makes the change.
  func testReplacingAWordElsewhere() throws {
    type("teh end")
    XCTAssertFalse(view.shouldChangeText(in: NSRange(location: 0, length: 3), replacementString: "their"))
    XCTAssertEqual(paragraphs, ["their end"])
    XCTAssertEqual(view.selectedRange(), NSRange(location: 9, length: 0), "the caret stays with its letters")
    try assertInStep()
  }

  // MARK: - Pasteboard

  func testDraggingAndServices() {
    type("One two\nThree")
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    view.setSelectedRange(NSRange(location: 4, length: 5))
    pasteboard.clearContents()
    XCTAssertTrue(view.writeSelection(to: pasteboard, types: view.writablePasteboardTypes))
    XCTAssertEqual(pasteboard.string(forType: .string), "two\nT")
    view.setSelectedRange(NSRange(location: 0, length: 0))
    XCTAssertTrue(view.readSelection(from: pasteboard, type: .string))
    XCTAssertEqual(paragraphs, ["two", "TOne two", "Three"])
  }

  // MARK: - Room

  func testItScrollsOrIsAsHighAsItsText() {
    type((0..<30).map { "Line \($0)" }.joined(separator: "\n"))
    lexicalView.layoutSubtreeIfNeeded()
    XCTAssertGreaterThan(view.frame.height, 400)
    XCTAssertEqual(view.visibleRect.height, 200)
    type("\nThe last")
    XCTAssertTrue(view.visibleRect.insetBy(dx: -1, dy: -1).contains(view.caretRect(at: view.selectedRange().location)), "the caret stays in sight")
    XCTAssertEqual(view.frame.height, view.sizeThatFits(lexicalView.bounds.size).height)

    lexicalView.isScrollEnabled = false
    lexicalView.layoutSubtreeIfNeeded()
    XCTAssertNil(view.enclosingScrollView)
    XCTAssertEqual(view.frame, lexicalView.bounds)
    XCTAssertTrue(view.isFirstResponder)

    lexicalView.isScrollEnabled = true
    lexicalView.layoutSubtreeIfNeeded()
    XCTAssertGreaterThan(view.frame.height, 400)
  }

  func testItIsATextAreaToVoiceOver() {
    type("Words")
    XCTAssertEqual(view.accessibilityRole(), .textArea)
    XCTAssertEqual(view.accessibilityValue() as? String, "Words")
  }

  /// Nothing keeps a closed text view.
  func testItGoesAway() {
    weak var gone: TextView?
    autoreleasepool {
      tearDown()
      setUp()
      type("Words")
      gone = view
      window.makeFirstResponder(nil)
      window.contentView = nil
      lexicalView = nil
    }
    // AppKit lets go of it a moment later.
    for _ in 0..<50 where gone != nil { autoreleasepool { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) } }
    XCTAssertNil(gone)
  }
}
#endif
