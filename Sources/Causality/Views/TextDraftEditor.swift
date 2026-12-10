import AppKit
import CausalityCore
import SwiftUI

/// 长文本编辑器。
///
/// 文本先写进会话草稿，停输 400 ms、失焦、切换场景或人物时各提交一次。
///
/// 底层用自己搭的 `NSTextView`，不用 SwiftUI 的 `TextEditor`：后者在拼音组字期间
/// 只要外层重绘（提交草稿、自动保存、字数刷新）就把绑定值写回编辑区，候选词被清掉，
/// 光标跟着跳到段尾。这里守住两条：
///
/// - 组字期间（`hasMarkedText()`）既不往上层推送，也不接外部写回；
/// - 只有上层给的文本确实不是上一次对齐的值（切卡、撤销、AI 改写）才动编辑区，并夹住光标。
struct TextDraftEditor: View {
    @Bindable var session: ProjectSession
    let field: TextDraftField
    var autoFocus = false
    var fontSize: CGFloat = Theme.bodySize
    var lineSpacing: CGFloat = 0

    var body: some View {
        DraftTextView(
            text: session.textDraftBinding(field),
            fontSize: fontSize,
            lineSpacing: lineSpacing,
            autoFocus: autoFocus,
            onCommit: { session.commitTextDraft(field) }
        )
        .id(field)
        .onChange(of: field) { oldField, _ in
            session.commitTextDraft(oldField)
        }
        .onDisappear {
            session.commitTextDraft(field)
        }
    }
}



/// 外部文本要不要写回编辑区。组字中一律不写，值没变也不写。
enum DraftWriteBack {
    static func shouldApply(incoming: String, lastSynced: String?, isMarked: Bool) -> Bool {
        guard !isMarked else { return false }
        return incoming != lastSynced
    }
}

