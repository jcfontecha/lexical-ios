/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

@testable import Lexical
import XCTest

/// The format of words that take the place of others, right beside words of another format.
final class ReplacedFormatTests: XCTestCase {
  private let view = LexicalView(editorConfig: EditorConfig(theme: Theme(), plugins: []), featureFlags: FeatureFlags())
  private var editor: Editor { view.editor }

  override func setUp() async throws {
    try await super.setUp()
    try editor.update {
      guard let root = getRoot() else { return XCTFail("There is no root") }
      for child in root.getChildren() { try child.remove() }
      let paragraph = createParagraphNode(), bold = createTextNode(text: "teh")
      var format = TextFormat()
      format.bold = true
      _ = try bold.setFormat(format: format)
      try paragraph.append([createTextNode(text: "one "), bold, createTextNode(text: " two")])
      try root.append([paragraph])
    }
  }

  private func pieces() throws -> [String] {
    var pieces: [String] = []
    try editor.read {
      pieces = (getRoot()?.getFirstChild() as? ParagraphNode)?.getChildren().compactMap { $0 as? TextNode }.map { ($0.getFormat().bold ? "*" : "") + $0.getTextPart() } ?? []
    }
    return pieces
  }

  func testACorrectedWordKeepsItsFormat() throws {
    view.textView.selectedRange = NSRange(location: 7, length: 0)
    // As the keyboard does it, without the selection.
    view.textStorage.replaceCharacters(in: NSRange(location: 4, length: 3), with: "the")
    XCTAssertEqual(try pieces(), ["one ", "*the", " two"])
  }

  func testAWordComposedInPlaceOfAnotherKeepsItsFormat() throws {
    view.textView.selectedRange = NSRange(location: 4, length: 3)
    view.textView.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0))
    view.textView.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0))
    XCTAssertEqual(view.nativeSelection.markedRange.map { (view.text as NSString).substring(with: $0) }, "にほ")
    view.textView.unmarkText()
    XCTAssertEqual(try pieces(), ["one ", "*にほ", " two"])
  }

  func testTheEndsOfARangeLeaveNodesItHasNothingOf() throws {
    try editor.update {
      guard let texts = (getRoot()?.getFirstChild() as? ParagraphNode)?.getChildren() else { return XCTFail("There is no text") }
      let range = RangeSelection(
        anchor: Point(key: texts[2].key, offset: 0, type: .text), focus: Point(key: texts[0].key, offset: 4, type: .text), format: TextFormat())
      try range.excludeEmptyEdges()
      XCTAssertEqual([range.anchor.key, range.focus.key], [texts[1].key, texts[1].key])
      XCTAssertEqual([range.anchor.offset, range.focus.offset], [3, 0])
    }
  }
}
