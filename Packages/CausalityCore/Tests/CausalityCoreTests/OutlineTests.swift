import Foundation
import Testing
@testable import CausalityCore

@Suite("大纲推导")
struct OutlineTests {
    @Test("线性剧情保持同级缩进")
    func linearChainKeepsSameLevel() {
        var builder = ProjectBuilder(seed: 7, title: "线性")
        let chapter = builder.project.chapters[0].id
        let first = builder.addNode(title: "一", chapterID: chapter, isEntry: true)
        let second = builder.addNode(title: "二", chapterID: chapter)
        let third = builder.addNode(title: "三", chapterID: chapter)
        builder.connect(first, to: second, kind: .plain, label: "接下来")
        builder.connect(second, to: third, kind: .plain, label: "接下来")

        let outline = OutlineBuilder.build(project: builder.finalized())[0]
        #expect(outline.rows.map(\.indent) == [0, 0, 0])
        #expect(outline.rows.allSatisfy { $0.role == .scene })
        #expect(outline.rows.first?.incoming == nil)
        #expect(outline.rows.compactMap(\.incoming?.label) == ["接下来", "接下来"])
    }

    @Test("分支才增加缩进，汇合点第二次到达变成跳转")
    func branchIndentAndMerge() {
        var builder = ProjectBuilder(seed: 11, title: "分支")
        let chapter = builder.project.chapters[0].id
        let start = builder.addNode(title: "起点", chapterID: chapter, isEntry: true)
        let left = builder.addNode(title: "左路", chapterID: chapter)
        let right = builder.addNode(title: "右路", chapterID: chapter)
        let merge = builder.addNode(title: "汇合", chapterID: chapter)
        builder.connect(start, to: left, kind: .choice, label: "选左")
        builder.connect(start, to: right, kind: .choice, label: "选右")
        builder.connect(left, to: merge, kind: .plain, label: "左路抵达")
        builder.connect(right, to: merge, kind: .plain, label: "右路抵达")

        let outline = OutlineBuilder.build(project: builder.finalized())[0]
        #expect(outline.rows.map(\.role) == [.scene, .scene, .scene, .scene, .revisit])
        #expect(outline.rows.map(\.indent) == [0, 1, 1, 1, 1])
        #expect(outline.rows.map(\.nodeTitle) == ["起点", "左路", "汇合", "右路", "汇合"])
        #expect(outline.sceneCount == 4)
        #expect(outline.revisitCount == 1)
        #expect(outline.rows.first { $0.nodeID == merge && $0.role == .scene }?.incoming?.label == "左路抵达")
        #expect(outline.rows.last?.incoming?.label == "右路抵达")
    }

    @Test("回环被截断成跳转，不会无限展开")
    func cycleBecomesRevisit() {
        var builder = ProjectBuilder(seed: 13, title: "回环")
        let chapter = builder.project.chapters[0].id
        let first = builder.addNode(title: "一", chapterID: chapter, isEntry: true)
        let second = builder.addNode(title: "二", chapterID: chapter)
        builder.connect(first, to: second, kind: .plain, label: "往下")
        builder.connect(second, to: first, kind: .condition, label: "回到起点")

        let outline = OutlineBuilder.build(project: builder.finalized())[0]
        #expect(outline.rows.count == 3)
        #expect(outline.rows.map(\.role) == [.scene, .scene, .revisit])
        #expect(outline.rows.last?.nodeTitle == "一")
    }

    @Test("跨章连线在本章是跳转，在目标章还原文")
    func crossChapterJump() {
        var builder = ProjectBuilder(seed: 17, title: "跨章")
        let firstChapter = builder.project.chapters[0].id
        let secondChapter = builder.addChapter(title: "第二章")
        let entry = builder.addNode(title: "开场", chapterID: firstChapter, isEntry: true)
        let next = builder.addNode(title: "第二章的场景", chapterID: secondChapter, isEntry: true)
        builder.connect(entry, to: next, kind: .cause, label: "转到下一章")

        let outlines = OutlineBuilder.build(project: builder.finalized())
        #expect(outlines.count == 2)
        #expect(outlines[0].rows.map(\.role) == [.scene, .crossChapter])
        #expect(outlines[0].rows[1].targetChapterID == secondChapter)
        #expect(outlines[1].rows.map(\.role) == [.scene])
        #expect(outlines[1].rows[0].nodeTitle == "第二章的场景")
    }

