/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#if canImport(UIKit)
import MobileCoreServices
import UIKit
import UniformTypeIdentifiers

protocol LexicalTextViewDelegate: NSObjectProtocol {
  func textViewDidBeginEditing(textView: TextView)
  func textViewDidEndEditing(textView: TextView)
  func textViewShouldChangeText(_ textView: UITextView, range: NSRange, replacementText text: String) -> Bool
  func textView(_ textView: TextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu?
  @available(iOS, deprecated: 17.0, message: "Use textView(_:primaryActionFor:defaultAction:) with UITextItem instead")
  func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool
}

/// Protocol for customizing cursor appearance
@objc public protocol TextViewCursorDelegate: NSObjectProtocol {
  /// Called to determine the cursor height for a given position
  /// - Parameters:
  ///   - textView: The text view requesting cursor customization
  ///   - position: The text position where the cursor will be displayed
  ///   - defaultRect: The default cursor rect calculated by the system
  /// - Returns: The desired cursor rect, or nil to use the default
  @objc optional func textView(_ textView: TextView, cursorRectFor position: UITextPosition, defaultRect: CGRect) -> CGRect
}

private struct LayoutGeometryState: Equatable {
  let boundsSize: CGSize
  let textContainerInset: UIEdgeInsets
  let textContainerSize: CGSize
}

/// Lexical's subclass of UITextView. Note that using this can be dangerous, if you make changes that Lexical does not expect.
@objc public class TextView: UITextView {
  public let editor: Editor

  internal let pasteboard = UIPasteboard.general
  internal let pasteboardIdentifier = "x-lexical-nodes"
  internal var isUpdatingNativeSelection = false
  internal var layoutManagerDelegate: LayoutManagerDelegate

  // This is to work around a UIKit issue where, in situations like autocomplete, UIKit changes our selection via
  // private methods, and the first time we find out is when our delegate method is called. @amyworrall
  internal var interceptNextSelectionChangeAndReplaceWithRange: NSRange?
  internal var nativeSelectionUpdateRecorder: ((NSRange) -> Void)?
  private var pendingNativeSelectionDuringTextStorageEditing: NSRange?
  internal var hasPendingNativeSelectionDuringTextStorageEditing: Bool {
    pendingNativeSelectionDuringTextStorageEditing != nil
  }
  weak var lexicalDelegate: LexicalTextViewDelegate?
  @objc public weak var cursorDelegate: TextViewCursorDelegate?

  /// Undoes for the gestures and keys of the system. Lexical changes the text itself, so UITextView has nothing to undo.
  public var editorUndoManager: UndoManager?
  override public var undoManager: UndoManager? { editorUndoManager ?? super.undoManager }

  internal var placeholderLabel: UILabel

  private let useInputDelegateProxy: Bool
  private let inputDelegateProxy: InputDelegateProxy
  private var previousLayoutGeometryState: LayoutGeometryState?

  fileprivate var textViewDelegate: TextViewDelegate = TextViewDelegate()

  // MARK: - Init

