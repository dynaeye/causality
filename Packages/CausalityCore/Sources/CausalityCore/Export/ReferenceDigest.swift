import Foundation

/// 导出时共用的资料与旁白摘要。Markdown 与 PDF 读同一份，两种产物不会各说一套。
public enum ReferenceDigest {
    public struct Owner: Sendable, Equatable {
        public var name: String
        public var isProtagonist: Bool
    }

    public struct LibraryRow: Sendable, Equatable {
        public var kind: LibraryKind
        public var name: String
        public var summary: String
        public var detail: String
        public var tags: [String]
        public var categoryNames: [String]
        public var owners: [Owner]
        /// 属性与技能的当前值 / 上限。
        public var valueDescription: String?
        public var sceneNames: [String]

        public var ownerNames: [String] { owners.map(\.name) }
    }

    public struct AmbientRow: Sendable, Equatable {
        public var kind: AmbientKind
        public var speaker: String
        /// 条件写成一行；无条件时为空。
        public var conditionText: String
        public var text: String
        public var isEnabled: Bool
    }

    /// 按物品 / 技能 / 属性分组。给了场景范围就只留这条路用得到的条目：
    /// 挂在路上的场景里，或者持有人在这条路上出场。
    public static func libraryGroups(
        project: StoryProject,
        allowedNodeIDs: Set<NodeID>? = nil,
        label: (String) -> String = { $0 }
    ) -> [(kind: LibraryKind, rows: [LibraryRow])] {
        let index = project.makeIndex()
        let sceneOrder = outlineOrder(of: project, index: index)
        let allowedCharacters: Set<CharacterID>? = allowedNodeIDs.map { ids in
            var found: Set<CharacterID> = []
            for id in ids {
                guard let node = index.nodeByID[id] else { continue }
                found.formUnion(node.characterIDs)
            }
            return found
        }

        return LibraryKind.allCases.map { kind in
            let rows = project.library
                .filter { $0.kind == kind }
                .filter { entry in
                    guard let allowedNodeIDs else { return true }
                    let sceneHit = !Set(entry.attachedNodeIDs).isDisjoint(with: allowedNodeIDs)
                    let ownerHit = allowedCharacters.map { !Set(entry.ownerCharacterIDs).isDisjoint(with: $0) } ?? false
                    return sceneHit || ownerHit
                }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map { entry in
                    LibraryRow(
                        kind: entry.kind,
                        name: entry.name,
                        summary: entry.summary,
                        detail: entry.detail,
                        tags: entry.tags,
                        categoryNames: entry.categoryIDs.compactMap { index.categoryByID[$0]?.name },
                        owners: entry.ownerCharacterIDs.compactMap { id -> Owner? in
                            guard let character = index.characterByID[id] else { return nil }
                            let name = character.isProtagonist
                                ? String(format: label("%@（主人公）"), character.name)
                                : character.name
                            return Owner(name: name, isProtagonist: character.isProtagonist)
                        },
                        valueDescription: entry.valueDescription,
                        sceneNames: entry.attachedNodeIDs
                            .filter { allowedNodeIDs?.contains($0) ?? true }
                            .sorted {
                                let left = sceneOrder[$0] ?? Int.max
                                let right = sceneOrder[$1] ?? Int.max
                                if left != right { return left < right }
                                return (index.nodeByID[$0]?.title ?? "") < (index.nodeByID[$1]?.title ?? "")
                            }
                            .compactMap { nodeID -> String? in
                                guard entry.kind == .item, let node = index.nodeByID[nodeID] else { return nil }
                                let chapter = node.chapterID.flatMap { index.chapterByID[$0]?.title } ?? ""
                                return chapter.isEmpty ? node.title : "\(chapter) · \(node.title)"
                            }
                    )
                }
            return (kind, rows)
        }
    }

    public struct RecipeRow: Sendable, Equatable {
        public var kind: LibraryKind
        public var inputs: [String]
        public var output: String
        public var note: String
        public var isEnabled: Bool
    }

    /// 按类别列配方，材料与产物都写成可读的名称。
    public static func recipeRows(
        project: StoryProject,
        label: (String) -> String = { $0 }
    ) -> [RecipeRow] {
        let index = project.makeIndex()
        return project.libraryRecipes.map { recipe in
            func name(_ ref: RecipeRef) -> String {
                switch ref.kind {
                case .entry:
                    return index.libraryByID[LibraryID(rawValue: ref.id)]?.name ?? label("已删除的条目")
                case .category:
                    return index.categoryByID[CategoryID(rawValue: ref.id)]?.name ?? label("已删除的分类")
                }
            }
            return RecipeRow(
                kind: recipe.kind,
                inputs: recipe.inputs.map {
                    $0.count > 1 ? "\(name($0)) ×\($0.count)" : name($0)
                },
                output: name(recipe.output),
                note: recipe.note,
                isEnabled: recipe.isEnabled
            )
        }
    }

    /// 某个场景上的旁白，按权重从高到低。停用的也留着，导出时明确标出。
    public static func ambientRows(
        at nodeID: NodeID,
        in project: StoryProject,
        separator: String = "、"
    ) -> [AmbientRow] {
        ambientRows(at: nodeID, in: project, index: project.makeIndex(), separator: separator)
    }

    /// 导出时按页反复取旁白，索引由调用方复用，别每场重建一次。
    public static func ambientRows(
        at nodeID: NodeID,
        in project: StoryProject,
        index: ProjectIndex,
        separator: String = "、"
    ) -> [AmbientRow] {
        index.ambient(at: nodeID).map { line in
            AmbientRow(
                kind: line.kind,
                speaker: speakerName(of: line, index: index),
                conditionText: conditionText(line.conditions, separator: separator),
                text: line.text,
                isEnabled: line.isEnabled
            )
        }
    }

    /// 场景在书里的先后：按章序与章内顺序。挂载顺序不等于阅读顺序，导出要按后者。
    private static func outlineOrder(of project: StoryProject, index: ProjectIndex) -> [NodeID: Int] {
        var order: [NodeID: Int] = [:]
        var counter = 0
        for chapter in project.chapters {
            for node in index.nodes(in: chapter.id) where order[node.id] == nil {
                order[node.id] = counter
                counter += 1
            }
        }
        return order
    }

    public static func speakerName(of line: AmbientLine, index: ProjectIndex) -> String {
        if !line.speakerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return line.speakerName
        }
        if let id = line.speakerCharacterID, let character = index.characterByID[id] {
            return character.name
        }
        return ""
    }

    /// 「天气 雨、情绪 低落」。空条件返回空串，调用方自己写「总是」。
    public static func conditionText(
        _ conditions: [AmbientCondition],
        separator: String = "、"
    ) -> String {
        conditions
            .filter { !$0.isAlways }
            .map { "\($0.dimension.displayName) \($0.value.trimmingCharacters(in: .whitespacesAndNewlines))" }
            .joined(separator: separator)
    }
}
