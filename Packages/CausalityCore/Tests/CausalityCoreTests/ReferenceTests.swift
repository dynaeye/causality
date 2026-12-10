import Foundation
import Testing
@testable import CausalityCore

@Suite("资料库与旁白卡")
struct ReferenceTests {
    private func projectWithReferences() throws -> (project: StoryProject, script: ConvergenceDemo.Script) {
        var script = ConvergenceDemo.make()
        var project = script.project
        let owner = try #require(project.characters.first).id
        let item = LibraryEntry(
            kind: .item,
            name: "铜钥匙",
            summary: "能开钟楼侧门",
            detail: "梁婆婆年轻时配的，齿口磨平了一半。",
            tags: ["钥匙", "钟楼"],
            ownerCharacterIDs: [owner],
            attachedNodeIDs: [script.lantern]
        )
        let skill = LibraryEntry(kind: .skill, name: "引息诀", summary: "听水声辨方位")
        let attribute = LibraryEntry(kind: .attribute, name: "心悸", summary: "夜里容易惊醒")
        let line = AmbientLine(
            nodeID: script.lantern,
            kind: .inner,
            speakerName: "阿禾",
            text: "河水比记忆里凉。",
            conditions: [
                AmbientCondition(dimension: .weather, value: "雨"),
                AmbientCondition(dimension: .emotion, value: "低落"),
            ]
        )
        let unconditional = AmbientLine(
            nodeID: script.lantern,
            kind: .pet,
            speakerName: "旅店的猫",
            text: "猫在石阶上把尾巴收成一条。"
        )
        var operations = ProjectMutations.appendLibraryEntry(item, to: project)
        operations += ProjectMutations.appendLibraryEntry(skill, to: project)
        operations += ProjectMutations.appendLibraryEntry(attribute, to: project)
        operations += ProjectMutations.appendAmbientLine(line, to: project)
        operations += ProjectMutations.appendAmbientLine(unconditional, to: project)
        try ProjectEditing.apply(operations, to: &project)
        script.project = project
        return (project, script)
    }

    @Test("资料与旁白跟着工程包往返")
    func roundTrip() throws {
        let (project, _) = try projectWithReferences()
        let decoded = try ProjectCoding.decode(ProjectCoding.encode(project))
        #expect(decoded.library == project.library)
        #expect(decoded.ambientLines == project.ambientLines)
    }

    @Test("旧包没有资料与旁白字段，补成空数组")
    func legacyDefaults() throws {
        let json = """
        {
          "schemaVersion": 1,
          "id": "11111111-1111-4111-a111-111111111111",
          "title": "旧包",
          "nodes": []
        }
        """
        let project = try ProjectCoding.decode(Data(json.utf8))
        #expect(project.library.isEmpty)
        #expect(project.ambientLines.isEmpty)
    }

    @Test("改资料、挂人与挂场景都能撤销")
    func libraryEditsUndo() throws {
        let (project, script) = try projectWithReferences()
        let entry = try #require(project.library.first { $0.kind == .item })
        let owner = try #require(project.characters.first).id

        var working = project
        var operations: [EditOperation] = []
        let summaryStep = ProjectMutations.updateLibraryEntry(entry.id, in: working) { $0.summary = "改过的说明" }
        try ProjectEditing.apply(summaryStep, to: &working)
        operations += summaryStep
        let detachStep = ProjectMutations.detachLibraryEntry(entry.id, from: script.lantern, in: working)
        try ProjectEditing.apply(detachStep, to: &working)
        operations += detachStep
        let ownerStep = ProjectMutations.removeLibraryOwner(owner, from: entry.id, in: working)
        try ProjectEditing.apply(ownerStep, to: &working)
        operations += ownerStep
        let changed = try #require(working.libraryEntry(entry.id))
        #expect(changed.summary == "改过的说明")
        #expect(changed.attachedNodeIDs.isEmpty)
        #expect(changed.ownerCharacterIDs.isEmpty)
        #expect(changed.revision == entry.revision + 3)

        try ProjectEditing.revert(operations, in: &working)
        #expect(working.libraryEntry(entry.id) == entry)
    }

