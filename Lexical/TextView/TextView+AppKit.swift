/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#if !canImport(UIKit)
import AppKit

protocol LexicalTextViewDelegate: NSObjectProtocol {
  func textViewDidBeginEditing(textView: TextView)
  func textViewDidEndEditing(textView: TextView)
  func textViewShouldChangeText(_ textView: TextView, range: NSRange, replacementText text: String) -> Bool
  func textView(_ textView: TextView, editMenuForTextIn range: NSRange, suggestedActions: [NSMenuItem]) -> NSMenu?
  func textView(_ textView: TextView, shouldInteractWith URL: URL, in characterRange: NSRange) -> Bool
}

/// Lexical's subclass of NSTextView, on TextKit 1.
///
/// AppKit asks before it changes text itself, and Lexical makes the change instead: see `shouldChangeText(inRanges:replacementStrings:)`.
/// That goes for keys as well as for corrections, dropped text and services, so there is no other way into the text storage.
@objc public class TextView: NSTextView {
  public let editor: Editor

  internal var pasteboard = NSPasteboard.general
  internal var isUpdatingNativeSelection = false
  internal let layoutManagerDelegate = LayoutManagerDelegate()
  internal var nativeSelectionUpdateRecorder: ((NSRange) -> Void)?
  /// Lexical's own edit is under way, and AppKit moves the selection along with the text. Where it belongs is set at the end.
  private var isEditingTextStorage = false
  /// AppKit marks the text that Lexical has put in, or takes the mark off by putting it in again. It goes through the methods
  /// below for that.
  private var isMarkingText = false
  private var isEditingText = false
  /// The mouse has changed the selection, and is still down.
  private var isSelecting = false

  weak var lexicalDelegate: LexicalTextViewDelegate?

  /// Undoes for the Edit menu and its keys. Lexical changes the text itself, so NSTextView has nothing to undo.
  public var editorUndoManager: UndoManager?
  override public var undoManager: UndoManager? { editorUndoManager ?? super.undoManager }

  internal let placeholderLabel = PlaceholderLabel(labelWithString: "")
  /// The layout manager and the container belong to it, and a text view made from a container doesn't keep it.
  private let ownedTextStorage: TextStorage

  // MARK: - Init

  init(editorConfig: EditorConfig, featureFlags: FeatureFlags) {
    let textStorage = TextStorage()
    let layoutManager = LayoutManager()
    layoutManager.delegate = layoutManagerDelegate

    let textContainer = TextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    textContainer.widthTracksTextView = true

    layoutManager.addTextContainer(textContainer)
    textStorage.addLayoutManager(layoutManager)

    editor = Editor(featureFlags: featureFlags, editorConfig: editorConfig)
    textStorage.editor = editor
    ownedTextStorage = textStorage

    super.init(frame: .zero, textContainer: textContainer)

    // The nodes say how text looks, and Lexical has the history.
    isRichText = false
    importsGraphics = false
    usesFontPanel = false
    allowsUndo = false
    drawsBackground = false
    isVerticallyResizable = true
    isHorizontallyResizable = false
    maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    didSetTextContainerInsets()

    placeholderLabel.isHidden = true
    placeholderLabel.setAccessibilityElement(false)
    addSubview(placeholderLabel)
    registerRichText(editor: editor)
  }

  /// This init method is used for unit tests
  convenience init() {
    self.init(editorConfig: EditorConfig(theme: Theme(), plugins: []), featureFlags: FeatureFlags())
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("\(#function) has not been implemented")
  }

  // MARK: - What UITextView has under these names

  public var text: String {
    get { textStorage?.string ?? "" }
    set { string = newValue }
  }

  public var isFirstResponder: Bool { window?.firstResponder === self }

  /// What an input method is putting together, if it is.
  public var markedTextRange: NSRange? { hasMarkedText() ? markedRange() : nil }

  // MARK: - Room

  /// The room around the text. AppKit's own `textContainerInset` has it the same on opposite sides, and is what these come to
  /// on average.
  public var textContainerInsets = NSEdgeInsets(top: 8, left: 5, bottom: 8, right: 5) {
    didSet { didSetTextContainerInsets() }
  }

