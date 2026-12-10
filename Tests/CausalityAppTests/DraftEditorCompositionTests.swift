import AppKit
@testable import Causality
import SwiftUI
import Testing

/// 「详情页正文敲汉字时光标跳到段尾」的回归测试。
///
/// 根因：组字期间外层重绘（提交草稿、自动保存、字数刷新）把绑定值写回编辑区，
/// 候选词被清掉，光标落到文本末尾。这里锁住新编辑器的行为：
/// 组字中编辑区不被外部写入，组字结束后才把文本交给上层。
@MainActor
@Suite("Draft editor composition")
struct DraftEditorCompositionTests {
    final class State {
        var text: String
        var commits = 0

        init(text: String) {
            self.text = text
        }
    }

    private func editor(_ state: State) -> DraftTextView {
        DraftTextView(
            text: Binding(
                get: { state.text },
                set: { state.text = $0 }
            ),
            fontSize: 16,
            lineSpacing: 0,
            autoFocus: false,
            onCommit: { state.commits += 1 }
        )
    }

    private func textView() -> DraftEditorTextView {
        let view = DraftEditorTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.isRichText = false
        return view
    }

    @Test func markedTextSurvivesExternalWrite() {
        let state = State(text: "原始正文。")
        let representable = editor(state)
        let coordinator = representable.makeCoordinator()
        let view = textView()
        coordinator.attach(view)

        view.setSelectedRange(NSRange(location: 2, length: 0))
        view.setMarkedText(
            "shi",
            selectedRange: NSRange(location: 3, length: 0),
            replacementRange: view.selectedRange()
        )
        #expect(view.hasMarkedText())
        let composing = view.string
        let caret = view.selectedRange()

        // 组字期间外层重绘，模型值也被别处改了（撤销、AI 改写、后台整理都算）。
        state.text = "外部改过的正文"
        coordinator.update(view)

        #expect(view.string == composing)
        #expect(view.hasMarkedText())
        #expect(view.selectedRange() == caret)
        #expect(state.text == "外部改过的正文")
    }

    @Test func compositionEndReachesTheModel() async {
        let state = State(text: "原始正文。")
        let representable = editor(state)
        let coordinator = representable.makeCoordinator()
        let view = textView()
        coordinator.attach(view)

        view.setSelectedRange(NSRange(location: 2, length: 0))
        view.setMarkedText(
            "shi",
            selectedRange: NSRange(location: 3, length: 0),
            replacementRange: view.selectedRange()
        )
        // 组字中的半截拼音不进草稿。
        #expect(state.text == "原始正文。")

        view.insertText("是", replacementRange: view.markedRange())
        #expect(!view.hasMarkedText())
        // 推给上层的那一笔放到下一个 runloop，避开 NSTextStorage 编辑回调里的同步重绘。
        await Task.yield()
        await Task.yield()
        #expect(state.text == "原始是正文。")
    }

    @Test func externalChangeAppliesWhenNotComposing() {
        let state = State(text: "原始正文。")
        let representable = editor(state)
        let coordinator = representable.makeCoordinator()
        let view = textView()
        coordinator.attach(view)

        view.setSelectedRange(NSRange(location: 9, length: 0))
        state.text = "新"
        coordinator.update(view)

        #expect(view.string == "新")
        // 光标夹回有效位置，而不是留在越界的 9。
        #expect(view.selectedRange() == NSRange(location: 1, length: 0))
    }

    @Test func ownEditSyncsWithoutDuplicating() async {
        let state = State(text: "开头。")
        let representable = editor(state)
        let coordinator = representable.makeCoordinator()
        let view = textView()
        coordinator.attach(view)

        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.insertText("后来", replacementRange: view.selectedRange())
        await Task.yield()
        await Task.yield()
        #expect(state.text == "开头。后来")

        // 上层把同一个值再给一遍：编辑区不动，光标也不动。
        let caret = view.selectedRange()
        coordinator.update(view)
        #expect(view.string == "开头。后来")
        #expect(view.selectedRange() == caret)
    }

    @Test func pendingSyncDoesNotGetOverwrittenByStaleBinding() async {
        let state = State(text: "开头。")
        let representable = editor(state)
        let coordinator = representable.makeCoordinator()
        let view = textView()
        coordinator.attach(view)

        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.insertText("后来", replacementRange: view.selectedRange())
        // 上层还没接住这一笔，此时收到一个旧的绑定值：编辑区必须保住刚敲的字。
        state.text = "旧的正文"
        coordinator.update(view)
        #expect(view.string == "开头。后来")

        await Task.yield()
        await Task.yield()
        #expect(state.text == "开头。后来")
    }

    @Test func resignFirstResponderCommits() {
        let state = State(text: "正文。")
        let representable = editor(state)
        let coordinator = representable.makeCoordinator()
        let view = textView()
        view.onEndEditing = { coordinator.endEditing($0) }
        coordinator.attach(view)

        view.insertText("补一句", replacementRange: NSRange(location: 0, length: 0))
        coordinator.endEditing(view)
        #expect(state.commits == 1)
        #expect(state.text == "补一句正文。")
    }
}