  init(editorConfig: EditorConfig, featureFlags: FeatureFlags) {
    let textStorage = TextStorage()
    let layoutManager = LayoutManager()
    layoutManagerDelegate = LayoutManagerDelegate()
    layoutManager.delegate = layoutManagerDelegate

    let textContainer = TextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    textContainer.widthTracksTextView = true

    layoutManager.addTextContainer(textContainer)
    textStorage.addLayoutManager(layoutManager)

    var reconcilerSanityCheck = featureFlags.reconcilerSanityCheck

    #if targetEnvironment(simulator)
    reconcilerSanityCheck = false
    #endif

    editor = Editor(
      featureFlags: FeatureFlags(reconcilerSanityCheck: reconcilerSanityCheck),
      editorConfig: editorConfig)
    textStorage.editor = editor
    placeholderLabel = UILabel(frame: .zero)

    useInputDelegateProxy = featureFlags.proxyTextViewInputDelegate
    inputDelegateProxy = InputDelegateProxy()

    super.init(frame: .zero, textContainer: textContainer)

    if useInputDelegateProxy {
      inputDelegateProxy.targetInputDelegate = self.inputDelegate
      super.inputDelegate = inputDelegateProxy
    }

    delegate = textViewDelegate
    textContainerInset = UIEdgeInsets(top: 8.0, left: 5.0, bottom: 8.0, right: 5.0)

    setUpPlaceholderLabel()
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

  override public func layoutSubviews() {
    super.layoutSubviews()

    placeholderLabel.frame.origin = CGPoint(x: textContainer.lineFragmentPadding * 1.5 + textContainerInset.left, y: textContainerInset.top)
    placeholderLabel.sizeToFit()
    (layoutManager as? LayoutManager)?.positionSpaces(in: textContainerInset)

    let geometryState = LayoutGeometryState(
      boundsSize: bounds.size,
      textContainerInset: textContainerInset,
      textContainerSize: textContainer.size
    )
    if previousLayoutGeometryState != geometryState {
      previousLayoutGeometryState = geometryState
      (layoutManager as? LayoutManager)?.noteExternalGeometryChange()
    }
  }

  override public var inputDelegate: UITextInputDelegate? {
    get {
      if useInputDelegateProxy {
        return inputDelegateProxy.targetInputDelegate
      } else {
        return super.inputDelegate
      }
    }
    set {
      if useInputDelegateProxy {
        inputDelegateProxy.targetInputDelegate = newValue
      } else {
        super.inputDelegate = newValue
      }
    }
  }

  // MARK: - Incoming events

  override public func deleteBackward() {
    editor.log(.UITextView, .verbose, "deleteBackward()")

    let previousSelectedRange = selectedRange

    inputDelegateProxy.isSuspended = true // do not send selection changes during deleteBackwards, to not confuse third party keyboards
    defer {
      inputDelegateProxy.isSuspended = false
    }

    if previousSelectedRange.length > 0 {
      syncLexicalSelectionFromNativeRange(previousSelectedRange)
    }

    editor.dispatchCommand(type: .deleteCharacter, payload: true)
    syncNativeSelectionFromLexical()
    editor.frontend?.showPlaceholderText()

    if previousSelectedRange.length > 0 {
      // Expect new selection to be on the start of selection
      if selectedRange.location != previousSelectedRange.location || selectedRange.length != 0 {
        inputDelegateProxy.sendSelectionChangedIgnoringSuspended(self)
      }
    } else {
      // Expect new selection to be somewhere before selection -- we could calculate this by considering
      // unicode characters, but it would be complex. Let's do a best effort, since this situation is rare anyway.
      if selectedRange.length != 0 || selectedRange.location >= previousSelectedRange.location {
        inputDelegateProxy.sendSelectionChangedIgnoringSuspended(self)
      }
    }
  }

  override public func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    if action == #selector(paste(_:)) {
      if pasteboard.hasStrings {
        return true
      } else if !(pasteboard.data(forPasteboardType: LexicalConstants.pasteboardIdentifier)?.isEmpty ?? true) {
        return true
      } else if #available(iOS 14.0, *) {
        if !(pasteboard.data(forPasteboardType: (UTType.utf8PlainText.identifier))?.isEmpty ?? true) {
          return true
        }
      } else {
        if !(pasteboard.data(forPasteboardType: (kUTTypeUTF8PlainText as String))?.isEmpty ?? true) {
          return true
        }
      }
      return super.canPerformAction(action, withSender: sender)
    } else {
      return super.canPerformAction(action, withSender: sender)
    }
  }

  @available(iOS 16.0, *)
  override public func editMenu(for textRange: UITextRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
    let range = NSRange(
      location: offset(from: beginningOfDocument, to: textRange.start),
      length: offset(from: textRange.start, to: textRange.end))
    return lexicalDelegate?.textView(self, editMenuForTextIn: range, suggestedActions: suggestedActions)
      ?? super.editMenu(for: textRange, suggestedActions: suggestedActions)
  }

  override public func copy(_ sender: Any?) {
    editor.dispatchCommand(type: .copy, payload: pasteboard)
  }

  override public func cut(_ sender: Any?) {
    editor.dispatchCommand(type: .cut, payload: pasteboard)
  }

  override public func paste(_ sender: Any?) {
    editor.dispatchCommand(type: .paste, payload: pasteboard)
  }

  override public func insertText(_ text: String) {
    editor.log(.UITextView, .verbose, "Text view selected range \(String(describing: self.selectedRange))")

    let expectedSelectionLocation = selectedRange.location + text.lengthAsNSString()

    inputDelegateProxy.isSuspended = true // do not send selection changes during insertText, to not confuse third party keyboards
    defer {
      inputDelegateProxy.isSuspended = false
    }

    guard let textStorage = textStorage as? TextStorage else {
      // This should never happen, we will always have a custom text storage.
      editor.log(.TextView, .error, "Missing custom text storage")
      return
    }

    textStorage.mode = TextStorageEditingMode.controllerMode
    _ = editor.dispatchCommand(type: .insertText, payload: text)
    textStorage.mode = TextStorageEditingMode.none

    // Structural paragraph insertion can legally keep the native range at the
    // same UTF-16 location (for example exiting an empty list item into an empty
    // paragraph with a zero-width text anchor). Treating that as an unexpected
    // UIKit selection change pushes the editor back to an element selection and
    // makes the caret briefly jump to stale/default geometry.
    if text == "\n" || text == "\u{2029}" {
      syncNativeSelectionFromLexical()
      return
    }

    // check if we need to send a selectionChanged (i.e. something unexpected happened)
    if selectedRange.length != 0 || selectedRange.location != expectedSelectionLocation {
      inputDelegateProxy.sendSelectionChangedIgnoringSuspended(self)
    }
  }

  // MARK: Marked text

  override public func setAttributedMarkedText(_ markedText: NSAttributedString?, selectedRange: NSRange) {
    editor.log(.UITextView, .verbose)
    if let markedText {
      setMarkedTextInternal(markedText.string, selectedRange: selectedRange)
    } else {
      unmarkText()
    }
  }

  override public func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
    editor.log(.UITextView, .verbose)
    if let markedText {
      setMarkedTextInternal(markedText, selectedRange: selectedRange)
    } else {
      unmarkText()
    }
  }

  internal func setMarkedTextFromReconciler(_ markedText: NSAttributedString, selectedRange: NSRange) {
    editor.log(.TextView, .verbose)
    isUpdatingNativeSelection = true
    super.setAttributedMarkedText(markedText, selectedRange: selectedRange)
    interceptNextSelectionChangeAndReplaceWithRange = nil
    onSelectionChange(editor: editor)
    isUpdatingNativeSelection = false
    editor.compositionKey = nil
    showPlaceholderText()
  }

  override public func unmarkText() {
    editor.log(.UITextView, .verbose)
    let previousMarkedRange = editor.getNativeSelection().markedRange
    let oldIsUpdatingNative = isUpdatingNativeSelection
    isUpdatingNativeSelection = true
    super.unmarkText()
    isUpdatingNativeSelection = oldIsUpdatingNative
    finishComposition(in: previousMarkedRange)
  }

  internal func unmarkTextWithoutUpdate() {
    editor.log(.TextView, .verbose)
    super.unmarkText()
  }

  /// UIKit's rects are as high as the lines, with the space below the paragraph at the ends of the selection. These are as high as
  /// the letters, and leave out the space between paragraphs.
  override public func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
    let rects = super.selectionRects(for: range)
    let characters = NSRange(location: offset(from: beginningOfDocument, to: range.start), length: offset(from: range.start, to: range.end))
    let extraLineAttributes = extraLineAttributes, inset = textContainerInset.top

    return rects.flatMap { rect -> [UITextSelectionRect] in
      let lines = layoutManager.selectedLines(
        in: characters, within: rect.rect.offsetBy(dx: 0, dy: -inset), extraLineAttributes: extraLineAttributes)
      guard let first = lines.first, let last = lines.last else { return [rect] }
      // The ends, which the handles are drawn at.
      if rect.rect.width == 0 { return [SelectionRect(rect, (rect.containsEnd ? last : first).letters, inset: inset)] }
      let parts = lines.highlights
      return parts.enumerated().map { index, part in
        SelectionRect(rect, part, inset: inset, isFirst: index == 0, isLast: index == parts.count - 1)
      }
    }
  }

  /// A touch in a space is for the view there: it doesn't move the caret or select. The page can still be scrolled from it.
  override public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    if !(gestureRecognizer is UIPanGestureRecognizer),
      spaceViews.contains(where: {
        gestureRecognizer.view?.isDescendant(of: $0) != true && $0.bounds.contains(gestureRecognizer.location(in: $0))
      })
    {
      return false
    }
    return super.gestureRecognizerShouldBegin(gestureRecognizer)
  }

  // What stands in a space is read in its place with the page. While the text is edited, VoiceOver gets the text as it is, since
  // it counts characters in it.
  override public var accessibilityValue: String? {
    get {
      guard let value = super.accessibilityValue, !isFirstResponder, !spaceViews.isEmpty, let textStorage = textStorage as? TextStorage
      else { return super.accessibilityValue }
      return textStorage.readingSpaces(in: NSAttributedString(string: value)).string
    }
    set { super.accessibilityValue = newValue }
  }

  override public var accessibilityAttributedValue: NSAttributedString? {
    get {
      guard let value = super.accessibilityAttributedValue, !isFirstResponder, !spaceViews.isEmpty,
        let textStorage = textStorage as? TextStorage
      else { return super.accessibilityAttributedValue }
      return textStorage.readingSpaces(in: value)
    }
    set { super.accessibilityAttributedValue = newValue }
  }

  // MARK: - Lexical internal

  internal func presentDeveloperFacingError(message: String) {
    let alert = UIAlertController(title: "Lexical Error", message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "OK", style: UIAlertAction.Style.default, handler: nil))
    if let rootViewController = self.window?.rootViewController {
      rootViewController.present(alert, animated: true, completion: nil)
    }
  }

  internal func resetSelectedRange() {
    selectedRange = NSRange(location: 0, length: 0)
  }

  internal var containerInsets: UIEdgeInsets { textContainerInset }

  internal var caretRange: NSRange {
    get { selectedRange }
    set { selectedRange = newValue }
  }

  // MARK: - Private

  private func setUpPlaceholderLabel() {
    placeholderLabel.backgroundColor = .clear
    placeholderLabel.isHidden = true
    placeholderLabel.isAccessibilityElement = false
    placeholderLabel.numberOfLines = 1
    addSubview(placeholderLabel)
  }

  internal func hidePlaceholderLabel() {
    placeholderLabel.isHidden = true
  }

  override public func becomeFirstResponder() -> Bool {
    let r = super.becomeFirstResponder()
    if r == true {
      onSelectionChange(editor: editor)
    }
    return r
  }
  
  // MARK: - Cursor Geometry

  @objc public func measuredCaretRect(for position: UITextPosition) -> CGRect {
    caretRect(for: position)
  }

  override public func caretRect(for position: UITextPosition) -> CGRect {
    let pendingNativeSelectionRange = pendingNativeSelectionDuringTextStorageEditing
    let nativeSelectionRange = selectedRange
    let currentInsertionPosition = nativeSelectionRange.length == 0
      ? self.position(from: beginningOfDocument, offset: nativeSelectionRange.location)
      : nil
    let measuringPosition = currentInsertionPosition ?? position
    var defaultRect = pendingNativeSelectionRange.map { provisionalCaretRect(for: $0.location) }
      ?? super.caretRect(for: measuringPosition)
    if pendingNativeSelectionRange == nil, let textStorage = textStorage as? TextStorage, textStorage.length == 0 {
      // Without text the caret is as high as the empty line, and a space below that is part of it.
      defaultRect.size.height -= textStorage.spaceHeight(endingAt: 0)
      if let letters = layoutManager.letterHeightInExtraLine(attributes: extraLineAttributes) {
        defaultRect.origin.y = textContainerInset.top + letters.lowerBound
        defaultRect.size.height = letters.upperBound - letters.lowerBound
      }
    }

    // Check if delegate wants to customize the cursor
    if let customRect = cursorDelegate?.textView?(self, cursorRectFor: position, defaultRect: defaultRect) {
      return customRect
    }

    let cursorLocation = pendingNativeSelectionRange?.location
      ?? currentInsertionPosition.map { _ in nativeSelectionRange.location }
      ?? offset(from: beginningOfDocument, to: position)
    return fontMetricsCaretRect(
      atCharacterOffset: cursorLocation,
      defaultRect: defaultRect,
      usesDefaultVerticalMetrics: pendingNativeSelectionRange == nil)
  }

  internal func prepareForNativeSelectionDuringTextStorageEditing(_ nativeSelection: NativeSelection?) {
    pendingNativeSelectionDuringTextStorageEditing = nativeSelection?.range
  }

  private func provisionalCaretRect(for location: Int) -> CGRect {
    let height = font?.lineHeight ?? typingAttributesFontLineHeight() ?? 17
    return CGRect(
      x: textContainerInset.left + textContainer.lineFragmentPadding,
      y: textContainerInset.top,
      width: 2,
      height: height
    )
  }

  private func typingAttributesFontLineHeight() -> CGFloat? {
    (typingAttributes[.font] as? UIFont)?.lineHeight
  }
}