  private func didSetTextContainerInsets() {
    super.textContainerInset = NSSize(
      width: (textContainerInsets.left + textContainerInsets.right) / 2, height: (textContainerInsets.top + textContainerInsets.bottom) / 2)
    invalidateTextContainerOrigin()
    setNeedsLayout()
    needsDisplay = true
  }

  override public var textContainerInset: NSSize {
    get { super.textContainerInset }
    set { textContainerInsets = NSEdgeInsets(top: newValue.height, left: newValue.width, bottom: newValue.height, right: newValue.width) }
  }

  override public var textContainerOrigin: NSPoint { NSPoint(x: textContainerInsets.left, y: textContainerInsets.top) }

  internal var containerInsets: NSEdgeInsets { textContainerInsets }

  /// How high the text is in this width, with the room around it.
  public func sizeThatFits(_ size: CGSize) -> CGSize {
    guard let layoutManager, let textContainer else { return .zero }
    let width = max(size.width - textContainerInsets.left - textContainerInsets.right, 0), old = textContainer.size
    if old.width != width { textContainer.size = CGSize(width: width, height: old.height) }
    defer { if old.width != width { textContainer.size = old } }
    layoutManager.ensureLayout(for: textContainer)
    let used = layoutManager.usedRect(for: textContainer)
    return CGSize(width: size.width, height: ceil(used.maxY + textContainerInsets.top + textContainerInsets.bottom))
  }

  override public func layout() {
    super.layout()
    placeholderLabel.sizeToFit()
    placeholderLabel.setFrameOrigin(
      CGPoint(x: textContainerInsets.left + (textContainer?.lineFragmentPadding ?? 0) - placeholderLabel.alignmentRectInsets.left, y: textContainerInsets.top))
    (layoutManager as? LayoutManager)?.positionSpaces(in: textContainerInsets)
  }

  override public func setFrameSize(_ newSize: NSSize) {
    let old = frame.size
    super.setFrameSize(newSize)
    guard old != frame.size else { return }
    setNeedsLayout()
    (layoutManager as? LayoutManager)?.noteExternalGeometryChange()
  }

  /// The view this is in says how high it is.
  override public func setConstrainedFrameSize(_ desiredSize: NSSize) {
    var view = superview
    while let parent = view, !(parent is LexicalView) { view = parent.superview }
    guard let view else { return super.setConstrainedFrameSize(desiredSize) }
    view.needsLayout = true
  }

  // MARK: - Selection

  internal var caretRange: NSRange {
    get { selectedRange() }
    set {
      // Setting the same one again would forget which end the arrow keys move, and which line the caret is on.
      guard newValue != selectedRange() else { return }
      setSelectedRange(newValue)
    }
  }