    @Test("删场景带走旁白、只解除资料挂载；撤销全复原")
    func deleteNodeCleansReferences() throws {
        let (project, script) = try projectWithReferences()
        let operations = ProjectMutations.deleteNode(script.lantern, in: project)

        var working = project
        try ProjectEditing.apply(operations, to: &working)
        #expect(working.ambientLines.isEmpty)
        let item = try #require(working.library.first { $0.name == "铜钥匙" })
        #expect(item.attachedNodeIDs.isEmpty)

        try ProjectEditing.revert(operations, in: &working)
        #expect(working.ambientLines == project.ambientLines)
        #expect(working.libraryEntry(item.id) == project.libraryEntry(item.id))
    }

    @Test("删人物摘掉持有人与旁白署名，撤销能复原")
    func deleteCharacterCleansReferences() throws {
        let (project, _) = try projectWithReferences()
        let owner = try #require(project.characters.first)
        let operations = ProjectMutations.deleteCharacter(owner.id, in: project)

        var working = project
        try ProjectEditing.apply(operations, to: &working)
        for entry in working.library {
            #expect(!entry.ownerCharacterIDs.contains(owner.id))
        }
        for line in working.ambientLines {
            #expect(line.speakerCharacterID != owner.id)
        }

        try ProjectEditing.revert(operations, in: &working)
        #expect(working.library == project.library)
        #expect(working.ambientLines == project.ambientLines)
    }

    @Test("条件按维度匹配：空值放行，多个候选任一即可")
    func conditionMatching() {
        #expect(AmbientCondition(dimension: .weather, value: "").matches("雨"))
        #expect(AmbientCondition(dimension: .weather, value: "雨|雪").matches("雪"))
        #expect(AmbientCondition(dimension: .weather, value: "雨、雪").matches("雨"))
        #expect(!AmbientCondition(dimension: .weather, value: "雨").matches("晴"))
        #expect(!AmbientCondition(dimension: .weather, value: "雨").matches(nil))
        #expect(AmbientCondition(dimension: .emotion, value: "低落").matches("低落"))
    }

    @Test("旁白按权重排序，条件不满足不出现，停用不出现")
    func resolver() throws {
        var project = try projectWithReferences().project
        let nodeID = try #require(project.nodes.first(where: { $0.isEntry })?.id)
        let high = AmbientLine(nodeID: nodeID, text: "最重", weight: 9)
        let low = AmbientLine(nodeID: nodeID, text: "最轻", weight: 0)
        let off = AmbientLine(nodeID: nodeID, text: "停用", weight: 5, isEnabled: false)
        try ProjectEditing.apply(
            ProjectMutations.appendAmbientLine(high, to: project)
                + ProjectMutations.appendAmbientLine(low, to: project)
                + ProjectMutations.appendAmbientLine(off, to: project),
            to: &project
        )

        let context = AmbientContext(weather: "晴", emotion: "平静")
        let matched = AmbientResolver.matchedLines(at: nodeID, context: context, in: project)
        #expect(matched.first?.text == "最重")
        #expect(matched.count == 3)
        #expect(!matched.contains { $0.text == "停用" })

        let rainy = AmbientResolver.matchedLines(
            at: nodeID,
            context: AmbientContext(weather: "雨", emotion: "低落"),
            in: project
        )
        #expect(rainy.contains { $0.text == "河水比记忆里凉。" })
    }

    @Test("结构与引用校验点名不存在的场景与人物")
    func validator() throws {
        var project = try projectWithReferences().project
        project.ambientLines.append(AmbientLine(nodeID: NodeID(), text: "悬空"))
        project.library.append(LibraryEntry(name: "无主之物", ownerCharacterIDs: [CharacterID()]))
        let issues = ProjectValidator.issues(in: project)
        #expect(issues.contains { $0.contains("不存在的场景") })
        #expect(issues.contains { $0.contains("不存在的人物") })
    }

    @Test("大纲 Markdown 在场景后列旁白，末尾按三类分资料库")
    func markdownExport() {
        let project = (try? projectWithReferences().project) ?? ConvergenceDemo.make().project
        let markdown = OutlineMarkdown.render(project: project)
        #expect(markdown.contains("旁白"))
        #expect(markdown.contains("河水比记忆里凉。"))
        #expect(markdown.contains("天气 雨"))
        #expect(markdown.contains("资料库"))
        #expect(markdown.contains("### 物品"))
        #expect(markdown.contains("铜钥匙"))
        #expect(markdown.contains("持有："))
    }

