import Foundation
import CausalityCore
@testable import Causality
import Testing

/// 详情页正文的光标跳段：外层重绘时把绑定值写回编辑区，会清掉输入法组字并把光标送到段尾。
/// 这里锁住写回策略——组字中不写、值没变不写、真换了才写。
@Suite("Draft text write-back")
struct DraftWriteBackTests {
    @Test func markedTextBlocksWriteBack() {
        #expect(DraftWriteBack.shouldApply(incoming: "你好", lastSynced: "你好", isMarked: true) == false)
        #expect(DraftWriteBack.shouldApply(incoming: "别的正文", lastSynced: "你好", isMarked: true) == false)
    }

    @Test func sameValueIsNoOp() {
        #expect(DraftWriteBack.shouldApply(incoming: "你好", lastSynced: "你好", isMarked: false) == false)
        #expect(DraftWriteBack.shouldApply(incoming: "", lastSynced: "", isMarked: false) == false)
    }

    @Test func changedValueApplies() {
        // 切卡、撤销、AI 改写：上层给了新文本，编辑区要跟上。
        #expect(DraftWriteBack.shouldApply(incoming: "改过的正文", lastSynced: "原来的正文", isMarked: false))
        #expect(DraftWriteBack.shouldApply(incoming: "第一行", lastSynced: nil, isMarked: false))
    }

    @Test("提交单卡正文会同步故事板、写作顺序与字数")
    @MainActor
    func bodyEditUpdatesDerivedContent() throws {
        let project = ConvergenceDemo.make().project
        let node = try #require(project.nodes.first { $0.chapterID != nil && $0.status == .draft })
        let chapterID = try #require(node.chapterID)
        let session = ProjectSession()
        session.open(project: project, at: nil)
        let outlines = session.outlines
        let groups = session.alternateGroups(in: try #require(project.chapter(chapterID)))
        let field = TextDraftField.nodeBody(node.id)
        let body = "作者继续写正文，河灯亮了。"
        session.stageTextDraft(body, for: field)
        session.commitTextDraft(field)

        #expect(session.cards(in: chapterID).first { $0.id == node.id }?.body == body)
        #expect(session.writingScenes.first { $0.id == node.id }?.node.body == body)
        #expect(session.wordCounts == WordCount.Book(project: try #require(session.project)))
        #expect(session.outlines == outlines)
        #expect(session.alternateGroups(in: try #require(project.chapter(chapterID))) == groups)
        session.undo()
        #expect(session.cards(in: chapterID).first { $0.id == node.id }?.body == node.body)
        #expect(session.wordCounts == WordCount.Book(project: project))
    }
}
