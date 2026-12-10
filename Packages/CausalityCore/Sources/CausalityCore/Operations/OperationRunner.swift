import Foundation

/// 一条操作执行完的结果。失败会抛 `ScriptError`，成功时这里只有可用的线索。
public struct ScriptResult: Sendable, Equatable {
    public var index: Int
    public var op: String
    public var detail: String
    /// 新建对象的 UUID，方便下一条操作直接引用。
    public var createdID: String?

    public init(index: Int, op: String, detail: String, createdID: String? = nil) {
        self.index = index
        self.op = op
        self.detail = detail
        self.createdID = createdID
    }
}

public struct ScriptError: Error, CustomStringConvertible, LocalizedError {
    public var index: Int
    public var op: String
    public var reason: String

    public init(index: Int, op: String, reason: String) {
        self.index = index
        self.op = op
        self.reason = reason
    }

    public var description: String {
        "第 \(index + 1) 条 \(op) 失败：\(reason)"
    }

    public var errorDescription: String? { description }
}

/// 按顺序把脚本落到工程上。任何一条失败都停下，已执行的部分留在 `project` 里，
/// 由调用方决定要不要保存。
/// 引用解析失败。由调用方补上「第几条、哪个 op」。
private struct ResolveFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

public enum OperationRunner {
    public static func apply(_ script: OperationScript, to project: inout StoryProject) throws -> [ScriptResult] {
        var results: [ScriptResult] = []
        for (index, op) in script.ops.enumerated() {
            do {
                let result = try perform(op, index: index, on: &project)
                results.append(result)
            } catch let error as ScriptError {
                throw error
            } catch {
                throw ScriptError(index: index, op: op.name, reason: "\(error)")
            }
        }
        return results
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private static func perform(_ op: ScriptOp, index: Int, on project: inout StoryProject) throws -> ScriptResult {
        switch op {
        case let .updateHeader(title, logline):
            try apply(ProjectMutations.updateHeader(title: title, logline: logline, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.text("更新项目头"))

        case let .arrangeCanvas(columns):
            let operations = CanvasLayout.arrange(project: project, columns: columns ?? CanvasLayout.defaultColumns)
            try apply(operations, to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("重排 %lld 张卡", operations.count / 2))

        case let .addChapter(title, summary):
            let chapter = Chapter(title: title, summary: summary ?? "")
            try apply(ProjectMutations.appendChapter(chapter, to: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("新建章节「%@」", title), createdID: chapter.id.rawValue.uuidString)

        case let .updateChapter(ref, title, summary):
            let id = try chapterID(ref, in: project)
            let ops = ProjectMutations.updateChapter(id, in: project) { chapter in
                if let title { chapter.title = title }
                if let summary { chapter.summary = summary }
            }
            try apply(ops, to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("改章节「%@」", title ?? ref))

        case let .moveChapter(ref, target):
            let id = try chapterID(ref, in: project)
            try apply(ProjectMutations.moveChapter(id, to: target, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("移动章节「%@」→ 第 %lld 位", ref, target + 1))

        case let .deleteChapter(ref):
            let id = try chapterID(ref, in: project)
            try apply(ProjectMutations.deleteChapter(id, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("删章节「%@」", ref))

        case let .addCard(draft):
            return try addCard(draft, index: index, on: &project)

        case let .updateCard(ref, patch):
            return try updateCard(ref: ref, patch: patch, index: index, on: &project)

        case let .moveCard(ref, chapterRef, targetIndex):
            let id = try nodeID(ref, in: project)
            let chapter: ChapterID?
            if let chapterRef {
                chapter = try chapterID(chapterRef, in: project)
            } else {
                chapter = project.node(id)?.chapterID
            }
            guard let chapter else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.format("「%@」没有所属章节，moveCard 需要 chapter", ref))
            }
            try apply(ProjectMutations.moveCard(id, toChapter: chapter, at: targetIndex ?? Int.max, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("移动卡片「%@」", ref))

        case let .deleteCard(ref):
            let id = try nodeID(ref, in: project)
            try apply(ProjectMutations.deleteNode(id, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("删卡片「%@」", ref))

        case let .setEntry(ref, isEntry):
            let id = try nodeID(ref, in: project)
            try apply(ProjectMutations.setEntry(id, isEntry: isEntry, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: isEntry ? CoreText.format("故事入口 开：「%@」", ref) : CoreText.format("故事入口 关：「%@」", ref))

        case let .connect(from, to, kind, label, condition, mainline):
            let start = try nodeID(from, in: project)
            let end = try nodeID(to, in: project)
            let before = Set(project.edges.map(\.id))
            try apply(ProjectMutations.connect(
                from: start,
                to: end,
                kind: kind ?? .plain,
                label: label ?? "",
                condition: condition ?? "",
                in: project
            ), to: &project)
            guard let edge = project.edges.first(where: { !before.contains($0.id) }) else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("连线没有落下"))
            }
            if mainline == true {
                try apply(ProjectMutations.setMainline(edge.id, in: project), to: &project)
            }
            return ScriptResult(
                index: index,
                op: op.name,
                detail: CoreText.format("连线「%@」→「%@」", from, to),
                createdID: edge.id.rawValue.uuidString
            )

        case let .updateEdge(ref, label, condition, kind, mainline):
            let id = try edgeID(ref, in: project)
            try apply(ProjectMutations.updateEdge(id, in: project) { edge in
                if let label { edge.label = label }
                if let condition { edge.condition = condition }
                if let kind { edge.kind = kind }
            }, to: &project)
            if let mainline {
                let ops = mainline
                    ? ProjectMutations.setMainline(id, in: project)
                    : ProjectMutations.clearMainline(id, in: project)
                try apply(ops, to: &project)
            }
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("改连线「%@」", ref))

        case let .deleteEdge(ref):
            let id = try edgeID(ref, in: project)
            try apply(ProjectMutations.disconnect(id, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("删连线「%@」", ref))

        case let .addCharacter(name, summary, notes):
            let character = StoryCharacter(name: name, summary: summary ?? "", notes: notes ?? "")
            try apply(ProjectMutations.appendCharacter(character, to: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("新建人物「%@」", name), createdID: character.id.rawValue.uuidString)

        case let .updateCharacter(ref, name, summary, notes):
            let id = try characterID(ref, in: project)
            try apply(ProjectMutations.updateCharacter(id, in: project) { character in
                if let name { character.name = name }
                if let summary { character.summary = summary }
                if let notes { character.notes = notes }
            }, to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("改人物「%@」", ref))

        case let .deleteCharacter(ref):
            let id = try characterID(ref, in: project)
            try apply(ProjectMutations.deleteCharacter(id, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("删人物「%@」", ref))

        case let .addRelation(from, to, kind):
            let source = try characterID(from, in: project)
            let target = try characterID(to, in: project)
            try apply(ProjectMutations.addRelation(kind, from: source, to: target, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: "\(from) —\(kind.rawValue)→ \(to)")

        case let .addPlace(name, summary, notes):
            let place = StoryPlace(name: name, summary: summary ?? "", notes: notes ?? "")
            try apply(ProjectMutations.appendPlace(place, to: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("新建地点「%@」", name), createdID: place.id.rawValue.uuidString)

        case let .updatePlace(ref, name, summary, notes):
            let id = try placeID(ref, in: project)
            try apply(ProjectMutations.updatePlace(id, in: project) { place in
                if let name { place.name = name }
                if let summary { place.summary = summary }
                if let notes { place.notes = notes }
            }, to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("改地点「%@」", ref))

        case let .addSetting(title, text, confirmed, locked):
            let setting = Setting(title: title, text: text ?? "")
            try apply(ProjectMutations.appendSetting(setting, to: project), to: &project)
            if confirmed != nil { try setSetting(setting.id, confirmed: confirmed, locked: nil, index: index, project: &project) }
            if locked != nil { try setSetting(setting.id, confirmed: nil, locked: locked, index: index, project: &project) }
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("新建事实设定「%@」", title), createdID: setting.id.rawValue.uuidString)

        case let .updateSetting(ref, title, text, confirmed, locked):
            let id = try settingID(ref, in: project)
            try apply(ProjectMutations.updateSetting(id, in: project) { setting in
                if let title { setting.title = title }
                if let text { setting.text = text }
            }, to: &project)
            try setSetting(id, confirmed: confirmed, locked: locked, index: index, project: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("改事实设定「%@」", ref))

        case let .attachSetting(settingRef, cardRef):
            let setting = try settingID(settingRef, in: project)
            let card = try nodeID(cardRef, in: project)
            try apply(ProjectMutations.attachSetting(setting, to: card, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("「%@」挂到「%@」", settingRef, cardRef))

        case let .detachSetting(settingRef, cardRef):
            let setting = try settingID(settingRef, in: project)
            let card = try nodeID(cardRef, in: project)
            try apply(ProjectMutations.detachSetting(setting, from: card, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("「%@」离开「%@」", settingRef, cardRef))

        case let .deleteSetting(ref):
            let id = try settingID(ref, in: project)
            do {
                try apply(ProjectMutations.deleteSetting(id, in: project), to: &project)
            } catch let error as EditError {
                throw ScriptError(index: index, op: op.name, reason: error.description)
            }
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("删事实设定「%@」", ref))

        case let .addLibraryEntry(draft):
            let owners = try draft.owners.map { try characterID($0, in: project) }
            let categories = try draft.categories.map { try categoryID($0, kind: draft.kind, in: project) }
            if draft.kind.requiresCharacter, owners.isEmpty {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("属性与技能需要 owners，至少一个人物"))
            }
            let scenes = try draft.scenes.map { try nodeID($0, in: project) }
            if draft.kind.requiresCharacter, !scenes.isEmpty {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("属性与技能跟随人物，不能挂场景"))
            }
            let entry = LibraryEntry(
                kind: draft.kind,
                name: draft.name,
                summary: draft.summary,
                detail: draft.detail,
                tags: draft.tags,
                categoryIDs: categories,
                ownerCharacterIDs: owners,
                attachedNodeIDs: scenes,
                value: draft.value,
                maxValue: draft.maxValue
            )
            try apply(ProjectMutations.appendLibraryEntry(entry, to: project), to: &project)
            return ScriptResult(
                index: index,
                op: op.name,
                detail: CoreText.format("新建%@「%@」", CoreText.text(draft.kind.displayName), draft.name),
                createdID: entry.id.rawValue.uuidString
            )

        case let .updateLibraryEntry(ref, patch):
            guard !patch.isEmpty else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("没有任何要改的字段"))
            }
            let id = try libraryID(ref, in: project)
            guard let before = project.libraryEntry(id) else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.format("找不到资料「%@」", ref))
            }
            let owners = try patch.owners?.map { try characterID($0, in: project) }
            let categories = try patch.categories?.map { try categoryID($0, kind: before.kind, in: project) }
            if let owners, before.kind.requiresCharacter, owners.isEmpty {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("属性与技能至少要有一个持有人"))
            }
            let scenes = try patch.scenes?.map { try nodeID($0, in: project) }
            if let scenes, before.kind != .item, !scenes.isEmpty {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("属性与技能跟随人物，不能挂场景"))
            }
            let operations = ProjectMutations.updateLibraryEntry(id, in: project) { entry in
                if let name = patch.name { entry.name = name }
                if let summary = patch.summary { entry.summary = summary }
                if let detail = patch.detail { entry.detail = detail }
                if let tags = patch.tags { entry.tags = tags }
                if let categories { entry.categoryIDs = categories }
                if let owners { entry.ownerCharacterIDs = owners }
                if let scenes { entry.attachedNodeIDs = scenes }
                if let value = patch.value { entry.value = value }
                if let maxValue = patch.maxValue { entry.maxValue = maxValue }
            }
            guard !operations.isEmpty else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("没有可应用的改动；最后一个持有人不能摘掉"))
            }
            try apply(operations, to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("改资料「%@」", ref))