    @Test("遍历完入口后补上未接线的节点")
    func detachedNodesAppearLast() {
        var builder = ProjectBuilder(seed: 19, title: "未接线")
        let chapter = builder.project.chapters[0].id
        let entry = builder.addNode(title: "入口", chapterID: chapter, isEntry: true)
        _ = builder.addNode(title: "孤岛", chapterID: chapter)
        let followUp = builder.addNode(title: "孤岛的后续", chapterID: chapter)
        let orphan = builder.project.nodes.first { $0.title == "孤岛" }?.id
        if let orphan {
            builder.connect(orphan, to: followUp, kind: .plain, label: "自己往下")
        }

        let outline = OutlineBuilder.build(project: builder.finalized())[0]
        #expect(outline.rows.map(\.nodeTitle) == ["入口", "孤岛", "孤岛的后续"])
        #expect(outline.rows.map(\.origin) == [.entry, .detached, .edge])
        #expect(outline.detachedCount == 1)
        #expect(entry != followUp)
    }

    @Test("同级顺序表决定并列分支的先后")
    func chapterOrderBreaksTies() {
        var builder = ProjectBuilder(seed: 23, title: "顺序")
        let chapter = builder.project.chapters[0].id
        let start = builder.addNode(title: "起点", chapterID: chapter, isEntry: true)
        let alpha = builder.addNode(title: "甲", chapterID: chapter)
        let beta = builder.addNode(title: "乙", chapterID: chapter)
        builder.connect(start, to: beta, kind: .choice, label: "先写乙")
        builder.connect(start, to: alpha, kind: .choice, label: "再写甲")

        // 顺序表按 甲、乙 排，乙虽先连线仍排在甲之后。
        let outline = OutlineBuilder.build(project: builder.finalized())[0]
        let branchTitles = outline.rows.filter { $0.indent == 1 }.map(\.nodeTitle)
        #expect(branchTitles == ["甲", "乙"])
    }

    @Test("灵感卡不进大纲")
    func ideaCardsStayOutOfOutline() {
        var builder = ProjectBuilder(seed: 29, title: "灵感")
        let chapter = builder.project.chapters[0].id
        _ = builder.addNode(title: "正式场景", chapterID: chapter, isEntry: true)
        _ = builder.addNode(title: "一个想法", status: .idea)

        let outline = OutlineBuilder.build(project: builder.finalized())[0]
        #expect(outline.rows.map(\.nodeTitle) == ["正式场景"])
    }

    @Test("念头与场景设定留在大纲，垫在正文之后")
    func referencesStayInOutline() {
        var builder = ProjectBuilder(seed: 23, title: "设定")
        let chapter = builder.project.chapters[0].id
        let draft = builder.addNode(title: "正文", chapterID: chapter, isEntry: true)
        let idea = builder.addNode(title: "念头", chapterID: chapter, status: .idea)
        let setting = builder.addNode(title: "场景设定", chapterID: chapter, status: .setting)

        let outline = OutlineBuilder.build(project: builder.finalized())[0]
        #expect(outline.rows.map(\.role) == [.scene, .reference, .reference])
        #expect(outline.rows.map(\.nodeStatus) == [.draft, .idea, .setting])
        #expect(outline.rows.map(\.nodeID) == [draft, idea, setting])
        #expect(outline.sceneCount == 1)
        #expect(outline.referenceCount == 2)

        let project = builder.finalized()
        let filtered = OutlineBuilder.build(
            project: project,
            index: project.makeIndex(),
            nodes: [draft]
        )[0]
        #expect(filtered.rows.map(\.role) == [.scene])
        #expect(filtered.referenceCount == 0)
    }

