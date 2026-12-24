/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

import XCTest

@testable import Lexical

@MainActor
final class ParagraphSpaceTests: XCTestCase {
  private var keys: [NodeKey] = []

  private func makeView(_ paragraphs: [String]) throws -> LexicalView {
    let theme = Theme()
    theme.paragraph = [.font: UIFont.systemFont(ofSize: 20)]
    let view = LexicalView(editorConfig: EditorConfig(theme: theme, plugins: []), featureFlags: FeatureFlags())
    view.frame = CGRect(x: 0, y: 0, width: 300, height: 400)
    try view.editor.update {
      guard let root = getRoot() else { return }
      try root.getChildren().forEach { try $0.remove() }
      keys = []
      for text in paragraphs {
        let paragraph = createParagraphNode()
        if !text.isEmpty { try paragraph.append([createTextNode(text: text)]) }
        try root.append([paragraph])
        keys.append(paragraph.key)
      }
    }
    view.layoutIfNeeded()
    return view
  }

  private func space(_ paragraph: Int, _ height: CGFloat = 40, _ view: UIView = UIView()) -> ParagraphSpace {
    ParagraphSpace(key: keys[paragraph], height: height, view: view)
  }

  /// The top of the line that has this text.
  private func top(of text: String, in view: LexicalView, line: UInt = #line) throws -> CGFloat {
    let range = (view.text as NSString).range(of: text)
    XCTAssertNotEqual(range.location, NSNotFound, line: line)
    let glyph = view.layoutManager.glyphIndexForCharacter(at: range.location)
    return view.layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + view.textView.textContainerInset.top
  }

  private func caret(_ view: LexicalView, at location: Int) throws -> CGRect {
    view.textView.selectedRange = NSRange(location: location, length: 0)
    return view.textView.caretRect(for: try XCTUnwrap(view.textView.selectedTextRange).start)
  }

  private func remove(_ paragraph: Int, from view: LexicalView) throws {
    try view.editor.update { try getNodeByKey(key: keys[paragraph])?.remove() }
    view.layoutIfNeeded()
  }

  func testASpaceIsOpenBelowItsParagraphAndIsNotText() throws {
    let view = try makeView(["one", "two", "three"])
    let before = view.attributedText
    let (one, two, three) = (try top(of: "one", in: view), try top(of: "two", in: view), try top(of: "three", in: view))
    let height = view.textView.contentSize.height

    let mark = UIView()
    view.setParagraphSpaces([space(0, 40, mark)])
    view.layoutIfNeeded()
    XCTAssertEqual(try top(of: "one", in: view), one, accuracy: 0.5)
    XCTAssertEqual(try top(of: "two", in: view), two + 40, accuracy: 0.5)
    XCTAssertEqual(try top(of: "three", in: view), three + 40, accuracy: 0.5)
    XCTAssertEqual(mark.frame.minY, two, accuracy: 0.5)
    XCTAssertEqual(mark.frame.height, 40)
    XCTAssertEqual(mark.frame.width, view.textLayoutWidth)
    XCTAssertTrue(mark.superview === view.textView)
    XCTAssertEqual(view.textView.contentSize.height, height + 40, accuracy: 1)
    XCTAssertEqual(view.attributedText, before)

    view.setParagraphSpaces([])
    view.layoutIfNeeded()
    XCTAssertEqual(try top(of: "two", in: view), two, accuracy: 0.5)
    XCTAssertEqual(view.textView.contentSize.height, height, accuracy: 1)
    XCTAssertNil(mark.superview)
  }

  func testASpaceIsBelowTheLastLineOfAWrappedParagraphAtTheEndOfTheText() throws {
    let view = try makeView(["one", String(repeating: "many words ", count: 12) + "last"])
    let height = view.textView.contentSize.height
    let mark = UIView()
    view.setParagraphSpaces([space(1, 40, mark)])
    view.layoutIfNeeded()
    let last = try top(of: "last", in: view)
    XCTAssertEqual(mark.frame.minY, last + UIFont.systemFont(ofSize: 20).lineHeight, accuracy: 1)
    XCTAssertEqual(view.textView.contentSize.height, height + 40, accuracy: 1)

    view.textView.selectedRange = NSRange(location: view.text.utf16.count, length: 0)
    view.textView.insertText(String(repeating: " more words", count: 6))
    view.layoutIfNeeded()
    XCTAssertGreaterThan(try top(of: "more words", in: view), 0)
    let end = view.layoutManager.lineFragmentRect(forGlyphAt: view.layoutManager.numberOfGlyphs - 1, effectiveRange: nil)
    XCTAssertEqual(mark.frame.maxY, end.maxY + view.textView.textContainerInset.top, accuracy: 0.5)
    XCTAssertEqual(end.height, UIFont.systemFont(ofSize: 20).lineHeight + 40, accuracy: 1)
    let heights = lineHeights(view)
    XCTAssertEqual(heights.filter { $0 > 50 }.count, 1, "\(heights)")
  }

