# Lexical iOS

An extensible text editor/renderer written in Swift, built on top of TextKit, and sharing a philosophy and API with [Lexical JavaScript](https://lexical.dev).

## Status

Lexical iOS is used in multiple apps at Meta, including rendering feed posts that contain inline images in Workplace iOS.

Lexical iOS is in pre-release with no guarantee of support.

For changes between versions, see the [Lexical iOS Changelog](https://github.com/facebook/lexical-ios/blob/main/Lexical/Documentation.docc/Changelog.md).

## Fork Divergence (Public)

This is a **hard fork** of `facebook/lexical-ios`. It no longer tracks upstream: the `upstream` remote is kept for reference only, there is no rebase-friendliness guarantee, and divergent files are restructured freely. It exists to serve the [MarkdownEditor](https://github.com/jcfontecha) package, which pins this fork by exact version tag.

### What diverges, and why

**Caret geometry (`TextView.swift`, +~395 lines).** `caretRect(for:)` is reimplemented on font metrics instead of UIKit's default: `fontMetricsCaretRect` stands on the baseline of the *visual* line and is as high as the font, from ascender to descender (`LetterHeight.swift`), so line heights and paragraph spacing never stretch it; `selectionRects(for:)` measures the handles and the highlight the same way, filling the lines within a paragraph but not the space between two. `caretX` resolves the visual-line start via `lineFragmentRect` so soft-wrapped lines position correctly with `headIndent`/`firstLineHeadIndent`, and the no-glyph fallback includes `lineSpacing` in its line advance. A `TextViewCursorDelegate` protocol allows host-side overrides. This machinery is TextKit 1 (`NSLayoutManager`) by construction.

**Reconciler & selection (`Reconciler.swift`, `SelectionUtils.swift`, `FrontendProtocol.swift`, `RangeSelection.swift`).** From the canonical-state work:

- `Reconciler.normalizedDeletionRanges(_:)` merges overlapping `rangesToDelete` before they are applied to TextStorage.
- `FrontendProtocol.prepareForNativeSelectionDuringTextStorageEditing(_:)` (implemented by `TextView`, `LexicalView`, and the read-only TextKit context) pre-stages the post-edit native selection so UIKit never observes a stale caret mid-reconcile.
- `SelectionUtils.createNativeSelection(from:rangeCache:)` takes an explicit range cache so native selections can be built from the reconciler's in-progress state.
- `RangeSelection.deleteCharacter` re-anchors first-block headings/quotes/code on a caret anchor, and `removeText` uses invisible-aware emptiness checks.
- `EditorHistoryPlugin/History.swift` coalescing adjustments.

**Caret-anchor (ZWSP) invariant (`TextUtils.swift`, `ListItemNode.swift`, `ListStyleEvents.swift`, `RangeSelection.swift`).** Empty list items (and some converted blocks) are seeded with a zero-width-space text node so the caret has a text anchor and bullets render. The canonical API lives in `TextUtils.swift` and is public — `emptyTextCaretAnchor`, `emptyTextInvisibleScalarValues`, `textContentRemovingEmptyInvisibles(_:)`, `isTextContentEmptyIgnoringEmptyInvisibles(_:trim:)`, `emptyTextInvisibleScalarCount(in:)` — and is the **single source of truth** for "visibly empty" decisions in the fork and in consumers. `ListItemNode.isEffectivelyEmpty()` and `insertNewAfter` use it; `insertNewAfter` also avoids leaking the anchor into split paragraphs. Tradeoff: synthetic content exists in the node tree and every emptiness/offset decision must go through these helpers.

**List styling & theme extension points (`Theme.swift`, `ListPlugin.swift`, `ListItemNode.swift`, `NSAttributedStringKey+Extensions.swift`, `AttributesUtils.swift`).** `indentSize`, `listBulletMargin`, `listBulletTextSpacing`, `listSpacing`, bullet size/weight/vertical-offset attributes.

**Code block drawing (`CodeNode.swift`).** `CodeBlockCustomDrawingAttributes` gains `cornerRadius` and `horizontalInset` for rounded, inset code-block backgrounds.

**Placeholder behavior (`Events.swift`, `TextUtils.swift`, `LexicalView.swift`).** Placeholder refresh after insert; placeholders allowed on a single empty heading (start-with-title UX).

**Command listener ordering (`Editor.swift`, `Updates.swift`).** Listeners registered at the same `CommandPriority` fire in registration order; priority tiers still dispatch Critical -> High -> Normal -> Low -> Editor.

**NodeState (`NodeState.swift`, `Node.swift`, `SelectionHelpers.swift`).** Every node can carry typed, namespaced, copy-on-write state through `NodeStateKey`. Non-default values serialize under Lexical JS's reserved `"$"` object; unknown keys survive decode/encode, and state follows writable clones, history snapshots, and Lexical clipboard copies.

**Per-instance block spacing (`Node.swift`, `Constants.swift`, `AttributesUtils.swift`, `Reconciler.swift`, `LayoutManagerDelegate.swift`).** `BlockLevelAttributes` is publicly readable and defaulted, and each node can add or clear instance spacing through NodeState without replacing theme spacing. Reconciliation resets cleared values, bottom spacing uses the correct asymmetric base, and first-root-block top spacing now contributes to actual TextKit layout height.

**Node geometry and layout changes (`Editor.swift`, `LexicalView.swift`, `LayoutManager.swift`).** Consumers can query reconciled character ranges and batched `LexicalView` rectangles by node key, including empty and offscreen blocks, then subscribe to coalesced post-layout invalidations through `registerLayoutListener(_:)`.

**Strict per-block Markdown export (`LexicalMarkdown.swift`).** `LexicalMarkdown.generateMarkdown(from: Node)` formats exactly one block through its existing `NodeMarkdownBlockSupport` exporter, removes the synthetic zero-width caret anchor, and throws when the supplied node does not support block Markdown export. This is the strict control-flow path for consumers whose source of truth is an ordered block list; the legacy whole-document exporter remains unchanged.

**Drawing without a node change (`TextStorage.swift`, `LexicalView.swift`).** `LexicalView.setRenderingAttributes(_:)` lays colours and backgrounds over ranges of the text while it is drawn. They are never in the storage, the node tree or the history, and leave the characters that are edited.

**Room below a paragraph (`ParagraphSpace.swift`, `TextStorage.swift`, `LayoutManager.swift`, `TextView.swift`).** `LexicalView.setParagraphSpaces(_:)` keeps room open below blocks, by node key, and lays views of the host over it. It is layout only: the text, the nodes, the history and what is copied stay as they are. The room follows its block through edits, and is closed while the block isn't in the document. Touches there go to the view, and VoiceOver reads its label in its place on the page.

**Fixed line heights and dots (`AttributesUtils.swift`, `LayoutManagerDelegate.swift`, `LayoutManager.swift`, `ListPlugin.swift`).** `.fixedLineHeight` makes every line of a block equally high with its letters and caret in the middle, and `.bulletDiameter` draws a list's bullets as dots. Both are off unless a theme sets them.

**Ends of a range in a neighbour (`RangeSelection.swift`, `Events.swift`, `TextStorage.swift`).** `RangeSelection.excludeEmptyEdges()` takes the ends of a range out of text nodes it covers nothing of, so an autocorrected or composed word keeps its own format instead of the one before it. Marked text is found by where it was inserted, which lets a word be composed right beside one of another format.

**Long documents (`Reconciler.swift`, `Utils.swift`, `Node.swift`, `ElementNode.swift`).** Adjoining insertions are fixed as one range, and adding or removing a child of the root marks its neighbours dirty instead of every block.

**macOS (`Platform.swift`, `TextView+AppKit.swift`, `TextView+AppKitGeometry.swift`, `LexicalView+AppKit.swift`).** Lexical runs natively on the Mac around an `NSTextView`, on TextKit 1 as on iOS. The core and the plugins are the same code: `Platform.swift` has the names that differ, `TextView+Editor.swift` and `TextView+CaretGeometry.swift` what both text views do. On the Mac every change AppKit is about to make comes through `shouldChangeText(inRanges:replacementStrings:)`, where Lexical makes it instead, except for marked text, which AppKit handles itself. `swift test` runs the tests on the Mac.

**Plus:** `CodeHighlightPlugin` and `StatePersistencePlugin` additions, `LinkPlugin` adjustments.

Full file list: `git diff --stat upstream/main HEAD -- Lexical Plugins`.

## Playground

We have a sample playground app demonstrating some of Lexical's features:

![Screenshot of playground app](docs/resources/playground.png)

The playground app contains the code for a rich text toolbar. While this is not specifically a reusable toolbar that you can drop straight into your projects, its code should provide a good starting point for you to customise.

This playground app is very new, and many more features will come in time!

## Requirements
Lexical iOS is written in Swift, and targets iOS 13 and above, and macOS 14 and above with AppKit. (Note that the Playground app requires at least iOS 14, due to use of UIKit features such as UIMenu.)

## Building Lexical
We provide a Swift package file that is sufficient to build Lexical core. Add this as a dependency of your app to use Lexical.

Some plugins included in this repository do not yet have package files. (This is because we use a different build system internally at Meta. Adding these would be an easy PR if you want to start contributing to Lexical!)

## Using Lexical in your app
For editable text with Lexical, instantiate a `LexicalView`. To configure it with plugins and a theme, you can create an `EditorConfig` to pass in to the `LexicalView`'s initialiser.

To programatically work with the data within your `LexicalView`, you need access to the `Editor`. You can then call `editor.update {}`, and inside that closure you can use the Lexical API.

For more information, see the documentation.

## Full documentation
Read [the Lexical iOS documentation](https://facebook.github.io/lexical-ios/documentation/lexical/). 

## Join the Lexical community
Join us at [our Discord server](https://discord.gg/KmG4wQnnD9), where you can talk with the Lexical team and other users.

See the [CONTRIBUTING](CONTRIBUTING.md) file for how to help out.

## Tests
Lexical has a suite of unit tests, in XCTest format, which can be run from within Xcode. We do not currently have any end-to-end tests.

## License
Lexical is [MIT licensed](https://github.com/facebook/lexical/blob/main/LICENSE).