    @Test("出现场景按大纲顺序排，不按挂载先后")
    func digestSceneOrderFollowsOutline() throws {
        var (project, script) = try projectWithReferences()
        // 故意倒着挂：先挂第二场的卡，再挂第一场的卡。
        let second = LibraryEntry(
            kind: .item,
            name: "顺序检查",
            attachedNodeIDs: [script.grandaunt, script.lantern]
        )
        try ProjectEditing.apply(ProjectMutations.appendLibraryEntry(second, to: project), to: &project)

        let groups = ReferenceDigest.libraryGroups(project: project)
        let row = try #require(groups.flatMap(\.rows).first { $0.name == "顺序检查" })
        #expect(row.sceneNames.count == 2)
        #expect(row.sceneNames[0].contains("阿禾捞起河灯"))
        #expect(row.sceneNames[1].contains("梁婆婆认出河灯"))
    }

    @Test("单路线导出只带这条路上用得到的资料")
    func digestRouteFiltering() throws {
        var (project, script) = try projectWithReferences()
        let stray = StoryNode(title: "路外的卡", chapterID: script.secondChapterID)
        var strayEntry = LibraryEntry(kind: .attribute, name: "路外属性")
        strayEntry.attachedNodeIDs = [stray.id]
        try ProjectEditing.apply(
            ProjectMutations.appendNode(stray, to: project) + ProjectMutations.appendLibraryEntry(strayEntry, to: project),
            to: &project
        )
        let route = StoryRoute.paths(to: script.ending, in: project)
        let groups = ReferenceDigest.libraryGroups(project: project, allowedNodeIDs: Set(route.nodeIDs))
        let names = groups.flatMap(\.rows).map(\.name)
        #expect(!names.contains("路外属性"))
        #expect(names.contains("铜钥匙"))

        let unfiltered = ReferenceDigest.libraryGroups(project: project)
        #expect(unfiltered.flatMap(\.rows).map(\.name).contains("路外属性"))
    }

    @Test("属性与技能的最后一个持有人摘不掉，物品可以换手")
    func ownerCannotBeLost() throws {
        var project = ConvergenceDemo.make().project
        let owner = try #require(project.characters.first)
        let skill = LibraryEntry(kind: .skill, name: "引息诀", ownerCharacterIDs: [owner.id])
        let item = LibraryEntry(kind: .item, name: "铜钥匙", ownerCharacterIDs: [owner.id])
        try ProjectEditing.apply(
            ProjectMutations.appendLibraryEntry(skill, to: project)
                + ProjectMutations.appendLibraryEntry(item, to: project),
            to: &project
        )

        #expect(ProjectMutations.removeLibraryOwner(owner.id, from: skill.id, in: project).isEmpty)
        let removeItem = ProjectMutations.removeLibraryOwner(owner.id, from: item.id, in: project)
        #expect(!removeItem.isEmpty)

        let updateSkill = ProjectMutations.updateLibraryEntry(skill.id, in: project) {
            $0.ownerCharacterIDs = []
        }
        #expect(updateSkill.isEmpty)
    }

    @Test("数值夹在 0 与上限之间，增减走同一套")
    func valueClamp() throws {
        var project = ConvergenceDemo.make().project
        let owner = try #require(project.characters.first)
        let hp = LibraryEntry(kind: .attribute, name: "血量", ownerCharacterIDs: [owner.id], value: 80, maxValue: 100)
        try ProjectEditing.apply(ProjectMutations.appendLibraryEntry(hp, to: project), to: &project)

        try ProjectEditing.apply(ProjectMutations.adjustLibraryValue(hp.id, by: -35, in: project), to: &project)
        #expect(project.libraryEntry(hp.id)?.value == 45)
        try ProjectEditing.apply(ProjectMutations.adjustLibraryValue(hp.id, by: 999, in: project), to: &project)
        #expect(project.libraryEntry(hp.id)?.value == 100)
        try ProjectEditing.apply(ProjectMutations.adjustLibraryValue(hp.id, by: -999, in: project), to: &project)
        #expect(project.libraryEntry(hp.id)?.value == 0)
        #expect(project.libraryEntry(hp.id)?.maxValue == 100)
    }

