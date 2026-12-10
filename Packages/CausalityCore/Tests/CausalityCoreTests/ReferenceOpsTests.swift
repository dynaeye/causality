import Foundation
import Testing
@testable import CausalityCore

@Suite("CLI / MCP：资料、旁白与线索")
struct ReferenceOpsTests {
    private func project() -> StoryProject { ConvergenceDemo.make().project }

    private static func script(_ json: String) throws -> OperationScript {
        try JSONDecoder().decode(OperationScript.self, from: Data(json.utf8))
    }

    @Test("addLibraryEntry 建物品并挂人物与场景，adjust 收在 0...上限")
    func addAndAdjustItem() throws {
        var project = project()
        let owner = try #require(project.characters.first)
        let scene = try #require(project.nodes.first)

        let ops = try Self.script("""
        {"ops":[
          {"op":"addLibraryEntry","kind":"item","name":"铜钥匙","summary":"能开钟楼侧门",
           "owners":["\(owner.name)"],"scenes":["\(scene.title)"],"value":5,"maxValue":9},
          {"op":"adjustLibraryValue","entry":"铜钥匙","delta":-20}
        ]}
        """)
        let results = try OperationRunner.apply(ops, to: &project)
        #expect(results.count == 2)
        let entry = try #require(project.library.first { $0.name == "铜钥匙" })
        #expect(entry.ownerCharacterIDs == [owner.id])
        #expect(entry.attachedNodeIDs == [scene.id])
        #expect(entry.value == 0)
        #expect(results[0].createdID == entry.id.rawValue.uuidString)

        let raise = try Self.script("""
        {"ops":[{"op":"adjustLibraryValue","entry":"铜钥匙","delta":99}]}
        """)
        _ = try OperationRunner.apply(raise, to: &project)
        #expect(project.libraryEntry(entry.id)?.value == 9)
    }

    @Test("属性与技能必须有持有人，也不能挂场景")
    func attributeRules() throws {
        var project = project()
        let owner = try #require(project.characters.first)
        let scene = try #require(project.nodes.first)

        let noOwner = try Self.script("""
        {"ops":[{"op":"addLibraryEntry","kind":"attribute","name":"血量","value":100,"maxValue":100}]}
        """)
        do {
            _ = try OperationRunner.apply(noOwner, to: &project)
            Issue.record("没有持有人应当失败")
        } catch let error as ScriptError {
            #expect(error.reason.contains("owners"))
        }

        let withScene = try Self.script("""
        {"ops":[{"op":"addLibraryEntry","kind":"skill","name":"引息诀",
          "owners":["\(owner.name)"],"scenes":["\(scene.title)"]}]}
        """)
        do {
            _ = try OperationRunner.apply(withScene, to: &project)
            Issue.record("属性技能挂场景应当失败")
        } catch let error as ScriptError {
            #expect(error.reason.contains("不能挂场景"))
        }
    }

    @Test("最后一个持有人不能通过 update 摘空")
    func canNotOrphan() throws {
        var project = project()
        let owner = try #require(project.characters.first)
        let add = try Self.script("""
        {"ops":[{"op":"addLibraryEntry","kind":"skill","name":"引息诀","owners":["\(owner.name)"]}]}
        """)
        _ = try OperationRunner.apply(add, to: &project)

        let patch = try Self.script("""
        {"ops":[{"op":"updateLibraryEntry","entry":"引息诀","owners":[]}]}
        """)
        do {
            _ = try OperationRunner.apply(patch, to: &project)
            Issue.record("摘空持有人应当失败")
        } catch let error as ScriptError {
            #expect(error.reason.contains("持有人"))
        }
        #expect(project.library.first { $0.name == "引息诀" }?.ownerCharacterIDs.count == 1)
    }

    @Test("旁白：新增带条件、改条件与停用、删除")
    func ambientOps() throws {
        var project = project()
        let owner = try #require(project.characters.first)
        let scene = try #require(project.nodes.first)

        let add = try Self.script("""
        {"ops":[{"op":"addAmbient","card":"\(scene.title)","kind":"inner","speaker":"\(owner.name)",
          "text":"河水比记忆里凉。","conditions":[{"dimension":"weather","value":"雨"}],"weight":3}]}
        """)
        let results = try OperationRunner.apply(add, to: &project)
        let line = try #require(project.ambientLines.first { $0.text == "河水比记忆里凉。" })
        #expect(line.speakerCharacterID == owner.id)
        #expect(line.conditions.first?.dimension == .weather)
        #expect(results[0].createdID == line.id.rawValue.uuidString)

        let patch = try Self.script("""
        {"ops":[{"op":"updateAmbient","ambient":"\(line.id.rawValue.uuidString)",
          "conditions":[{"dimension":"emotion","value":"低落"}],"enabled":false,"weight":7}]}
        """)
        _ = try OperationRunner.apply(patch, to: &project)
        let changed = try #require(project.ambientLine(line.id))
        #expect(changed.conditions.first?.dimension == .emotion)
        #expect(changed.isEnabled == false)
        #expect(changed.weight == 7)

        let delete = try Self.script("""
        {"ops":[{"op":"deleteAmbient","ambient":"\(line.id.rawValue.uuidString)"}]}
        """)
        _ = try OperationRunner.apply(delete, to: &project)
        #expect(project.ambientLine(line.id) == nil)
    }

