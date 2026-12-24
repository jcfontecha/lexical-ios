/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

import XCTest

@testable import Lexical

@MainActor
final class RenderingTests: XCTestCase {
  private func makeView(_ text: String, paragraph: Theme.AttributeDict = [:]) throws -> LexicalView {
    let theme = Theme()
    theme.paragraph = paragraph.merging([.font: PlatformFont.systemFont(ofSize: 20), .foregroundColor: PlatformColor.black]) { $1 }
    let view = LexicalView(editorConfig: EditorConfig(theme: theme, plugins: []), featureFlags: FeatureFlags())
    view.frame = CGRect(x: 0, y: 0, width: 300, height: 200)
    view.textView.backgroundColor = .white
    try view.editor.update {
      guard let root = getRoot() else { return }
      try root.getChildren().forEach { try $0.remove() }
      let paragraph = createParagraphNode()
      try paragraph.append([createTextNode(text: text)])
      try root.append([paragraph])
    }
    view.layoutIfNeeded()
    return view
  }

  /// How many pixels of the view are of about this color.
  private func pixels(_ view: LexicalView, _ isWanted: (_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> Bool) throws -> Int {
    let width = 300, height = 200
    var bytes = [UInt8](repeating: 255, count: width * height * 4)
    let context = try XCTUnwrap(
      CGContext(
        data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    draw(in: context) {
      let all = NSRange(location: 0, length: view.layoutManager.numberOfGlyphs)
      view.layoutManager.drawBackground(forGlyphRange: all, at: .zero)
      view.layoutManager.drawGlyphs(forGlyphRange: all, at: .zero)
    }
    return stride(from: 0, to: bytes.count, by: 4).count { isWanted(bytes[$0], bytes[$0 + 1], bytes[$0 + 2]) }
  }

  func testRenderingAttributesAreDrawnAndLeaveTheTextAsItIs() throws {
    let view = try makeView("some words here")
    let before = view.attributedText
    let isRed: (UInt8, UInt8, UInt8) -> Bool = { $0 > 200 && $1 < 80 && $2 < 80 }
    XCTAssertEqual(try pixels(view, isRed), 0)

    view.setRenderingAttributes([RenderingAttributes(range: NSRange(location: 5, length: 5), attributes: [.foregroundColor: PlatformColor.red])])
    XCTAssertGreaterThan(try pixels(view, isRed), 20)
    XCTAssertGreaterThan(try pixels(view) { $0 < 60 && $1 < 60 && $2 < 60 }, 20)
    XCTAssertEqual(view.attributedText, before)

    view.setRenderingAttributes([])
    XCTAssertEqual(try pixels(view, isRed), 0)
  }

  func testRenderingAttributesOutsideTheTextAreLeftOut() throws {
    let view = try makeView("some words")
    view.setRenderingAttributes([
      RenderingAttributes(range: NSRange(location: 5, length: 50), attributes: [.foregroundColor: PlatformColor.red]),
      RenderingAttributes(range: NSRange(location: 40, length: 2), attributes: [.foregroundColor: PlatformColor.red]),
    ])
    XCTAssertEqual(view.textStorage.renderingAttributes.map(\.range), [NSRange(location: 5, length: 5)])
  }

  func testRenderingAttributesAreGoneWhenTheTextChanges() throws {
    let view = try makeView("some words")
    view.setRenderingAttributes([RenderingAttributes(range: NSRange(location: 0, length: 4), attributes: [.foregroundColor: PlatformColor.red])])
    view.textView.selectedRange = NSRange(location: 10, length: 0)
    view.textView.insertText("!")
    XCTAssertEqual(view.text, "some words!")
    XCTAssertTrue(view.textStorage.renderingAttributes.isEmpty)
  }

  func testCustomDrawingSeesRenderingAttributes() throws {
    let view = try makeView("some words here"), key = NSAttributedString.Key("test.mark")
    var drawn: [NSRange] = []
    try view.editor.registerCustomDrawing(customAttribute: key, layer: .background, granularity: .characterRuns) { _, _, _, _, range, _, _, _ in
      drawn.append(range)
    }
    view.setRenderingAttributes([RenderingAttributes(range: NSRange(location: 5, length: 5), attributes: [key: true])])
    _ = try pixels(view) { _, _, _ in false }
    XCTAssertEqual(drawn, [NSRange(location: 5, length: 5)])
  }

  func testFixedLineHeightIsTheHeightOfEveryLineWithItsLettersInTheMiddle() throws {
    let font = PlatformFont.systemFont(ofSize: 20)
    let view = try makeView("some words that go on for more than one line of it 🙂 日本語", paragraph: [.fixedLineHeight: CGFloat(30)])
    let layout = view.layoutManager
    var lines = 0
    layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { rect, _, _, glyphs, _ in
      XCTAssertEqual(rect.height, 30, accuracy: 0.01)
      XCTAssertEqual(layout.location(forGlyphAt: glyphs.location).y, (30 - font.lineHeight) / 2 + font.ascender, accuracy: 0.6)
      lines += 1
    }
    XCTAssertGreaterThan(lines, 1)

    let caret = try view.caretRect(at: 0)
    XCTAssertEqual(caret.midY - view.topInset, 15, accuracy: 0.6)
    XCTAssertEqual(caret.height, font.lineHeight, accuracy: 0.6)
  }

  func testTheMenuOverSelectedTextCanBeChanged() throws {
    final class Delegate: NSObject, LexicalViewDelegate {
      var range: NSRange?
      func textViewDidBeginEditing(textView: LexicalView) {}
      func textViewDidEndEditing(textView: LexicalView) {}
      func textViewShouldChangeText(_ textView: LexicalView, range: NSRange, replacementText text: String) -> Bool { true }
      func textView(_ textView: LexicalView, editMenuForTextIn range: NSRange, suggestedActions: [PlatformMenuElement]) -> PlatformMenu? {
        self.range = range
        #if canImport(UIKit)
        return UIMenu(title: "own", children: suggestedActions)
        #else
        let menu = NSMenu(title: "own")
        menu.items = suggestedActions
        return menu
        #endif
      }
    }
    let view = try makeView("some words"), delegate = Delegate(), text = view.textView
    view.delegate = delegate
    #if canImport(UIKit)
    let start = try XCTUnwrap(text.position(from: text.beginningOfDocument, offset: 5))
    let range = try XCTUnwrap(text.textRange(from: start, to: text.endOfDocument))
    XCTAssertEqual(text.editMenu(for: range, suggestedActions: [])?.title, "own")
    #else
    text.selectedRange = NSRange(location: 5, length: 5)
    let system = NSMenu(title: "system")
    system.addItem(withTitle: "Look Up", action: nil, keyEquivalent: "")
    let menu = text.editMenu(suggesting: system)
    XCTAssertEqual(menu.title, "own")
    XCTAssertEqual(menu.items.map(\.title), ["Look Up"])
    #endif
    XCTAssertEqual(delegate.range, NSRange(location: 5, length: 5))
  }
}