        case let .deleteLibraryEntry(ref):
            let id = try libraryID(ref, in: project)
            try apply(ProjectMutations.deleteLibraryEntry(id, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("删资料「%@」", ref))

        case let .adjustLibraryValue(ref, delta):
            let id = try libraryID(ref, in: project)
            let operations = ProjectMutations.adjustLibraryValue(id, by: delta, in: project)
            guard !operations.isEmpty else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("数值没有变化"))
            }
            try apply(operations, to: &project)
            let value = project.libraryEntry(id)?.valueDescription ?? ""
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("「%@」数值 → %@", ref, value))

        case let .addAmbient(cardRef, draft):
            let card = try nodeID(cardRef, in: project)
            let speakerID: CharacterID?
            if let ref = draft.speaker, !ref.isEmpty {
                speakerID = try characterID(ref, in: project)
            } else {
                speakerID = nil
            }
            let line = AmbientLine(
                nodeID: card,
                kind: draft.kind,
                speakerCharacterID: speakerID,
                speakerName: speakerID == nil ? (draft.label ?? "") : "",
                text: draft.text,
                conditions: draft.conditions.map { AmbientCondition(dimension: $0.dimension, value: $0.value) },
                weight: draft.weight,
                isEnabled: draft.enabled
            )
            try apply(ProjectMutations.appendAmbientLine(line, to: project), to: &project)
            return ScriptResult(
                index: index,
                op: op.name,
                detail: CoreText.format("新建旁白「%@」", cardRef),
                createdID: line.id.rawValue.uuidString
            )

        case let .updateAmbient(ref, patch):
            guard !patch.isEmpty else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("没有任何要改的字段"))
            }
            let id = try ambientID(ref, in: project)
            guard let before = project.ambientLine(id) else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.format("找不到旁白「%@」", ref))
            }
            var speakerID = before.speakerCharacterID
            var speakerName = before.speakerName
            if let raw = patch.speaker {
                if raw.isEmpty {
                    speakerID = nil
                    speakerName = patch.label ?? ""
                } else {
                    speakerID = try characterID(raw, in: project)
                    speakerName = ""
                }
            } else if let label = patch.label {
                speakerID = nil
                speakerName = label
            }
            let operations = ProjectMutations.updateAmbientLine(id, in: project) { line in
                if let kind = patch.kind { line.kind = kind }
                if let text = patch.text { line.text = text }
                if let conditions = patch.conditions {
                    line.conditions = conditions.map { AmbientCondition(dimension: $0.dimension, value: $0.value) }
                }
                if let weight = patch.weight { line.weight = weight }
                if let enabled = patch.enabled { line.isEnabled = enabled }
                line.speakerCharacterID = speakerID
                line.speakerName = speakerName
            }
            guard !operations.isEmpty else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("没有可应用的改动"))
            }
            try apply(operations, to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("改旁白「%@」", ref))

        case let .deleteAmbient(ref):
            let id = try ambientID(ref, in: project)
            try apply(ProjectMutations.deleteAmbientLine(id, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("删旁白「%@」", ref))

        case let .addThread(name, kind, summary, notes):
            let thread = StoryThread(name: name, kind: kind, summary: summary ?? "", notes: notes ?? "")
            try apply(ProjectMutations.appendThread(thread, to: project), to: &project)
            return ScriptResult(
                index: index,
                op: op.name,
                detail: CoreText.format("新建线索「%@」", name),
                createdID: thread.id.rawValue.uuidString
            )

        case let .updateThread(ref, name, kind, summary, notes):
            let id = try threadID(ref, in: project)
            let operations = ProjectMutations.updateThread(id, in: project) { thread in
                if let name { thread.name = name }
                if let kind { thread.kind = kind }
                if let summary { thread.summary = summary }
                if let notes { thread.notes = notes }
            }
            guard !operations.isEmpty else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("没有可应用的改动"))
            }
            try apply(operations, to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("改线索「%@」", ref))

        case let .deleteThread(ref):
            let id = try threadID(ref, in: project)
            try apply(ProjectMutations.deleteThread(id, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("删线索「%@」", ref))

        case let .addThreadEntry(threadRef, cardRef, role, text):
            let thread = try threadID(threadRef, in: project)
            let card = try nodeID(cardRef, in: project)
            let entry = ThreadEntry(nodeID: card, role: role, text: text ?? "")
            let operations = ProjectMutations.addThreadEntry(entry, threadID: thread, in: project)
            guard !operations.isEmpty else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("这一点已经在线索上了"))
            }
            try apply(operations, to: &project)
            return ScriptResult(
                index: index,
                op: op.name,
                detail: CoreText.format("「%@」记为%@", cardRef, CoreText.text(role.displayName)),
                createdID: entry.id.uuidString
            )

        case let .removeThreadEntry(threadRef, cardRef, role):
            let thread = try threadID(threadRef, in: project)
            let card = try nodeID(cardRef, in: project)
            guard let existing = project.threads.first(where: { $0.id == thread })?
                .entries.first(where: { $0.nodeID == card && $0.role == role }) else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("线索上没有这一点"))
            }
            try apply(ProjectMutations.removeThreadEntry(existing.id, threadID: thread, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("「%@」移出线索", cardRef))

        case let .setProtagonist(ref):
            let id = try characterID(ref, in: project)
            try apply(ProjectMutations.setProtagonist(id, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("主人公 →「%@」", ref))

        case let .addCategory(kind, name, summary):
            let category = LibraryCategory(kind: kind, name: name, summary: summary ?? "")
            try apply(ProjectMutations.appendCategory(category, to: project), to: &project)
            return ScriptResult(
                index: index,
                op: op.name,
                detail: CoreText.format("新建%@分类「%@」", CoreText.text(kind.displayName), name),
                createdID: category.id.rawValue.uuidString
            )

        case let .updateCategory(ref, name, summary):
            let id = try categoryID(ref, in: project)
            let operations = ProjectMutations.updateCategory(id, in: project) { category in
                if let name { category.name = name }
                if let summary { category.summary = summary }
            }
            guard !operations.isEmpty else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("没有可应用的改动"))
            }
            try apply(operations, to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("改分类「%@」", ref))

        case let .deleteCategory(ref):
            let id = try categoryID(ref, in: project)
            try apply(ProjectMutations.deleteCategory(id, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("删分类「%@」", ref))

        case let .addRecipe(kind, inputDrafts, outputDraft, note):
            guard kind != .attribute else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("属性不建资料关系"))
            }
            let inputs = try recipeRefs(inputDrafts, kind: kind, in: project)
            let output = try recipeRef(outputDraft, kind: kind, in: project)
            let recipe = LibraryRecipe(kind: kind, inputs: inputs, output: output, note: note ?? "")
            try apply(ProjectMutations.appendRecipe(recipe, to: project), to: &project)
            return ScriptResult(
                index: index,
                op: op.name,
                detail: CoreText.format("新建配方「%@ → %@」", inputDrafts.map(\.name).joined(separator: " + "), outputDraft.name),
                createdID: recipe.id.rawValue.uuidString
            )

        case let .updateRecipe(ref, inputDrafts, outputDraft, note, enabled):
            let id = try recipeID(ref, in: project)
            guard let existing = project.recipe(id) else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.format("找不到配方「%@」", ref))
            }
            let inputs = try inputDrafts.map { try recipeRefs($0, kind: existing.kind, in: project) }
            let output = try outputDraft.map { try recipeRef($0, kind: existing.kind, in: project) }
            let operations = ProjectMutations.updateRecipe(id, in: project) { recipe in
                if let inputs { recipe.inputs = inputs }
                if let output { recipe.output = output }
                if let note { recipe.note = note }
                if let enabled { recipe.isEnabled = enabled }
            }
            guard !operations.isEmpty else {
                throw ScriptError(index: index, op: op.name, reason: CoreText.text("没有可应用的改动"))
            }
            try apply(operations, to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("改配方「%@」", ref))

        case let .deleteRecipe(ref):
            let id = try recipeID(ref, in: project)
            try apply(ProjectMutations.deleteRecipe(id, in: project), to: &project)
            return ScriptResult(index: index, op: op.name, detail: CoreText.format("删配方「%@」", ref))
        }
    }

    // MARK: - 卡片

    private static func addCard(_ draft: CardDraft, index: Int, on project: inout StoryProject) throws -> ScriptResult {
        let chapterID: ChapterID?
        if let ref = draft.chapter {
            chapterID = try self.chapterID(ref, in: project)
        } else if draft.status == .draft {
            chapterID = project.chapters.first?.id
        } else {
            // 念头与场景设定可以留在一章里，也可以先不归属任何章。
            chapterID = nil
        }
        if draft.status == .draft, chapterID == nil {
            throw ScriptError(index: index, op: "addCard", reason: CoreText.text("工程里还没有章节，先 addChapter"))
        }

        var node = StoryNode(
            kind: draft.kind,
            status: draft.status,
            title: draft.title,
            summary: draft.summary,
            body: draft.body,
            chapterID: chapterID,
            isEntry: draft.isEntry,
            characterIDs: try draft.characters.map { try characterID($0, in: project) },
            placeIDs: try draft.places.map { try placeID($0, in: project) }
        )

        let operations: [EditOperation]
        if let chapterID {
            let target: Int
            if let after = draft.after {
                let anchor = try nodeID(after, in: project)
                let order = project.chapter(chapterID)?.order ?? []
                target = (order.firstIndex(of: anchor) ?? order.count - 1) + 1
            } else if let explicit = draft.index {
                target = explicit
            } else {
                target = Int.max
            }
            operations = ProjectMutations.insertCard(node, in: chapterID, at: target, in: project)
        } else {
            operations = ProjectMutations.appendNode(node, to: project)
        }
        try apply(operations, to: &project)

        guard let created = project.nodes.last(where: { $0.title == node.title }) else {
            throw ScriptError(index: index, op: "addCard", reason: CoreText.text("卡片没有落下"))
        }
        node = created
        for name in draft.settings {
            let setting = try settingID(name, in: project)
            try apply(ProjectMutations.attachSetting(setting, to: node.id, in: project), to: &project)
        }
        return ScriptResult(
            index: index,
            op: "addCard",
            detail: CoreText.format("新建卡片「%@」", draft.title),
            createdID: node.id.rawValue.uuidString
        )
    }

    private static func updateCard(ref: String, patch: CardPatch, index: Int, on project: inout StoryProject) throws -> ScriptResult {
        let id = try nodeID(ref, in: project)
        guard !patch.isEmpty else {
            throw ScriptError(index: index, op: "updateCard", reason: CoreText.text("没有任何要改的字段"))
        }
        let characterIDs = try patch.characters?.map { try characterID($0, in: project) }
        let placeIDs = try patch.places?.map { try placeID($0, in: project) }

        try apply(ProjectMutations.updateNode(id, in: project) { node in
            if let title = patch.title { node.title = title }
            if let summary = patch.summary { node.summary = summary }
            if let body = patch.body { node.body = body }
            if let kind = patch.kind { node.kind = kind }
            if let status = patch.status { node.status = status }
            if let isEntry = patch.isEntry { node.isEntry = isEntry }
            if let annotation = patch.annotation { node.annotation = annotation }
            if let characterIDs { node.characterIDs = characterIDs }
            if let placeIDs { node.placeIDs = placeIDs }
        }, to: &project)

        if let chapterRef = patch.chapter {
            let chapter = try chapterID(chapterRef, in: project)
            try apply(ProjectMutations.moveCard(id, toChapter: chapter, at: Int.max, in: project), to: &project)
        }
        return ScriptResult(index: index, op: "updateCard", detail: CoreText.format("改卡片「%@」", ref))
    }

    private static func setSetting(
        _ id: SettingID,
        confirmed: Bool?,
        locked: Bool?,
        index: Int,
        project: inout StoryProject
    ) throws {
        if let confirmed {
            try apply(ProjectMutations.setSettingConfirmed(id, confirmed, in: project), to: &project)
        }
        if let locked {
            try apply(ProjectMutations.setSettingLocked(id, locked, in: project), to: &project)
        }
    }

    private static func apply(_ operations: [EditOperation], to project: inout StoryProject) throws {
        try ProjectEditing.apply(operations, to: &project)
    }

    // MARK: - 引用解析（UUID 或名字）

    private static func nodeID(_ ref: String, in project: StoryProject) throws -> NodeID {
        if let id = UUID(uuidString: ref) {
            let value = NodeID(rawValue: id)
            if project.node(value) != nil { return value }
        }
        let matches = project.nodes.filter { $0.title == ref }
        switch matches.count {
        case 1: return matches[0].id
        case 0: throw ResolveFailure(message: "找不到卡片「\(ref)」")
        default: throw ResolveFailure(message: "卡片「\(ref)」重名，请改用 UUID：\(matches.map(\.id.rawValue.uuidString).joined(separator: ", "))")
        }
    }

    private static func chapterID(_ ref: String, in project: StoryProject) throws -> ChapterID {
        if let id = UUID(uuidString: ref), let chapter = project.chapter(ChapterID(rawValue: id)) {
            return chapter.id
        }
        let matches = project.chapters.filter { $0.title == ref }
        switch matches.count {
        case 1: return matches[0].id
        case 0: throw ResolveFailure(message: "找不到章节「\(ref)」")
        default: throw ResolveFailure(message: "章节「\(ref)」重名，请改用 UUID")
        }
    }

    private static func edgeID(_ ref: String, in project: StoryProject) throws -> EdgeID {
        if let id = UUID(uuidString: ref), let edge = project.edge(EdgeID(rawValue: id)) {
            return edge.id
        }
        let matches = project.edges.filter { $0.label == ref }
        switch matches.count {
        case 1: return matches[0].id
        case 0: throw ResolveFailure(message: "找不到连线「\(ref)」，请用 UUID 或连线文字")
        default: throw ResolveFailure(message: "连线文字「\(ref)」有多条，请改用 UUID")
        }
    }

    private static func characterID(_ ref: String, in project: StoryProject) throws -> CharacterID {
        if let id = UUID(uuidString: ref), let value = project.characters.first(where: { $0.id == CharacterID(rawValue: id) }) {
            return value.id
        }
        let matches = project.characters.filter { $0.name == ref }
        switch matches.count {
        case 1: return matches[0].id
        case 0: throw ResolveFailure(message: "找不到人物「\(ref)」")
        default: throw ResolveFailure(message: "人物「\(ref)」重名，请改用 UUID")
        }
    }

    private static func placeID(_ ref: String, in project: StoryProject) throws -> PlaceID {
        if let id = UUID(uuidString: ref), let value = project.places.first(where: { $0.id == PlaceID(rawValue: id) }) {
            return value.id
        }
        let matches = project.places.filter { $0.name == ref }
        switch matches.count {
        case 1: return matches[0].id
        case 0: throw ResolveFailure(message: "找不到地点「\(ref)」")
        default: throw ResolveFailure(message: "地点「\(ref)」重名，请改用 UUID")
        }
    }

    private static func libraryID(_ ref: String, in project: StoryProject) throws -> LibraryID {
        if let id = UUID(uuidString: ref), project.libraryEntry(LibraryID(rawValue: id)) != nil {
            return LibraryID(rawValue: id)
        }
        let matches = project.library.filter { $0.name == ref }
        switch matches.count {
        case 1: return matches[0].id
        case 0: throw ResolveFailure(message: "找不到资料「\(ref)」")
        default:
            throw ResolveFailure(message: "资料「\(ref)」重名，请改用 UUID：\(matches.map(\.id.rawValue.uuidString).joined(separator: ", "))")
        }
    }

    private static func ambientID(_ ref: String, in project: StoryProject) throws -> AmbientID {
        if let id = UUID(uuidString: ref), project.ambientLine(AmbientID(rawValue: id)) != nil {
            return AmbientID(rawValue: id)
        }
        let matches = project.ambientLines.filter { $0.text == ref }
        switch matches.count {
        case 1: return matches[0].id
        case 0: throw ResolveFailure(message: "找不到旁白「\(ref)」")
        default:
            throw ResolveFailure(message: "旁白原文「\(ref)」有多条，请改用 UUID：\(matches.map(\.id.rawValue.uuidString).joined(separator: ", "))")
        }
    }

    private static func threadID(_ ref: String, in project: StoryProject) throws -> ThreadID {
        if let id = UUID(uuidString: ref), project.threads.contains(where: { $0.id == ThreadID(rawValue: id) }) {
            return ThreadID(rawValue: id)
        }
        let matches = project.threads.filter { $0.name == ref }
        switch matches.count {
        case 1: return matches[0].id
        case 0: throw ResolveFailure(message: "找不到线索「\(ref)」")
        default:
            throw ResolveFailure(message: "线索「\(ref)」重名，请改用 UUID：\(matches.map(\.id.rawValue.uuidString).joined(separator: ", "))")
        }
    }

    private static func categoryID(_ ref: String, in project: StoryProject) throws -> CategoryID {
        if let id = UUID(uuidString: ref), project.category(CategoryID(rawValue: id)) != nil {
            return CategoryID(rawValue: id)
        }
        let matches = project.libraryCategories.filter { $0.name == ref }
        switch matches.count {
        case 1: return matches[0].id
        case 0: throw ResolveFailure(message: "找不到分类「\(ref)」")
        default:
            throw ResolveFailure(message: "分类「\(ref)」重名，请改用 UUID：\(matches.map(\.id.rawValue.uuidString).joined(separator: ", "))")
        }
    }

    private static func categoryID(_ ref: String, kind: LibraryKind, in project: StoryProject) throws -> CategoryID {
        if let id = UUID(uuidString: ref),
           let category = project.category(CategoryID(rawValue: id)),
           category.kind == kind {
            return category.id
        }
        let matches = project.libraryCategories.filter { $0.kind == kind && $0.name == ref }
        switch matches.count {
        case 1: return matches[0].id
        case 0: throw ResolveFailure(message: "找不到分类「\(ref)」")
        default: throw ResolveFailure(message: "分类「\(ref)」重名，请改用 UUID")
        }
    }

    private static func recipeID(_ ref: String, in project: StoryProject) throws -> RecipeID {
        guard let uuid = UUID(uuidString: ref), project.recipe(RecipeID(rawValue: uuid)) != nil else {
            throw ResolveFailure(message: "找不到配方「\(ref)」，请用 UUID")
        }
        return RecipeID(rawValue: uuid)
    }

    private static func recipeRefs(
        _ drafts: [RecipeRefDraft],
        kind: LibraryKind,
        in project: StoryProject
    ) throws -> [RecipeRef] {
        try drafts.map { try recipeRef($0, kind: kind, in: project) }
    }

    private static func recipeRef(
        _ draft: RecipeRefDraft,
        kind: LibraryKind,
        in project: StoryProject
    ) throws -> RecipeRef {
        switch draft.refKind {
        case .entry:
            if let id = UUID(uuidString: draft.name),
               let entry = project.libraryEntry(LibraryID(rawValue: id)),
               entry.kind == kind {
                return RecipeRef(entryID: entry.id, count: draft.count)
            }
            let matches = project.library.filter { $0.kind == kind && $0.name == draft.name }
            switch matches.count {
            case 1: return RecipeRef(entryID: matches[0].id, count: draft.count)
            case 0: throw ResolveFailure(message: "找不到\(CoreText.text(kind.displayName))「\(draft.name)」")
            default: throw ResolveFailure(message: "条目「\(draft.name)」重名，请改用 UUID")
            }
        case .category:
            if let id = UUID(uuidString: draft.name),
               let category = project.category(CategoryID(rawValue: id)),
               category.kind == kind {
                return RecipeRef(categoryID: category.id, count: draft.count)
            }
            let matches = project.libraryCategories.filter { $0.kind == kind && $0.name == draft.name }
            switch matches.count {
            case 1: return RecipeRef(categoryID: matches[0].id, count: draft.count)
            case 0: throw ResolveFailure(message: "找不到分类「\(draft.name)」")
            default: throw ResolveFailure(message: "分类「\(draft.name)」重名，请改用 UUID")
            }
        }
    }

    private static func settingID(_ ref: String, in project: StoryProject) throws -> SettingID {
        if let id = UUID(uuidString: ref), let value = project.settings.first(where: { $0.id == SettingID(rawValue: id) }) {
            return value.id
        }
        let matches = project.settings.filter { $0.title == ref }
        switch matches.count {
        case 1: return matches[0].id
        case 0: throw ResolveFailure(message: "找不到事实设定「\(ref)」")
        default: throw ResolveFailure(message: "事实设定「\(ref)」重名，请改用 UUID")
        }
    }
}