    @Test("属性与技能不挂场景，物品可以挂")
    func scenesOnlyForItems() throws {
        var project = ConvergenceDemo.make().project
        let script = ConvergenceDemo.make()
        let owner = try #require(project.characters.first)
        let skill = LibraryEntry(kind: .skill, name: "引息诀", ownerCharacterIDs: [owner.id])
        try ProjectEditing.apply(ProjectMutations.appendLibraryEntry(skill, to: project), to: &project)
        #expect(ProjectMutations.attachLibraryEntry(skill.id, to: script.lantern, in: project).isEmpty)
        #expect(project.libraryEntry(skill.id)?.attachedNodeIDs.isEmpty == true)
    }

    @Test("第一位人物默认是主人公，换人要显式设")
    func protagonist() throws {
        var project = StoryProject.empty(title: "主人公")
        let first = StoryCharacter(name: "阿禾")
        let second = StoryCharacter(name: "梁婆婆")
        try ProjectEditing.apply(ProjectMutations.appendCharacter(first, to: project), to: &project)
        #expect(project.characters[0].isProtagonist)
        try ProjectEditing.apply(ProjectMutations.appendCharacter(second, to: project), to: &project)
        #expect(project.characters.map(\.isProtagonist) == [true, false])

        try ProjectEditing.apply(ProjectMutations.setProtagonist(second.id, in: project), to: &project)
        #expect(project.characters.map(\.isProtagonist) == [false, true])
        #expect(project.protagonist?.id == second.id)
    }

    @Test("删人物时，只属于他的属性与技能一起删，物品留下")
    func deleteCharacterOwnedEntries() throws {
        var project = ConvergenceDemo.make().project
        let owner = try #require(project.characters.first)
        let skill = LibraryEntry(kind: .skill, name: "引息诀", ownerCharacterIDs: [owner.id])
        let item = LibraryEntry(kind: .item, name: "铜钥匙", ownerCharacterIDs: [owner.id])
        try ProjectEditing.apply(
            ProjectMutations.appendLibraryEntry(skill, to: project)
                + ProjectMutations.appendLibraryEntry(item, to: project),
            to: &project
        )

        let operations = ProjectMutations.deleteCharacter(owner.id, in: project)
        var working = project
        try ProjectEditing.apply(operations, to: &working)
        #expect(working.libraryEntry(skill.id) == nil)
        #expect(working.libraryEntry(item.id)?.ownerCharacterIDs.isEmpty == true)
        // 阿禾是主人公，删掉后剩下的人接手。
        #expect(working.characters.contains { $0.isProtagonist })

        try ProjectEditing.revert(operations, in: &working)
        #expect(working.libraryEntry(skill.id) == project.libraryEntry(skill.id))
        #expect(working.characters == project.characters)
    }

    @Test("校验点名没有主人公、属性没有持有人")
    func validatorProtagonistAndOwners() throws {
        var project = ConvergenceDemo.make().project
        for index in project.characters.indices { project.characters[index].isProtagonist = false }
        project.library.append(LibraryEntry(kind: .attribute, name: "血量"))
        let issues = ProjectValidator.issues(in: project)
        #expect(issues.contains { $0.contains("还没有标出主人公") })
        #expect(issues.contains { $0.contains("还没有持有人") })
    }

    @Test("新字段跟着工程包往返")
    func newFieldsRoundTrip() throws {
        var project = ConvergenceDemo.make().project
        let owner = try #require(project.characters.first)
        let hp = LibraryEntry(kind: .attribute, name: "血量", ownerCharacterIDs: [owner.id], value: 72, maxValue: 100)
        try ProjectEditing.apply(ProjectMutations.appendLibraryEntry(hp, to: project), to: &project)
        let decoded = try ProjectCoding.decode(ProjectCoding.encode(project))
        #expect(decoded.libraryEntry(hp.id) == project.libraryEntry(hp.id))
        #expect(decoded.characters == project.characters)
    }

