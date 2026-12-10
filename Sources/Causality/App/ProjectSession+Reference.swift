import Foundation
import CausalityCore

// MARK: - 资料库与旁白

extension ProjectSession {
    var libraryEntries: [LibraryEntry] {
        (project?.library ?? []).sorted(by: Self.libraryOrder)
    }

    var ambientLines: [AmbientLine] {
        (project?.ambientLines ?? []).sorted { lhs, rhs in
            if lhs.nodeID.rawValue.uuidString != rhs.nodeID.rawValue.uuidString {
                return lhs.nodeID.rawValue.uuidString < rhs.nodeID.rawValue.uuidString
            }
            if lhs.weight != rhs.weight { return lhs.weight > rhs.weight }
            return lhs.createdAt < rhs.createdAt
        }
    }

    var focusedLibraryEntry: LibraryEntry? {
        guard let id = focusedLibraryEntryID else { return nil }
        return project?.libraryEntry(id)
    }

    func libraryEntries(of kind: LibraryKind) -> [LibraryEntry] {
        libraryEntries.filter { $0.kind == kind }
    }

    var libraryCategories: [LibraryCategory] {
        (project?.libraryCategories ?? []).sorted { lhs, rhs in
            if lhs.kind != rhs.kind {
                return LibraryKind.allCases.firstIndex(of: lhs.kind)! < LibraryKind.allCases.firstIndex(of: rhs.kind)!
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    func libraryCategories(of kind: LibraryKind) -> [LibraryCategory] {
        libraryCategories.filter { $0.kind == kind }
    }

    var libraryRecipes: [LibraryRecipe] {
        (project?.libraryRecipes ?? []).sorted { lhs, rhs in
            if lhs.kind != rhs.kind {
                return LibraryKind.allCases.firstIndex(of: lhs.kind)! < LibraryKind.allCases.firstIndex(of: rhs.kind)!
            }
            return lhs.createdAt < rhs.createdAt
        }
    }

    func libraryRecipes(of kind: LibraryKind) -> [LibraryRecipe] {
        libraryRecipes.filter { $0.kind == kind }
    }

    /// 这条资料参与的配方（当材料或当产物都算）。
    func libraryRecipes(involving entryID: LibraryID) -> [LibraryRecipe] {
        libraryRecipes.filter { $0.references(entryID: entryID) }
    }

    func categoryName(_ id: CategoryID) -> String {
        project?.category(id)?.name ?? InterfaceLanguage.label("未分类")
    }

    func recipeRefName(_ ref: RecipeRef, in project: StoryProject? = nil) -> String {
        switch ref.kind {
        case .entry:
            return project?.libraryEntry(LibraryID(rawValue: ref.id))?.name
                ?? self.project?.libraryEntry(LibraryID(rawValue: ref.id))?.name
                ?? InterfaceLanguage.label("已删除的条目")
        case .category:
            return project?.category(CategoryID(rawValue: ref.id))?.name
                ?? self.project?.category(CategoryID(rawValue: ref.id))?.name
                ?? InterfaceLanguage.label("已删除的分类")
        }
    }

    /// 某个人物身上挂着的资料。人物编辑栏与人物脉络用它。
    func libraryEntries(ownedBy characterID: CharacterID) -> [LibraryEntry] {
        libraryEntries.filter { $0.ownerCharacterIDs.contains(characterID) }
    }

    func ambientLines(at nodeID: NodeID) -> [AmbientLine] {
        AmbientResolver.lines(at: nodeID, in: project ?? .empty())
    }

    // MARK: 打开与关闭

    func openLibrary(scope: LibraryScope? = nil, focus: LibraryID? = nil) {
        guard let project else { return }
        isWriting = false
        isAuditing = false
        isSynopsizing = false
        isThreading = false
        isPlaying = false
        isBrowsingLibrary = true
        if let focus, let entry = project.libraryEntry(focus) {
            focusedLibraryEntryID = focus
            libraryKind = entry.kind
            libraryScope = .kind(entry.kind)
            return
        }
        focusedLibraryEntryID = nil
        if let scope {
            libraryScope = scope
            switch scope {
            case let .kind(kind):
                libraryKind = kind
            case let .category(id):
                if let category = project.category(id) { libraryKind = category.kind }
            }
        } else {
            libraryScope = .kind(libraryKind)
        }
    }

    func closeLibrary() {
        isBrowsingLibrary = false
    }

    // MARK: 资料

    @discardableResult
    func addLibraryEntry(
        kind: LibraryKind,
        name: String = "",
        ownerCharacterID: CharacterID? = nil
    ) -> LibraryID? {
        guard let project else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // 属性与技能长在人物身上：没指定就挂主人公，其次挂第一位人物。
        var owners: [CharacterID] = []
        if kind.requiresCharacter {
            if let ownerCharacterID {
                owners = [ownerCharacterID]
            } else if let fallback = project.protagonist?.id ?? project.characters.first?.id {
                owners = [fallback]
            }
        }
        let entry = LibraryEntry(
            kind: kind,
            name: trimmed.isEmpty ? InterfaceLanguage.label(kind.displayName) : trimmed,
            ownerCharacterIDs: owners
        )
        apply(ProjectMutations.appendLibraryEntry(entry, to: project), name: "新建资料")
        focusedLibraryEntryID = entry.id
        return entry.id
    }

    func updateLibraryEntry(
        _ id: LibraryID,
        coalescingKey: String? = nil,
        _ body: @escaping (inout LibraryEntry) -> Void
    ) {
        guard let project else { return }
        apply(
            ProjectMutations.updateLibraryEntry(id, in: project, body),
            name: "修改资料",
            coalescingKey: coalescingKey
        )
    }

    func deleteLibraryEntry(_ id: LibraryID) {
        guard let project else { return }
        apply(ProjectMutations.deleteLibraryEntry(id, in: project), name: "删除资料")
        if focusedLibraryEntryID == id {
            focusedLibraryEntryID = libraryEntries.first { $0.id != id }?.id
        }
    }

    func toggleLibraryOwner(_ characterID: CharacterID, entryID: LibraryID) {
        guard let project, let entry = project.libraryEntry(entryID) else { return }
        let owns = entry.ownerCharacterIDs.contains(characterID)
        // 属性与技能的最后一个持有人摘不掉；人物若被删，条目会跟着人物走。
        if owns, entry.kind.requiresCharacter, entry.ownerCharacterIDs == [characterID] { return }
        apply(
            owns
                ? ProjectMutations.removeLibraryOwner(characterID, from: entryID, in: project)
                : ProjectMutations.addLibraryOwner(characterID, to: entryID, in: project),
            name: owns ? "摘下持有人" : "添加持有人"
        )
    }

    func toggleLibraryScene(_ nodeID: NodeID, entryID: LibraryID) {
        guard let project, let entry = project.libraryEntry(entryID), entry.kind == .item else { return }
        let attached = entry.attachedNodeIDs.contains(nodeID)
        apply(
            attached
                ? ProjectMutations.detachLibraryEntry(entryID, from: nodeID, in: project)
                : ProjectMutations.attachLibraryEntry(entryID, to: nodeID, in: project),
            name: attached ? "取消场景挂载" : "挂到场景"
        )
    }

    /// 数值增减：最低 0，有上限时不超过上限。
    func adjustLibraryValue(_ id: LibraryID, by delta: Double) {
        guard let project else { return }
        apply(
            ProjectMutations.adjustLibraryValue(id, by: delta, in: project),
            name: "调整数值",
            coalescingKey: "library:\(id):value"
        )
    }

    func setProtagonist(_ id: CharacterID) {
        guard let project else { return }
        apply(ProjectMutations.setProtagonist(id, in: project), name: "设为主人公")
    }

    // MARK: 分类与配方

    @discardableResult
    func addLibraryCategory(kind: LibraryKind, name: String = "") -> CategoryID? {
        guard let project else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let category = LibraryCategory(
            kind: kind,
            name: trimmed.isEmpty ? InterfaceLanguage.label("新分类") : trimmed
        )
        apply(ProjectMutations.appendCategory(category, to: project), name: "新建分类")
        return category.id
    }

    func updateLibraryCategory(
        _ id: CategoryID,
        coalescingKey: String? = nil,
        _ body: @escaping (inout LibraryCategory) -> Void
    ) {
        guard let project else { return }
        apply(
            ProjectMutations.updateCategory(id, in: project, body),
            name: "修改分类",
            coalescingKey: coalescingKey
        )
    }

    func deleteLibraryCategory(_ id: CategoryID) {
        guard let project else { return }
        apply(ProjectMutations.deleteCategory(id, in: project), name: "删除分类")
    }

    @discardableResult
    func addLibraryRecipe(
        kind: LibraryKind,
        inputs: [RecipeRef],
        output: RecipeRef,
        note: String = ""
    ) -> RecipeID? {
        guard let project else { return nil }
        let recipe = LibraryRecipe(kind: kind, inputs: inputs, output: output, note: note)
        apply(ProjectMutations.appendRecipe(recipe, to: project), name: "新建关系")
        return recipe.id
    }

    func updateLibraryRecipe(
        _ id: RecipeID,
        coalescingKey: String? = nil,
        _ body: @escaping (inout LibraryRecipe) -> Void
    ) {
        guard let project else { return }
        apply(
            ProjectMutations.updateRecipe(id, in: project, body),
            name: "修改关系",
            coalescingKey: coalescingKey
        )
    }

    func deleteLibraryRecipe(_ id: RecipeID) {
        guard let project else { return }
        apply(ProjectMutations.deleteRecipe(id, in: project), name: "删除关系")
    }

    // MARK: 旁白

    @discardableResult
    func addAmbientLine(
        to nodeID: NodeID,
        kind: AmbientKind = .narration,
        speakerCharacterID: CharacterID? = nil,
        speakerName: String = "",
        text: String = ""
    ) -> AmbientID? {
        guard let project else { return nil }
        let line = AmbientLine(
            nodeID: nodeID,
            kind: kind,
            speakerCharacterID: speakerCharacterID,
            speakerName: speakerName,
            text: text
        )
        apply(ProjectMutations.appendAmbientLine(line, to: project), name: "新建旁白")
        return line.id
    }

    func updateAmbientLine(
        _ id: AmbientID,
        coalescingKey: String? = nil,
        _ body: @escaping (inout AmbientLine) -> Void
    ) {
        guard let project else { return }
        apply(
            ProjectMutations.updateAmbientLine(id, in: project, body),
            name: "修改旁白",
            coalescingKey: coalescingKey
        )
    }

    func deleteAmbientLine(_ id: AmbientID) {
        guard let project else { return }
        apply(ProjectMutations.deleteAmbientLine(id, in: project), name: "删除旁白")
    }

    func addAmbientCondition(_ condition: AmbientCondition, to lineID: AmbientID) {
        guard let project else { return }
        apply(ProjectMutations.addAmbientCondition(condition, to: lineID, in: project), name: "添加旁白条件")
    }

    func updateAmbientCondition(
        _ conditionID: UUID,
        on lineID: AmbientID,
        coalescingKey: String? = nil,
        _ body: @escaping (inout AmbientCondition) -> Void
    ) {
        guard let project else { return }
        apply(
            ProjectMutations.updateAmbientCondition(conditionID, on: lineID, in: project, body),
            name: "修改旁白条件",
            coalescingKey: coalescingKey
        )
    }

    func removeAmbientCondition(_ conditionID: UUID, from lineID: AmbientID) {
        guard let project else { return }
        apply(
            ProjectMutations.removeAmbientCondition(conditionID, from: lineID, in: project),
            name: "删除旁白条件"
        )
    }

    private static func libraryOrder(_ lhs: LibraryEntry, _ rhs: LibraryEntry) -> Bool {
        if lhs.kind != rhs.kind {
            return LibraryKind.allCases.firstIndex(of: lhs.kind)! < LibraryKind.allCases.firstIndex(of: rhs.kind)!
        }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }
}