  /// The one way to set a selection, for the mouse and the keys too.
  override public func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
    let old = selectedRanges
    super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
    isSelecting = stillSelecting || isSelecting && selectedRanges == old
    guard !stillSelecting, isSelecting || selectedRanges != old else { return }
    isSelecting = false
    tellSelection()
  }

  /// AppKit sets the same selection again on its own, which says nothing. From code it does, as in UITextView, but for Lexical
  /// itself while it changes the text.
  override public func setSelectedRange(_ range: NSRange) {
    let old = selectedRanges
    super.setSelectedRange(range)
    if selectedRanges == old, !isMarkingText, !editor.isUpdating { tellSelection() }
  }

  private func tellSelection() {
    guard !isUpdatingNativeSelection, !isEditingTextStorage else { return }
    onSelectionChange(editor: editor)
    syncTypingAttributesFromCaret()
  }

  internal func prepareForNativeSelectionDuringTextStorageEditing(_ nativeSelection: NativeSelection?) {
    isEditingTextStorage = nativeSelection != nil
  }

  internal func resetSelectedRange() {
    setSelectedRange(NSRange(location: 0, length: 0))
  }

  // MARK: - Focus

  override public func becomeFirstResponder() -> Bool {
    guard super.becomeFirstResponder() else { return false }
    onSelectionChange(editor: editor)
    if isEditable, !isEditingText {
      isEditingText = true
      lexicalDelegate?.textViewDidBeginEditing(textView: self)
    }
    return true
  }

  override public func resignFirstResponder() -> Bool {
    guard super.resignFirstResponder() else { return false }
    if isEditingText {
      isEditingText = false
      lexicalDelegate?.textViewDidEndEditing(textView: self)
    }
    return true
  }

  // MARK: - Changing text

  /// AppKit is about to change text itself, and Lexical does it instead.
  override public func shouldChangeText(inRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
    if isMarkingText { return true }
    // Without a text it is about how it looks, which the nodes say.
    guard let replacementStrings, isEditable else { return false }
    // From the end, so that the places of the others still count.
    for (range, text) in zip(affectedRanges.map(\.rangeValue), replacementStrings).reversed() { replaceText(in: range, with: text) }
    return false
  }

  /// Replaces text anywhere. The caret stays where it is, unless it is there.
  internal func replaceText(in range: NSRange, with text: String) {
    guard let textStorage = textStorage as? TextStorage, range.upperBound <= textStorage.length, mayChangeText(in: range, to: text) else { return }
    let selection = selectedRange(), length = textStorage.length
    let isElsewhere = selection.location >= range.upperBound || selection.upperBound <= range.location
    let hasLines = text.contains(where: \.isNewline) || (textStorage.string as NSString).rangeOfCharacter(from: .newlines, range: range).location != NSNotFound

    if range == selection || hasLines {
      setSelectedRange(range)
      if text.isEmpty { editor.dispatchCommand(type: .deleteCharacter, payload: true) } else { dispatchInsertText(text) }
      syncNativeSelectionFromLexical()
    } else {
      // A corrected word looks like the one it takes the place of.
      textStorage.replaceCharacters(in: range, with: text)
    }
    if isElsewhere, range != selection {
      let change = selection.location >= range.upperBound ? textStorage.length - length : 0
      setSelectedRange(NSRange(location: min(max(selection.location + change, 0), textStorage.length), length: selection.length))
    }
    didReplaceText()
  }

  override public func insertText(_ string: Any, replacementRange: NSRange) {
    if isMarkingText { return super.insertText(string, replacementRange: replacementRange) }
    let text = (string as? NSAttributedString)?.string ?? string as? String ?? ""
    if hasMarkedText() {
      // What was put together goes, for what it became.
      let marked = markedRange()
      unmarkTextWithoutUpdate()
      editor.compositionKey = nil
      setSelectedRange(marked)
    } else if replacementRange.location != NSNotFound {
      setSelectedRange(replacementRange)
    }
    let range = selectedRange()
    guard !(text.isEmpty && range.length == 0), mayChangeText(in: range, to: text) else { return }

    if text.isEmpty { editor.dispatchCommand(type: .deleteCharacter, payload: true) } else { dispatchInsertText(text) }
    syncNativeSelectionFromLexical()
    didReplaceText()
  }

  /// UITextView's, for the caret or what is selected.
  override public func insertText(_ insertString: Any) {
    insertText(insertString, replacementRange: NSRange(location: NSNotFound, length: 0))
  }

  private func dispatchInsertText(_ text: String) {
    guard let textStorage = textStorage as? TextStorage else { return }
    textStorage.mode = .controllerMode
    editor.dispatchCommand(type: .insertText, payload: text)
    textStorage.mode = .none
  }

  private func mayChangeText(in range: NSRange, to text: String) -> Bool {
    hidePlaceholderLabel()
    if lexicalDelegate?.textViewShouldChangeText(self, range: range, replacementText: text) ?? true { return true }
    showPlaceholderText()
    return false
  }

  /// For spelling, accessibility and the scroll view, which AppKit sees to after changes of its own.
  internal func didReplaceText() {
    showPlaceholderText()
    didChangeText()
    scrollRangeToVisible(selectedRange())
  }

  // MARK: - Keys

  override public func insertNewline(_ sender: Any?) {
    insertText("\n")
  }

  override public func insertNewlineIgnoringFieldEditor(_ sender: Any?) {
    insertText("\n")
  }

  override public func insertParagraphSeparator(_ sender: Any?) {
    insertText("\n")
  }

  override public func insertLineBreak(_ sender: Any?) {
    guard mayChangeText(in: selectedRange(), to: "\u{2028}") else { return }
    editor.dispatchCommand(type: .insertLineBreak)
    syncNativeSelectionFromLexical()
    didReplaceText()
  }

  override public func deleteBackward(_ sender: Any?) {
    let range = selectedRange()
    guard mayChangeText(in: range, to: "") else { return }
    if range.length > 0 { syncLexicalSelectionFromNativeRange(range) }
    editor.dispatchCommand(type: .deleteCharacter, payload: true)
    syncNativeSelectionFromLexical()
    didReplaceText()
  }

  /// UITextView's.
  public func deleteBackward() {
    deleteBackward(nil)
  }

  override public func deleteBackwardByDecomposingPreviousCharacter(_ sender: Any?) {
    deleteBackward(sender)
  }

  // At the start of a line these go back over it as one Backspace does, which may be what makes it a list item no more. The
  // others find out what goes, and ask with `shouldChangeText`.

  override public func deleteWordBackward(_ sender: Any?) {
    if isAtLineStart { deleteBackward(sender) } else { super.deleteWordBackward(sender) }
  }

  override public func deleteToBeginningOfLine(_ sender: Any?) {
    if isAtLineStart { deleteBackward(sender) } else { super.deleteToBeginningOfLine(sender) }
  }

  override public func deleteToBeginningOfParagraph(_ sender: Any?) {
    if isAtLineStart { deleteBackward(sender) } else { super.deleteToBeginningOfParagraph(sender) }
  }

  private var isAtLineStart: Bool {
    guard selectedRange().length == 0, let text = textStorage?.string as NSString? else { return false }
    var location = selectedRange().location
    // An empty line holds an invisible character for the caret.
    while location > 0, emptyTextInvisibleScalarValues.contains(UInt32(text.character(at: location - 1))) { location -= 1 }
    return location == 0 || Self.isLineBoundary(text.character(at: location - 1))
  }

  // MARK: - Marked text

  override public func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
    if isMarkingText { return super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange) }
    let text = (string as? NSAttributedString)?.string ?? string as? String ?? ""
    if text.isEmpty {
      guard hasMarkedText() else { return }
      return insertText("")
    }
    if !hasMarkedText() {
      if replacementRange.location != NSNotFound { setSelectedRange(replacementRange) }
      guard mayChangeText(in: self.selectedRange(), to: text) else { return }
    }
    setMarkedTextInternal(text, selectedRange: selectedRange)
    didReplaceText()
  }

  /// UITextView's, for the caret, what is selected or what is marked.
  @nonobjc public func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
    setMarkedText(markedText ?? "" as Any, selectedRange: selectedRange, replacementRange: NSRange(location: NSNotFound, length: 0))
  }

  internal func setMarkedTextFromReconciler(_ markedText: NSAttributedString, selectedRange: NSRange) {
    let place = self.selectedRange()
    marking {
      super.unmarkText()
      super.setSelectedRange(place)
      super.setMarkedText(markedText, selectedRange: selectedRange, replacementRange: NSRange(location: NSNotFound, length: 0))
      onSelectionChange(editor: editor)
    }
    editor.compositionKey = nil
    showPlaceholderText()
  }

  override public func unmarkText() {
    let marked = markedTextRange
    unmarkTextWithoutUpdate()
    finishComposition(in: marked)
  }

  internal func unmarkTextWithoutUpdate() {
    marking { super.unmarkText() }
  }

  /// What AppKit does to the text in here is known to Lexical already.
  private func marking(_ change: () -> Void) {
    let wasMarking = isMarkingText, wasUpdating = isUpdatingNativeSelection, mode = ownedTextStorage.mode
    isMarkingText = true
    isUpdatingNativeSelection = true
    ownedTextStorage.mode = .controllerMode
    change()
    ownedTextStorage.mode = mode
    isMarkingText = wasMarking
    isUpdatingNativeSelection = wasUpdating
  }

  // MARK: - Pasteboard

  override public func copy(_ sender: Any?) {
    editor.dispatchCommand(type: .copy, payload: pasteboard)
  }

  override public func cut(_ sender: Any?) {
    guard mayChangeText(in: selectedRange(), to: "") else { return }
    editor.dispatchCommand(type: .cut, payload: pasteboard)
    syncNativeSelectionFromLexical()
    didReplaceText()
  }

  override public func paste(_ sender: Any?) {
    paste(from: pasteboard)
  }

  override public func pasteAsPlainText(_ sender: Any?) {
    guard let text = pasteboard.string(forType: .string) else { return }
    let plain = NSPasteboard.withUniqueName()
    defer { plain.releaseGlobally() }
    plain.clearContents()
    plain.setString(text, forType: .string)
    paste(from: plain)
  }

  private func paste(from pasteboard: NSPasteboard) {
    guard mayChangeText(in: selectedRange(), to: pasteboard.string(forType: .string) ?? "") else { return }
    editor.dispatchCommand(type: .paste, payload: pasteboard)
    syncNativeSelectionFromLexical()
    didReplaceText()
  }

  // Dragged text and services.

  override public var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
  override public var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.lexicalNodes, .string] }

  override public func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
    guard selectedRange().length > 0 else { return false }
    return editor.dispatchCommand(type: .copy, payload: pasteboard)
  }

  override public func readSelection(from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
    paste(from: pasteboard)
    return true
  }

  // MARK: - Menus

  @objc public func undo(_ sender: Any?) {
    undoManager?.undo()
    didReplaceText()
  }

  @objc public func redo(_ sender: Any?) {
    undoManager?.redo()
    didReplaceText()
  }

  override public func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
    switch item.action {
    case #selector(undo): isEditable && undoManager?.canUndo ?? false
    case #selector(redo): isEditable && undoManager?.canRedo ?? false
    case #selector(paste(_:)), #selector(pasteAsPlainText): isEditable && pasteboard.availableType(from: readablePasteboardTypes) != nil
    default: super.validateUserInterfaceItem(item)
    }
  }

  override public func menu(for event: NSEvent) -> NSMenu? {
    guard let menu = super.menu(for: event) else { return nil }
    return editMenu(suggesting: menu)
  }

  /// The delegate's menu with what the system suggests in it, or else the system's.
  internal func editMenu(suggesting menu: NSMenu) -> NSMenu {
    // An item is in one menu at a time.
    let items = menu.items
    menu.removeAllItems()
    if let custom = lexicalDelegate?.textView(self, editMenuForTextIn: selectedRange(), suggestedActions: items) { return custom }
    for item in items {
      item.menu?.removeItem(item)
      menu.addItem(item)
    }
    return menu
  }

  override public func clicked(onLink link: Any, at charIndex: Int) {
    guard let url = link as? URL ?? (link as? String).flatMap(URL.init(string:)), let textStorage else { return }
    var range = NSRange()
    _ = textStorage.attribute(.link, at: charIndex, longestEffectiveRange: &range, in: NSRange(location: 0, length: textStorage.length))
    syncLexicalSelectionFromNativeRange(range)
    if editor.dispatchCommand(type: .linkTapped, payload: url) { return }
    if !isEditable || lexicalDelegate?.textView(self, shouldInteractWith: url, in: range) ?? false { super.clicked(onLink: link, at: charIndex) }
  }

  // MARK: - Accessibility

  /// A text view is one element to VoiceOver, so the views in the spaces, which may be buttons, are in it.
  override public func accessibilityChildren() -> [Any]? {
    let views = spaceViews
    return views.isEmpty ? super.accessibilityChildren() : (super.accessibilityChildren() ?? []) + NSAccessibility.unignoredChildren(from: views)
  }

  // MARK: - Lexical internal

  internal func presentDeveloperFacingError(message: String) {
    let alert = NSAlert()
    alert.messageText = "Lexical Error"
    alert.informativeText = message
    if let window { alert.beginSheetModal(for: window) }
  }

  internal func hidePlaceholderLabel() {
    placeholderLabel.isHidden = true
  }
}

/// Says what goes in an empty text view, and leaves the clicks to it.
internal final class PlaceholderLabel: NSTextField {
  var text: String? {
    get { stringValue }
    set { stringValue = newValue ?? "" }
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
#endif
