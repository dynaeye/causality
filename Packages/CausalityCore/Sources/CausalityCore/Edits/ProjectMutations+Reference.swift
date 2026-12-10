import Foundation

/// 资料库（物品 / 技能 / 属性）与旁白卡的意图级操作。
extension ProjectMutations {
    // MARK: 资料

    public static func appendLibraryEntry(_ entry: LibraryEntry, to project: StoryProject) -> [EditOperation] {
        var value = entry
        value.normalize()
        return [.insertLibraryEntry(value, index: project.library.count)]
    }

    public static func updateLibraryEntry(
        _ id: LibraryID,
        in project: StoryProject,
        _ body: (inout LibraryEntry) -> Void
    ) -> [EditOperation] {
        guard let before = project.libraryEntry(id) else { return [] }
        var after = before
        body(&after)
        after.normalize()
        // 属性与技能一旦挂上人物，不能通过编辑把人整个摘掉；要换人可以，摘到 0 个不行。
        if before.kind.requiresCharacter, !before.ownerCharacterIDs.isEmpty, after.ownerCharacterIDs.isEmpty {
            return []
        }
        if after.kind != before.kind {
            after.categoryIDs = after.categoryIDs.filter { project.category($0)?.kind == after.kind }
        }
        guard after != before else { return [] }
        after.revision = before.revision + 1
        after.modifiedAt = Timestamp.now()
        return [.replaceLibraryEntry(before: before, after: after)]
    }

    /// 数值增减：最低 0，有上限时不超过上限。属性与技能在剧情里涨落都走这里。
    public static func adjustLibraryValue(
        _ id: LibraryID,
        by delta: Double,
        in project: StoryProject
    ) -> [EditOperation] {
        guard let entry = project.libraryEntry(id) else { return [] }
        var next = max(0, (entry.value ?? 0) + delta)
        if let maxValue = entry.maxValue { next = min(next, maxValue) }
        return updateLibraryEntry(id, in: project) { $0.value = next }
    }

    public static func deleteLibraryEntry(_ id: LibraryID, in project: StoryProject) -> [EditOperation] {
        guard let entry = project.libraryEntry(id),
              let index = project.library.firstIndex(where: { $0.id == id }) else { return [] }
        var operations: [EditOperation] = []
        // 引用这条资料的配方一起删，别留下缺材料的死配方。
        for (recipeIndex, recipe) in project.libraryRecipes.enumerated().reversed()
        where recipe.references(entryID: id) {
            operations.append(.deleteRecipe(recipe, index: recipeIndex))
        }
        operations.append(.deleteLibraryEntry(entry, index: index))
        return operations
    }

    // MARK: 分类

    public static func appendCategory(_ category: LibraryCategory, to project: StoryProject) -> [EditOperation] {
        [.insertCategory(category, index: project.libraryCategories.count)]
    }

    public static func updateCategory(
        _ id: CategoryID,
        in project: StoryProject,
        _ body: (inout LibraryCategory) -> Void
    ) -> [EditOperation] {
        guard let before = project.category(id) else { return [] }
        var after = before
        body(&after)
        guard after != before else { return [] }
        after.revision = before.revision + 1
        after.modifiedAt = Timestamp.now()
        return [.replaceCategory(before: before, after: after)]
    }

    public static func deleteCategory(_ id: CategoryID, in project: StoryProject) -> [EditOperation] {
        guard let category = project.category(id),
              let index = project.libraryCategories.firstIndex(where: { $0.id == id }) else { return [] }
        var operations: [EditOperation] = []
        for entry in project.library where entry.categoryIDs.contains(id) {
            var after = entry
            after.categoryIDs.removeAll { $0 == id }
            operations.append(.replaceLibraryEntry(before: entry, after: after))
        }
        for (recipeIndex, recipe) in project.libraryRecipes.enumerated().reversed()
        where recipe.references(categoryID: id) {
            operations.append(.deleteRecipe(recipe, index: recipeIndex))
        }
        operations.append(.deleteCategory(category, index: index))
        return operations
    }

    // MARK: 配方

    public static func appendRecipe(_ recipe: LibraryRecipe, to project: StoryProject) -> [EditOperation] {
        [.insertRecipe(recipe, index: project.libraryRecipes.count)]
    }