    @Test("章节可以前后移动，撤销复原")
    func reorderChapters() throws {
        var builder = ProjectBuilder(seed: 29, title: "章节顺序")
        let first = builder.project.chapters[0].id
        let second = builder.addChapter(title: "第二")
        let third = builder.addChapter(title: "第三")
        _ = builder.addNode(title: "A", chapterID: first, isEntry: true)
        _ = builder.addNode(title: "B", chapterID: second, isEntry: true)
        _ = builder.addNode(title: "C", chapterID: third, isEntry: true)

        var project = builder.finalized()
        let operations = ProjectMutations.moveChapter(second, to: 2, in: project)
        try ProjectEditing.apply(operations, to: &project)
        #expect(project.chapters.map(\.id) == [first, third, second])
        #expect(OutlineBuilder.build(project: project).map(\.chapterTitle) == ["第一章", "第三", "第二"])

        try ProjectEditing.revert(operations, in: &project)
        #expect(project.chapters.map(\.id) == [first, second, third])

        let toFront = ProjectMutations.moveChapter(third, to: 0, in: project)
        try ProjectEditing.apply(toFront, to: &project)
        #expect(project.chapters.map(\.id) == [third, first, second])
    }

    @Test("章节改名走同一条编辑路径")
    func renameChapter() throws {
        var project = ProjectBuilder(seed: 31, title: "改名").finalized()
        let id = try #require(project.chapters.first?.id)
        try ProjectEditing.apply(
            ProjectMutations.updateChapter(id, in: project) { $0.title = "楔子" },
            to: &project
        )
        #expect(project.chapter(id)?.title == "楔子")
        #expect(OutlineBuilder.build(project: project).first?.chapterTitle == "楔子")
    }

    @Test("Markdown 把设定排进章内，灵感卡附录只留章外")
    func markdownReferences() {
        var builder = ProjectBuilder(seed: 37, title: "设定导出")
        let chapter = builder.project.chapters[0].id
        _ = builder.addNode(title: "正文", chapterID: chapter, isEntry: true)
        _ = builder.addNode(title: "布景", chapterID: chapter, status: .setting)
        _ = builder.addNode(title: "章内念头", chapterID: chapter, status: .idea)
        _ = builder.addNode(title: "全局灵感", status: .idea)

        let markdown = OutlineMarkdown.document(project: builder.finalized()).markdown
        #expect(markdown.contains("#### 场景设定 · 布景"))
        #expect(markdown.contains("#### 灵感卡 · 章内念头"))
        #expect(markdown.contains("- 全局灵感"))
        // 章内念头只在章节里出现一次，不再进末尾附录。
        #expect(markdown.components(separatedBy: "章内念头").count == 2)
    }

    @Test("念头与设定跟着前面那张正文走")
    func referencesFollowPrecedingScene() {
        var builder = ProjectBuilder(seed: 41, title: "设定位置")
        let chapter = builder.project.chapters[0].id
        let leading = builder.addNode(title: "章首念头", chapterID: chapter, status: .idea)
        let first = builder.addNode(title: "第一场", chapterID: chapter, isEntry: true)
        let afterFirst = builder.addNode(title: "第一场设定", chapterID: chapter, status: .setting)
        let second = builder.addNode(title: "第二场", chapterID: chapter)
        let afterSecond = builder.addNode(title: "第二场念头", chapterID: chapter, status: .idea)
        builder.connect(first, to: second, kind: .plain, label: "接下来")

        let outline = OutlineBuilder.build(project: builder.finalized())[0]
        #expect(outline.rows.map(\.nodeID) == [leading, first, afterFirst, second, afterSecond])
        #expect(outline.rows.map(\.role) == [.reference, .scene, .reference, .scene, .reference])
    }
}