private final class SelectionRect: UITextSelectionRect {
  private let base: UITextSelectionRect
  private let frame: CGRect
  private let isFirst: Bool
  private let isLast: Bool

  init(_ base: UITextSelectionRect, _ height: ClosedRange<CGFloat>, inset: CGFloat, isFirst: Bool = true, isLast: Bool = true) {
    self.base = base
    frame = CGRect(x: base.rect.minX, y: inset + height.lowerBound, width: base.rect.width, height: height.upperBound - height.lowerBound)
    (self.isFirst, self.isLast) = (isFirst, isLast)
  }

  override var rect: CGRect { frame }
  override var writingDirection: NSWritingDirection { base.writingDirection }
  override var containsStart: Bool { base.containsStart && isFirst }
  override var containsEnd: Bool { base.containsEnd && isLast }
  override var isVertical: Bool { base.isVertical }
}

private class TextViewDelegate: NSObject, UITextViewDelegate {
  public func textViewDidChangeSelection(_ textView: UITextView) {
    guard let textView = textView as? TextView else { return }

    if textView.isUpdatingNativeSelection {
      return
    }

    // While the reconciler is applying text storage edits, UIKit adjusts the
    // native selection to ranges that predate the pending editor state. Feeding
    // those back through onSelectionChange rewrites the pending selection via
    // the stale range cache (dead node keys → commit invariant violation). The
    // reconciler establishes the canonical native selection itself at the end.
    // (Marked-text reconciles pass no pending selection and are not gated.)
    if textView.hasPendingNativeSelectionDuringTextStorageEditing {
      return
    }

    if let interception = textView.interceptNextSelectionChangeAndReplaceWithRange {
      textView.interceptNextSelectionChangeAndReplaceWithRange = nil
      textView.selectedRange = interception
      return
    }

    onSelectionChange(editor: textView.editor)
    textView.syncTypingAttributesFromCaret()
  }