struct DraftTextView: NSViewRepresentable {
    var text: Binding<String>
    var fontSize: CGFloat
    var lineSpacing: CGFloat
    var autoFocus: Bool
    var onCommit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        let textView = DraftEditorTextView(frame: .zero)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        // 写正文的工具：直引号、破折号、自动替换、联想补全一律关掉，敲什么进什么。
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        // 行内预测会在光标后塞半截建议文字，输入法组字时尤其容易把插入点带走。
        textView.inlinePredictionType = .no
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.textContainerInset = NSSize(width: 0, height: 2)
        textView.textContainer?.lineFragmentPadding = 2
        textView.textContainer?.containerSize = NSSize(
            width: 0,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.widthTracksTextView = true
        textView.wantsFocusOnAppear = autoFocus
        textView.onEndEditing = { [weak coordinator = context.coordinator] view in
            coordinator?.endEditing(view)
        }

        scrollView.documentView = textView
        context.coordinator.attach(textView)
        return scrollView
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        // 视图被移除时把还没推给上层的那一笔交出去；onDisappear 再提交草稿。
        coordinator.flush()
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        // 每次重绘都换一份绑定：切卡后写入必须落在新的落点上。
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        context.coordinator.observe(textView)
        context.coordinator.update(textView)
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency NSTextStorageDelegate {
        var parent: DraftTextView
        /// 上一次与上层对齐的文本。值没变就不碰编辑区，光标与组字都留在原处。
        private var lastSynced: String?
        private var isApplyingExternal = false
        /// 编辑区已经变了、上层还没接住的那一笔。放到下一个 runloop 再推，
        /// 避免在 NSTextStorage 编辑回调里同步重绘 SwiftUI，把输入法的插入点带跑。
        private var pendingSync: String?
        private var syncScheduled = false
        private var styledKey: String?
        private weak var textView: NSTextView?

        init(_ parent: DraftTextView) {
            self.parent = parent
        }

        func attach(_ textView: NSTextView) {
            observe(textView)
            let value = parent.text.wrappedValue
            isApplyingExternal = true
            textView.string = value
            isApplyingExternal = false
            lastSynced = value
            style(textView)
        }

        /// 编辑区的文本改动统一从 `NSTextStorage` 收：`NSTextViewDelegate` 与
        /// `NSText.didChangeNotification` 在组字会话里会攒到会话结束才发，草稿就晚了。
        func observe(_ textView: NSTextView) {
            self.textView = textView
            if textView.textStorage?.delegate !== self {
                textView.textStorage?.delegate = self
            }
        }

        func update(_ textView: NSTextView) {
            guard let storage = textView.textStorage else { return }
            let incoming = parent.text.wrappedValue
            // 还有一笔没推给上层时，编辑区领先于绑定值；这时回写只会把刚敲的字和光标一起冲掉。
            let hasPending = syncScheduled || pendingSync != nil
            let shouldApply = !hasPending && DraftWriteBack.shouldApply(
                incoming: incoming,
                lastSynced: lastSynced ?? textView.string,
                isMarked: textView.hasMarkedText()
            )
            guard shouldApply else {
                style(textView)
                return
            }

            let selection = textView.selectedRange()
            isApplyingExternal = true
            textView.string = incoming
            isApplyingExternal = false
            lastSynced = incoming

            // 换文本（切卡、撤销、AI 改写）后把光标夹回有效位置，别丢在文末。
            let length = storage.length
            let location = min(selection.location, length)
            let clamped = NSRange(location: location, length: min(selection.length, length - location))
            textView.setSelectedRange(clamped)
            style(textView)
        }

        func textStorage(
            _ textStorage: NSTextStorage,
            didProcessEditing editedMask: NSTextStorageEditActions,
            range editedRange: NSRange,
            changeInLength delta: Int
        ) {
            guard editedMask.contains(.editedCharacters) else { return }
            sync(textStorage.string, isMarked: textView?.hasMarkedText() ?? false)
        }

        /// 视图拆除、切卡前把编辑区和等待中的一笔对齐到上层。
        func flush() {
            guard let textView else { return }
            sync(textView.string, isMarked: false)
            flushPendingSync()
        }

        /// 失焦：把最后一笔落进草稿并提交。
        func endEditing(_ textView: NSTextView) {
            sync(textView.string, isMarked: false)
            flushPendingSync()
            parent.onCommit()
        }

        private func sync(_ value: String, isMarked: Bool) {
            guard !isApplyingExternal, !isMarked else { return }
            // 先记住编辑区对齐到的值，真正推给上层放到下一个 runloop。
            lastSynced = value
            guard parent.text.wrappedValue != value else {
                pendingSync = nil
                return
            }
            pendingSync = value
            guard !syncScheduled else { return }
            syncScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.syncScheduled = false
                // 组字中先不推；编辑区会继续领先，等这一轮组字结束后再走。
                if self.textView?.hasMarkedText() == true { return }
                self.flushPendingSync()
            }
        }

        /// 把等待中的那一笔立刻交给上层。失焦、切卡、提交前用。
        private func flushPendingSync() {
            guard let value = pendingSync else { return }
            pendingSync = nil
            guard parent.text.wrappedValue != value else { return }
            parent.text.wrappedValue = value
        }

        /// 字号与行距跟着上层参数走；编辑期间不动属性，等下一次重绘再补。
        private func style(_ textView: NSTextView) {
            let key = "\(parent.fontSize)|\(parent.lineSpacing)"
            guard key != styledKey, !textView.hasMarkedText() else { return }
            styledKey = key

            let font = NSFont.systemFont(ofSize: parent.fontSize)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = parent.lineSpacing
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .paragraphStyle: paragraph,
                .foregroundColor: NSColor.labelColor,
            ]
            textView.font = font
            textView.textColor = .labelColor
            textView.defaultParagraphStyle = paragraph
            textView.typingAttributes = attributes
            // 不再整段 setAttributes：整段重设属性会让某些输入法把插入点移到段尾。
        }
    }
}

/// 写正文用的 `NSTextView`：`autoFocus` 时抢焦点，失焦时回调。
final class DraftEditorTextView: NSTextView {
    var wantsFocusOnAppear = false
    var onEndEditing: ((NSTextView) -> Void)?

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            onEndEditing?(self)
        }
        return resigned
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard wantsFocusOnAppear, let window else { return }
        wantsFocusOnAppear = false
        Task { @MainActor in
            window.makeFirstResponder(self)
        }
    }
}