    @Test("分类与配方跟着工程包往返，并参与校验")
    func categoriesAndRecipes() throws {
        var project = ConvergenceDemo.make().project
        let herb = LibraryCategory(kind: .item, name: "药草")
        let core = LibraryCategory(kind: .item, name: "内丹")
        try ProjectEditing.apply(
            ProjectMutations.appendCategory(herb, to: project)
                + ProjectMutations.appendCategory(core, to: project),
            to: &project
        )
        let lingcao = LibraryEntry(kind: .item, name: "灵草", categoryIDs: [herb.id])
        let neidan = LibraryEntry(kind: .item, name: "内丹", categoryIDs: [core.id])
        let xiandan = LibraryEntry(kind: .item, name: "仙丹")
        try ProjectEditing.apply(
            ProjectMutations.appendLibraryEntry(lingcao, to: project)
                + ProjectMutations.appendLibraryEntry(neidan, to: project)
                + ProjectMutations.appendLibraryEntry(xiandan, to: project),
            to: &project
        )
        let recipe = LibraryRecipe(
            kind: .item,
            inputs: [RecipeRef(categoryID: herb.id, count: 2), RecipeRef(categoryID: core.id)],
            output: RecipeRef(entryID: xiandan.id),
            note: "先炼药草，再合内丹。"
        )
        try ProjectEditing.apply(ProjectMutations.appendRecipe(recipe, to: project), to: &project)

        let decoded = try ProjectCoding.decode(ProjectCoding.encode(project))
        #expect(decoded.libraryCategories == project.libraryCategories)
        #expect(decoded.libraryRecipes == project.libraryRecipes)
        #expect(decoded.libraryEntry(lingcao.id)?.categoryIDs == [herb.id])
        #expect(ProjectValidator.issues(in: decoded).isEmpty)

        let groups = ReferenceDigest.libraryGroups(project: decoded)
        let row = try #require(groups.flatMap(\.rows).first { $0.name == "灵草" })
        #expect(row.categoryNames == ["药草"])
        let recipeRows = ReferenceDigest.recipeRows(project: decoded)
        #expect(recipeRows.first?.inputs == ["药草 ×2", "内丹"])
        #expect(recipeRows.first?.output == "仙丹")

        let markdown = OutlineMarkdown.render(project: decoded)
        #expect(markdown.contains("分类：药草"))
        #expect(markdown.contains("关系"))
        #expect(markdown.contains("药草 ×2 + 内丹 → 仙丹"))
    }

    @Test("删分类摘掉条目的分类并带走配方；删条目带走配方")
    func deleteCategoryAndEntryCleanup() throws {
        var project = ConvergenceDemo.make().project
        let herb = LibraryCategory(kind: .item, name: "药草")
        let entry = LibraryEntry(kind: .item, name: "灵草", categoryIDs: [herb.id])
        let output = LibraryEntry(kind: .item, name: "丹药")
        try ProjectEditing.apply(
            ProjectMutations.appendCategory(herb, to: project)
                + ProjectMutations.appendLibraryEntry(entry, to: project)
                + ProjectMutations.appendLibraryEntry(output, to: project),
            to: &project
        )
        let recipe = LibraryRecipe(
            kind: .item,
            inputs: [RecipeRef(categoryID: herb.id)],
            output: RecipeRef(entryID: output.id)
        )
        try ProjectEditing.apply(ProjectMutations.appendRecipe(recipe, to: project), to: &project)

        var working = project
        let deleteCategory = ProjectMutations.deleteCategory(herb.id, in: working)
        try ProjectEditing.apply(deleteCategory, to: &working)
        #expect(working.category(herb.id) == nil)
        #expect(working.libraryEntry(entry.id)?.categoryIDs.isEmpty == true)
        #expect(working.recipe(recipe.id) == nil)
        try ProjectEditing.revert(deleteCategory, in: &working)
        #expect(working.libraryEntry(entry.id)?.categoryIDs == [herb.id])
        #expect(working.recipe(recipe.id) == recipe)

        let deleteEntry = ProjectMutations.deleteLibraryEntry(output.id, in: working)
        try ProjectEditing.apply(deleteEntry, to: &working)
        #expect(working.libraryEntry(output.id) == nil)
        #expect(working.recipe(recipe.id) == nil)
    }
}
