/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

#if !canImport(UIKit)
import AppKit

extension LexicalView {
  internal func setUpScrollView() {
    scrollView.drawsBackground = false
    scrollView.borderType = .noBorder
    scrollView.hasVerticalScroller = true
    scrollView.autohidesScrollers = true
    scrollView.automaticallyAdjustsContentInsets = false
    scrollView.documentView = textView
    addSubview(scrollView)
  }

  override public var isFlipped: Bool { true }

  /// Whether the text scrolls in this view. Off, the text view is as high as this view, which is for the host to make high enough.
  public var isScrollEnabled: Bool {
    get { scrollView.superview === self }
    set {
      guard newValue != isScrollEnabled else { return }
      let isFirstResponder = textViewIsFirstResponder
      if newValue {
        textView.removeFromSuperview()
        textView.isVerticallyResizable = true
        scrollView.documentView = textView
        addSubview(scrollView)
      } else {
        scrollView.removeFromSuperview()
        scrollView.documentView = nil
        textView.isVerticallyResizable = false
        addSubview(textView)
      }
      needsLayout = true
      if isFirstResponder { textViewBecomeFirstResponder() }
    }
  }

  override public func layout() {
    super.layout()
    guard isScrollEnabled else {
      textView.frame = bounds
      return
    }
    scrollView.frame = bounds
    fitTextView()
  }

  /// Makes the text view as high as its text, and at least as high as this view, so that a click below the text puts the caret at
  /// its end.
  internal func fitTextView() {
    guard isScrollEnabled else { return }
    let room = scrollView.contentView.bounds.size, insets = scrollView.contentInsets
    let height = max(textView.sizeThatFits(room).height, room.height - insets.top - insets.bottom)
    textView.setFrameSize(CGSize(width: room.width, height: height))
  }

  // MARK: - Frontend

  var isFirstResponder: Bool { textViewIsFirstResponder || responderForNodeSelection.isFirstResponder(in: window) }

  var nativeSelection: NativeSelection {
    if responderForNodeSelection.isFirstResponder(in: window) {
      return NativeSelection(range: nil, affinity: .forward, markedRange: nil, selectionIsNodeOrObject: true)
    }
    return NativeSelection(
      range: textView.selectedRange(), affinity: .forward, markedRange: textView.markedTextRange, selectionIsNodeOrObject: false)
  }

  func moveNativeSelection(type: NativeSelectionModificationType, direction: TextStorageDirection, granularity: TextGranularity) {
    let wasUpdating = textView.isUpdatingNativeSelection
    textView.isUpdatingNativeSelection = true
    defer { textView.isUpdatingNativeSelection = wasUpdating }

    let isForward = direction == .forward
    switch granularity {
    case .character:
      // AppKit goes from one place of the caret to the next, and so past the invisible character of an empty line in the same step.
      let range = textView.selectedRange(), text = textView.text as NSString
      if isForward, range.upperBound < text.length {
        textView.setSelectedRange(NSUnionRange(range, text.rangeOfComposedCharacterSequence(at: range.upperBound)))
      } else if !isForward, range.location > 0 {
        textView.setSelectedRange(NSUnionRange(range, text.rangeOfComposedCharacterSequence(at: range.location - 1)))
      }
    case .word: isForward ? textView.moveWordForwardAndModifySelection(nil) : textView.moveWordBackwardAndModifySelection(nil)
    case .line: isForward ? textView.moveToEndOfLineAndModifySelection(nil) : textView.moveToBeginningOfLineAndModifySelection(nil)
    case .sentence, .paragraph:
      isForward ? textView.moveToEndOfParagraphAndModifySelection(nil) : textView.moveToBeginningOfParagraphAndModifySelection(nil)
    case .document:
      isForward ? textView.moveToEndOfDocumentAndModifySelection(nil) : textView.moveToBeginningOfDocumentAndModifySelection(nil)
    }
    guard type == .move else { return }
    let range = textView.selectedRange()
    textView.setSelectedRange(NSRange(location: isForward ? range.upperBound : range.location, length: 0))
  }

  // MARK: - Text view

  public var textViewIsFirstResponder: Bool { textView.isFirstResponder }

  @discardableResult
  public func textViewBecomeFirstResponder() -> Bool { window?.makeFirstResponder(textView) ?? false }

  @discardableResult
  public func textViewResignFirstResponder() -> Bool {
    guard textViewIsFirstResponder else { return false }
    return window?.makeFirstResponder(nil) ?? false
  }

  public var textViewAccessibilityIdentifier: String? {
    get { textView.accessibilityIdentifier() }
    set { textView.setAccessibilityIdentifier(newValue) }
  }

  public var textViewAccessibilityLabel: String? {
    get { textView.accessibilityLabel() }
    set { textView.setAccessibilityLabel(newValue) }
  }

  /// Nil lets what is behind the text show.
  public var textViewBackgroundColor: NSColor? {
    get { textView.drawsBackground ? textView.backgroundColor : nil }
    set {
      textView.drawsBackground = newValue != nil && newValue != .clear
      if let newValue { textView.backgroundColor = newValue }
    }
  }

  /// Clears the editor and shows the placeholder.
  public func clearLexicalView() throws {
    try textView.defaultClearEditor()
    textView.showPlaceholderText()
  }

  public func showPlaceholderText() {
    textView.showPlaceholderText()
  }

  public func setTextContainerInset(_ margins: NSEdgeInsets) {
    textView.textContainerInsets = margins
  }

  public func clearTextContainerInset() {
    textView.textContainerInsets = defaultViewMargins
  }

  public func scrollSelectionToVisible() {
    textView.scrollRangeToVisible(textView.selectedRange())
  }
}
#endif