  public func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
    guard let textView = textView as? TextView else { return false }

    textView.hidePlaceholderLabel()
    if let lexicalDelegate = textView.lexicalDelegate {
      return lexicalDelegate.textViewShouldChangeText(textView, range: range, replacementText: text)
    }

    return true
  }

  public func textViewDidBeginEditing(_ textView: UITextView) {
    guard let textView = textView as? TextView else { return }
    textView.lexicalDelegate?.textViewDidBeginEditing(textView: textView)
  }

  public func textViewDidEndEditing(_ textView: UITextView) {
    guard let textView = textView as? TextView else { return }
    textView.lexicalDelegate?.textViewDidEndEditing(textView: textView)
  }

  @available(iOS, deprecated: 17.0, message: "Use textView(_:primaryActionFor:defaultAction:) with UITextItem instead")
  public func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool {
    guard let textView = textView as? TextView else { return false }

    let nativeSelection = NativeSelection(range: characterRange, affinity: .backward)
    try? textView.editor.update {
      guard let selection = try getSelection() as? RangeSelection else {
        // TODO: cope with non range selections. Should just make a range selection here
        return
      }
      try selection.applyNativeSelection(nativeSelection)
    }
    let handledByLexical = textView.editor.dispatchCommand(type: .linkTapped, payload: URL)

    if handledByLexical {
      return false
    }

    if !textView.isEditable {
      return true
    }

    return textView.lexicalDelegate?.textView(textView, shouldInteractWith: URL, in: characterRange, interaction: interaction) ?? false
  }
}
#endif