    public static func updateRecipe(
        _ id: RecipeID,
        in project: StoryProject,
        _ body: (inout LibraryRecipe) -> Void
    ) -> [EditOperation] {
        guard let before = project.recipe(id) else { return [] }
        var after = before
        body(&after)
        guard after != before else { return [] }
        after.revision = before.revision + 1
        after.modifiedAt = Timestamp.now()
        return [.replaceRecipe(before: before, after: after)]
    }

    public static func deleteRecipe(_ id: RecipeID, in project: StoryProject) -> [EditOperation] {
        guard let recipe = project.recipe(id),
              let index = project.libraryRecipes.firstIndex(where: { $0.id == id }) else { return [] }
        return [.deleteRecipe(recipe, index: index)]
    }

    /// 资料挂到场景上：只在资料这一侧记，场景不需要反向字段。
    public static func attachLibraryEntry(
        _ id: LibraryID,
        to nodeID: NodeID,
        in project: StoryProject
    ) -> [EditOperation] {
        guard project.node(nodeID) != nil,
              project.libraryEntry(id)?.kind == .item else { return [] }
        return updateLibraryEntry(id, in: project) { entry in
            if !entry.attachedNodeIDs.contains(nodeID) {
                entry.attachedNodeIDs.append(nodeID)
            }
        }
    }

    public static func detachLibraryEntry(
        _ id: LibraryID,
        from nodeID: NodeID,
        in project: StoryProject
    ) -> [EditOperation] {
        updateLibraryEntry(id, in: project) { entry in
            entry.attachedNodeIDs.removeAll { $0 == nodeID }
        }
    }

    public static func addLibraryOwner(
        _ characterID: CharacterID,
        to id: LibraryID,
        in project: StoryProject
    ) -> [EditOperation] {
        guard project.characters.contains(where: { $0.id == characterID }) else { return [] }
        return updateLibraryEntry(id, in: project) { entry in
            if !entry.ownerCharacterIDs.contains(characterID) {
                entry.ownerCharacterIDs.append(characterID)
            }
        }
    }

    public static func removeLibraryOwner(
        _ characterID: CharacterID,
        from id: LibraryID,
        in project: StoryProject
    ) -> [EditOperation] {
        guard let entry = project.libraryEntry(id) else { return [] }
        // 属性与技能不能丢：最后一个持有人摘不掉。物品随时可以换手。
        if entry.kind.requiresCharacter,
           entry.ownerCharacterIDs == [characterID] {
            return []
        }
        return updateLibraryEntry(id, in: project) { entry in
            entry.ownerCharacterIDs.removeAll { $0 == characterID }
        }
    }

    // MARK: 旁白

    public static func appendAmbientLine(_ line: AmbientLine, to project: StoryProject) -> [EditOperation] {
        [.insertAmbientLine(line, index: project.ambientLines.count)]
    }

    public static func updateAmbientLine(
        _ id: AmbientID,
        in project: StoryProject,
        _ body: (inout AmbientLine) -> Void
    ) -> [EditOperation] {
        guard let before = project.ambientLine(id) else { return [] }
        var after = before
        body(&after)
        guard after != before else { return [] }
        after.revision = before.revision + 1
        after.modifiedAt = Timestamp.now()
        return [.replaceAmbientLine(before: before, after: after)]
    }

    public static func deleteAmbientLine(_ id: AmbientID, in project: StoryProject) -> [EditOperation] {
        guard let line = project.ambientLine(id),
              let index = project.ambientLines.firstIndex(where: { $0.id == id }) else { return [] }
        return [.deleteAmbientLine(line, index: index)]
    }

    public static func addAmbientCondition(
        _ condition: AmbientCondition,
        to lineID: AmbientID,
        in project: StoryProject
    ) -> [EditOperation] {
        updateAmbientLine(lineID, in: project) { line in
            line.conditions.append(condition)
        }
    }

    public static func updateAmbientCondition(
        _ conditionID: UUID,
        on lineID: AmbientID,
        in project: StoryProject,
        _ body: (inout AmbientCondition) -> Void
    ) -> [EditOperation] {
        updateAmbientLine(lineID, in: project) { line in
            guard let index = line.conditions.firstIndex(where: { $0.id == conditionID }) else { return }
            body(&line.conditions[index])
        }
    }

    public static func removeAmbientCondition(
        _ conditionID: UUID,
        from lineID: AmbientID,
        in project: StoryProject
    ) -> [EditOperation] {
        updateAmbientLine(lineID, in: project) { line in
            line.conditions.removeAll { $0.id == conditionID }
        }
    }
}