    @Test("线索：建线、记点、移点、改名、删除")
    func threadOps() throws {
        var project = project()
        let scene = try #require(project.nodes.first)

        let add = try Self.script("""
        {"ops":[
          {"op":"addThread","name":"河灯底下的字","kind":"foreshadow","summary":"灯底是母亲的字。"},
          {"op":"addThreadEntry","thread":"河灯底下的字","card":"\(scene.title)","role":"plant","text":"捞灯时看见字。"},
          {"op":"updateThread","thread":"河灯底下的字","summary":"改过的摘要"}
        ]}
        """)
        let results = try OperationRunner.apply(add, to: &project)
        let thread = try #require(project.threads.first { $0.name == "河灯底下的字" })
        #expect(thread.entries.count == 1)
        #expect(thread.summary == "改过的摘要")
        #expect(results[0].createdID == thread.id.rawValue.uuidString)

        let remove = try Self.script("""
        {"ops":[{"op":"removeThreadEntry","thread":"河灯底下的字","card":"\(scene.title)","role":"plant"}]}
        """)
        _ = try OperationRunner.apply(remove, to: &project)
        #expect(project.threads.first { $0.id == thread.id }?.entries.isEmpty == true)

        let delete = try Self.script("""
        {"ops":[{"op":"deleteThread","thread":"河灯底下的字"}]}
        """)
        _ = try OperationRunner.apply(delete, to: &project)
        #expect(project.threads.first { $0.id == thread.id } == nil)
    }

    @Test("setProtagonist 换人只留一位")
    func setProtagonistOp() throws {
        var project = project()
        let second = try #require(project.characters.dropFirst().first)
        let ops = try Self.script("""
        {"ops":[{"op":"setProtagonist","character":"\(second.name)"}]}
        """)
        _ = try OperationRunner.apply(ops, to: &project)
        #expect(project.protagonist?.id == second.id)
        #expect(project.characters.filter(\.isProtagonist).count == 1)
    }

    @Test("不认识的 op / 缺字段会解码失败")
    func decodeFailures() {
        #expect(throws: (any Error).self) {
            try Self.script("""
            {"ops":[{"op":"addLibraryEntry","name":"没有类别"}]}
            """)
        }
        #expect(throws: (any Error).self) {
            try Self.script("""
            {"ops":[{"op":"adjustLibraryValue","entry":"铜钥匙"}]}
            """)
        }
        #expect(throws: (any Error).self) {
            try Self.script("""
            {"ops":[{"op":"addThreadEntry","thread":"线索","card":"卡","role":"unknown"}]}
            """)
        }
    }

    @Test("moveChapter 走 apply_ops，章节顺序跟着改")
    func moveChapterOp() throws {
        var builder = ProjectBuilder(seed: 111, title: "章节 ops")
        let first = builder.project.chapters[0].id
        let second = builder.addChapter(title: "第二")
        _ = builder.addNode(title: "A", chapterID: first, isEntry: true)
        _ = builder.addNode(title: "B", chapterID: second, isEntry: true)
        var project = builder.finalized()

        let ops = try Self.script("""
        {"ops":[{"op":"moveChapter","chapter":"第二","index":0}]}
        """)
        _ = try OperationRunner.apply(ops, to: &project)
        #expect(project.chapters.map(\.id) == [second, first])
        #expect(project.node(project.nodes.first { $0.title == "B" }?.id ?? NodeID())?.chapterID == second)
    }

    @Test("分类与配方走 apply_ops")
    func categoryAndRecipeOps() throws {
        var project = project()
        let ops = try Self.script("""
        {"ops":[
          {"op":"addCategory","kind":"item","name":"药草"},
          {"op":"addCategory","kind":"item","name":"内丹"},
          {"op":"addLibraryEntry","kind":"item","name":"灵草"},
          {"op":"addLibraryEntry","kind":"item","name":"兽内丹"},
          {"op":"addLibraryEntry","kind":"item","name":"仙丹"},
          {"op":"addRecipe","kind":"item",
           "inputs":[{"refKind":"category","name":"药草","count":2},{"refKind":"category","name":"内丹"}],
           "output":{"refKind":"entry","name":"仙丹"},"note":"先炼后合"}
        ]}
        """)
        let results = try OperationRunner.apply(ops, to: &project)
        let recipe = try #require(project.libraryRecipes.first)
        #expect(recipe.inputs.count == 2)
        #expect(recipe.inputs[0].count == 2)
        #expect(recipe.note == "先炼后合")
        #expect(project.libraryCategories.count == 2)
        #expect(results.last?.createdID == recipe.id.rawValue.uuidString)

        let patch = try Self.script("""
        {"ops":[{"op":"updateRecipe","recipe":"\(recipe.id.rawValue.uuidString)","enabled":false,"note":"改过"}]}
        """)
        _ = try OperationRunner.apply(patch, to: &project)
        #expect(project.recipe(recipe.id)?.isEnabled == false)
        #expect(project.recipe(recipe.id)?.note == "改过")

        let delete = try Self.script("""
        {"ops":[{"op":"deleteRecipe","recipe":"\(recipe.id.rawValue.uuidString)"}]}
        """)
        _ = try OperationRunner.apply(delete, to: &project)
        #expect(project.recipe(recipe.id) == nil)
    }

    @Test("addLibraryRelation 是 addRecipe 的别名")
    func libraryRelationAlias() throws {
        var project = project()
        let ops = try Self.script("""
        {"ops":[
          {"op":"addLibraryEntry","kind":"item","name":"青草"},
          {"op":"addLibraryEntry","kind":"item","name":"灵丹"},
          {"op":"addLibraryRelation","kind":"item",
           "inputs":[{"refKind":"entry","name":"青草","count":2}],
           "output":{"refKind":"entry","name":"灵丹"},"note":"两株成丹"}
        ]}
        """)
        _ = try OperationRunner.apply(ops, to: &project)
        let recipe = try #require(project.libraryRecipes.first)
        #expect(recipe.inputs.first?.count == 2)
        #expect(recipe.note == "两株成丹")
    }
}
