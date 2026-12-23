/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

import XCTest

@testable import Lexical

/// Adding, moving and removing blocks.
@MainActor
final class RootChildrenTests: XCTestCase {
  private var view: LexicalView!

  override func setUp() async throws {
    view = LexicalView(editorConfig: EditorConfig(theme: Theme(), plugins: []), featureFlags: FeatureFlags())
  }

  private func makeBlock(_ text: String) throws -> ElementNode {
    let block: ElementNode = text.hasPrefix("H") ? createHeadingNode(headingTag: .h1) : createParagraphNode()
    try block.append([createTextNode(text: text)])
    return block
  }

  private func load(_ texts: [String]) throws {
    try view.editor.update {
      guard let root = getRoot() else { return }
      try root.getChildren().forEach { try $0.remove() }
      try root.append(try texts.map(makeBlock))
    }
  }

  func testOnlyWhatIsNextToABlockIsWorkedOnWhenItComesOrGoes() throws {
    try load((0..<200).map { "Block \($0)" })
    var dirty = 0
    let remove = view.editor.registerUpdateListener { _, _, nodes in dirty = max(dirty, nodes.count) }
    defer { remove() }
    try view.editor.update { _ = try getRoot()?.getChildAtIndex(index: 100)?.insertAfter(nodeToInsert: self.makeBlock("New")) }
    try view.editor.update { try getRoot()?.getChildAtIndex(index: 50)?.remove() }
    XCTAssertGreaterThan(dirty, 0)
    XCTAssertLessThan(dirty, 12)
  }

  func testTheTextIsThatOfTheBlocksAfterAnyChange() throws {
    var random = Generator(state: 7), texts = (0..<6).map { "Block \($0)" }
    try load(texts)
    for round in 0..<400 {
      let place = texts.isEmpty ? 0 : Int.random(in: 0..<texts.count, using: &random), other = texts.isEmpty ? 0 : Int.random(in: 0..<texts.count, using: &random)
      let new = (Bool.random(using: &random) ? "H" : "P") + "\(round)"
      let change = texts.count < 3 ? 0 : Int.random(in: 0..<7, using: &random)
      try view.editor.update {
        guard let root = getRoot() else { return }
        let node = root.getChildAtIndex(index: place), target = root.getChildAtIndex(index: other)
        switch change {
        case 0: try root.append([self.makeBlock(new)])
        case 1: _ = try node?.insertAfter(nodeToInsert: self.makeBlock(new))
        case 2: _ = try node?.insertBefore(nodeToInsert: self.makeBlock(new))
        case 3: try node?.remove()
        case 4: _ = try node?.replace(replaceWith: self.makeBlock(new))
        case 5: if let node, let target, place != other { _ = try target.insertBefore(nodeToInsert: node) }
        default: if let node, let last = root.getLastChild(), last.key != node.key { _ = try last.insertAfter(nodeToInsert: node) }
        }
      }
      switch change {
      case 0: texts.append(new)
      case 1: texts.insert(new, at: place + 1)
      case 2: texts.insert(new, at: place)
      case 3: texts.remove(at: place)
      case 4: texts[place] = new
      case 5: if place != other { let text = texts.remove(at: place); texts.insert(text, at: other > place ? other - 1 : other) }
      default: texts.append(texts.remove(at: place))
      }
      var blocks: [String] = []
      try view.editor.read { blocks = getRoot()?.getChildren().map { $0.getTextContent().trimmingCharacters(in: .newlines) } ?? [] }
      XCTAssertEqual(blocks, texts, "round \(round), change \(change)")
      XCTAssertEqual(view.text, texts.joined(separator: "\n"), "round \(round), change \(change)")
      guard blocks == texts, view.text == texts.joined(separator: "\n") else { return }
    }
  }
}

private struct Generator: RandomNumberGenerator {
  var state: UInt64
  mutating func next() -> UInt64 {
    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return state ^ (state >> 29)
  }
}