  private func lineHeights(_ view: LexicalView) -> [CGFloat] {
    var heights: [CGFloat] = []
    view.layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: view.layoutManager.numberOfGlyphs)) { rect, _, _, _, _ in
      heights.append(rect.height)
    }
    return heights
  }

  func testASpaceBelowAnEmptyLastParagraph() throws {
    for paragraphs in [["one", ""], [""]] {
      let view = try makeView(paragraphs)
      let height = view.textView.contentSize.height
      let caretBefore = try caret(view, at: view.text.utf16.count)
      let mark = UIView()
      view.setParagraphSpaces([space(paragraphs.count - 1, 40, mark)])
      view.layoutIfNeeded()
      XCTAssertEqual(view.textView.contentSize.height, height + 40, accuracy: 1)
      let caretAfter = try caret(view, at: view.text.utf16.count)
      XCTAssertEqual(caretAfter.minY, caretBefore.minY, accuracy: 0.01)
      XCTAssertEqual(caretAfter.height, caretBefore.height, accuracy: 0.01)
      XCTAssertGreaterThanOrEqual(mark.frame.minY, caretBefore.maxY - 1)
      XCTAssertLessThan(mark.frame.minY, caretBefore.maxY + 10)
    }
  }

  func testASpaceStaysWithItsParagraphWhileTheTextChanges() throws {
    let view = try makeView(["one", "two", "three"])
    let mark = UIView()
    view.setParagraphSpaces([space(1, 40, mark)])
    view.layoutIfNeeded()

    // Above it, in it, at its end, and a new paragraph right after it.
    view.textView.selectedRange = NSRange(location: 3, length: 0)
    view.textView.insertText("\n")
    view.textView.insertText("new")
    view.layoutIfNeeded()
    XCTAssertEqual(view.text, "one\nnew\ntwo\nthree")
    XCTAssertEqual(mark.frame.maxY, try top(of: "three", in: view), accuracy: 0.5)
    XCTAssertEqual(lineHeights(view).filter { $0 > 50 }.count, 1)

    view.textView.selectedRange = NSRange(location: 11, length: 0)
    view.textView.insertText("!")
    view.layoutIfNeeded()
    XCTAssertEqual(view.text, "one\nnew\ntwo!\nthree")
    XCTAssertEqual(mark.frame.maxY, try top(of: "three", in: view), accuracy: 0.5)
    XCTAssertEqual(lineHeights(view).filter { $0 > 50 }.count, 1)

    view.textView.insertText("\n")
    view.textView.insertText("after")
    view.layoutIfNeeded()
    XCTAssertEqual(view.text, "one\nnew\ntwo!\nafter\nthree")
    XCTAssertEqual(mark.frame.maxY, try top(of: "after", in: view), accuracy: 0.5)
    XCTAssertEqual(lineHeights(view).filter { $0 > 50 }.count, 1)

    // Joined with the paragraph below.
    for _ in 0..<6 { view.textView.deleteBackward() }
    view.layoutIfNeeded()
    XCTAssertEqual(view.text, "one\nnew\ntwo!\nthree")
    view.textView.selectedRange = NSRange(location: 13, length: 0)
    view.textView.deleteBackward()
    view.layoutIfNeeded()
    XCTAssertEqual(view.text, "one\nnew\ntwo!three")
    XCTAssertEqual(mark.frame.minY, try top(of: "two", in: view) + UIFont.systemFont(ofSize: 20).lineHeight, accuracy: 1)
    XCTAssertEqual(lineHeights(view).filter { $0 > 50 }.count, 1)
  }

  func testASpaceIsClosedWhileItsParagraphIsNotThere() throws {
    let view = try makeView(["one", "two", "three"])
    let height = view.textView.contentSize.height
    let mark = UIView()
    view.setParagraphSpaces([space(1, 40, mark)])
    view.layoutIfNeeded()
    let state = view.editor.getEditorState()

    try remove(1, from: view)
    XCTAssertEqual(view.text, "one\nthree")
    XCTAssertTrue(mark.isHidden)
    XCTAssertTrue(lineHeights(view).allSatisfy { $0 < 50 })
    XCTAssertEqual(view.paragraphSpaces.count, 1)

    try view.editor.setEditorState(state)
    view.layoutIfNeeded()
    XCTAssertEqual(view.text, "one\ntwo\nthree")
    XCTAssertFalse(mark.isHidden)
    XCTAssertEqual(mark.frame.maxY, try top(of: "three", in: view), accuracy: 0.5)
    XCTAssertEqual(view.textView.contentSize.height, height + 40, accuracy: 1)
  }

  func testSpacesBelowOneParagraphStandInTheOrderGiven() throws {
    let view = try makeView(["one", "two"])
    let two = try top(of: "two", in: view)
    let first = UIView(), second = UIView()
    view.setParagraphSpaces([space(0, 40, first), space(0, 30, second)])
    view.layoutIfNeeded()
    XCTAssertEqual(first.frame.minY, two, accuracy: 0.5)
    XCTAssertEqual(second.frame.minY, two + 40, accuracy: 0.5)
    XCTAssertEqual(try top(of: "two", in: view), two + 70, accuracy: 0.5)

    // One goes, and the view of the other stays where it is in the window.
    view.setParagraphSpaces([space(0, 30, second)])
    view.layoutIfNeeded()
    XCTAssertNil(first.superview)
    XCTAssertEqual(second.frame.minY, two, accuracy: 0.5)
  }

  func testTheCaretIsWhereItWasAroundASpace() throws {
    for paragraphs in [["one", "two"], ["one", ""]] {
      let view = try makeView(paragraphs)
      let above = try caret(view, at: 3), below = try caret(view, at: 4)
      view.setParagraphSpaces([space(0)])
      view.layoutIfNeeded()
      XCTAssertEqual(try caret(view, at: 3), above)
      XCTAssertEqual(try caret(view, at: 4).minY, below.minY + 40, accuracy: 0.5)
      XCTAssertEqual(try caret(view, at: 4).height, below.height)
    }
  }

  func testSelectedTextIsMarkedWithoutTheSpaceBelowIt() throws {
    let view = try makeView(["one", "two"])
    func selected() throws -> [CGRect] {
      let start = view.textView.beginningOfDocument
      let range = try XCTUnwrap(view.textView.textRange(from: start, to: try XCTUnwrap(view.textView.position(from: start, offset: 3))))
      return view.textView.selectionRects(for: range).map(\.rect)
    }
    let before = try selected()
    view.setParagraphSpaces([space(0), space(0, 30)])
    view.layoutIfNeeded()
    let after = try selected()
    XCTAssertEqual(after.count, before.count)
    for (one, other) in zip(after, before) {
      XCTAssertEqual(one.minX, other.minX, accuracy: 0.5)
      XCTAssertEqual(one.maxX, other.maxX, accuracy: 0.5)
      XCTAssertEqual(one.minY, other.minY, accuracy: 0.5)
      XCTAssertEqual(one.maxY, other.maxY, accuracy: 1)
    }
  }

  func testABackgroundDrawnForAParagraphLeavesTheSpaceBelowItOut() throws {
    for granularity in [CustomDrawingGranularity.singleParagraph, .contiguousParagraphs] {
      let view = try makeView(["one", "two"])
      let key = NSAttributedString.Key("test-background")
      var drawn: [CGFloat] = []
      try view.editor.registerCustomDrawing(customAttribute: key, layer: .background, granularity: granularity) { _, _, _, _, _, _, rect, _ in
        drawn.append(rect.height)
      }
      view.textStorage.mode = .controllerMode
      view.textStorage.addAttribute(key, value: true, range: NSRange(location: 0, length: 3))
      view.textStorage.mode = .none
      func draw() {
        _ = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 400)).image { _ in
          view.layoutManager.drawBackground(forGlyphRange: NSRange(location: 0, length: view.layoutManager.numberOfGlyphs), at: .zero)
        }
      }
      draw()
      let before = try XCTUnwrap(drawn.last)
      view.setParagraphSpaces([space(0)])
      view.layoutIfNeeded()
      draw()
      XCTAssertEqual(try XCTUnwrap(drawn.last), before, accuracy: 0.5)
    }
  }

  private final class Touch: UITapGestureRecognizer {
    var point = CGPoint.zero
    weak var reference: UIView?
    override func location(in view: UIView?) -> CGPoint { reference?.convert(point, to: view) ?? point }
  }

  func testATouchInASpaceIsNotForTheText() throws {
    let view = try makeView(["one", "two"])
    let mark = UIView()
    view.setParagraphSpaces([space(0, 40, mark)])
    view.layoutIfNeeded()
    let tap = Touch()
    tap.reference = view.textView
    view.textView.addGestureRecognizer(tap)
    tap.point = CGPoint(x: mark.frame.midX, y: mark.frame.midY)
    XCTAssertFalse(view.textView.gestureRecognizerShouldBegin(tap))
    tap.point.y = mark.frame.maxY + 5
    XCTAssertTrue(view.textView.gestureRecognizerShouldBegin(tap))
    XCTAssertTrue(view.textView.hitTest(CGPoint(x: mark.frame.midX, y: mark.frame.midY), with: nil) === mark)
  }

  func testASpaceIsReadInItsPlace() throws {
    let view = try makeView(["one", "two"])
    let mark = UIView(), last = UIView()
    XCTAssertNil(view.accessibilityElements)
    mark.accessibilityLabel = "Mark"
    last.accessibilityLabel = "Last"
    view.setParagraphSpaces([space(0, 40, mark), space(0, 40, last), space(1, 40, last)])
    XCTAssertEqual(view.textStorage.readingSpaces(in: NSAttributedString(string: "one\ntwo")).string, "one\nMark\nLast\ntwo\nLast")
    view.setParagraphSpaces([space(0, 40, mark)])
    XCTAssertEqual(view.accessibilityElements?.count, 2)
    try remove(0, from: view)
    XCTAssertEqual(view.accessibilityElements?.count ?? 0, 0)
  }
}
