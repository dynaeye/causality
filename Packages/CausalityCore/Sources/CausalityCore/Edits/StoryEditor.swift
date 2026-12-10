import Foundation
import Observation

/// 一次可撤销的修改。
public struct UndoEntry: Sendable, Equatable {
    public let name: String
    public let forward: [EditOperation]
    public let backward: [EditOperation]
    public let time: Date
    public let coalescingKey: String?
    /// 撤销时一并还原项目头的时间与版本号，保证“撤销后与原稿逐字段一致”。
    /// 这笔修改来自哪份 AI 提案。撤销时要把提案放回可采纳状态。
    public let proposalID: UUID?
    public let proposalItemIDs: Set<String>
    public let revisionBefore: Int
    public let revisionAfter: Int
    public let modifiedAtBefore: Date
    public let modifiedAtAfter: Date
}

/// 唯一编辑入口。所有修改经这里提交，因此撤销、保存与 AI 采纳共用同一条路径。
@MainActor
@Observable
public final class StoryEditor {
    public private(set) var project: StoryProject

    /// 每份提案已经落地了哪几项，按组采纳时靠它防重复。
    @ObservationIgnored private var adoptedProposalItems: [UUID: Set<String>] = [:]
    @ObservationIgnored private var undoEntries: [UndoEntry] = []
    @ObservationIgnored private var redoEntries: [UndoEntry] = []
    @ObservationIgnored private let coalescingWindow: TimeInterval

    public init(project: StoryProject, coalescingWindow: TimeInterval = 1.5) {
        self.project = project
        self.coalescingWindow = coalescingWindow
    }

    public var canUndo: Bool { !undoEntries.isEmpty }
    public var canRedo: Bool { !redoEntries.isEmpty }
    public var undoActionName: String? { undoEntries.last?.name }
    public var redoActionName: String? { redoEntries.last?.name }
    public var undoDepth: Int { undoEntries.count }

    /// 提交一组编辑。整组进出一致，失败时项目保持原样。
    public func apply(
        _ operations: [EditOperation],
        name: String,
        coalescingKey: String? = nil,
        proposalID: UUID? = nil,
        proposalItemIDs: Set<String> = []
    ) throws {
        guard !operations.isEmpty else { return }

        var working = project
        try ProjectEditing.apply(operations, to: &working)
        let backward = try ProjectEditing.inverse(of: operations, in: project)

        let revisionBefore = project.revision
        let modifiedAtBefore = project.modifiedAt
        let modifiedAtAfter = Timestamp.now()

        working.revision = revisionBefore + 1
        working.modifiedAt = modifiedAtAfter
        project = working

        let entry = UndoEntry(
            name: name,
            forward: operations,
            backward: backward,
            time: modifiedAtAfter,
            coalescingKey: coalescingKey,
            proposalID: proposalID,
            proposalItemIDs: proposalItemIDs,
            revisionBefore: revisionBefore,
            revisionAfter: working.revision,
            modifiedAtBefore: modifiedAtBefore,
            modifiedAtAfter: modifiedAtAfter
        )
        redoEntries.removeAll()
        push(entry)
    }

    @discardableResult
    public func undo() throws -> Bool {
        guard let entry = undoEntries.popLast() else { return false }
        try ProjectEditing.apply(entry.backward, to: &project)
        if let proposalID = entry.proposalID {
            adoptedProposalItems[proposalID]?.subtract(entry.proposalItemIDs)
            if adoptedProposalItems[proposalID]?.isEmpty == true {
                adoptedProposalItems.removeValue(forKey: proposalID)
            }
        }
        project.revision = entry.revisionBefore
        project.modifiedAt = entry.modifiedAtBefore
        redoEntries.append(entry)
        return true
    }

    @discardableResult
    public func redo() throws -> Bool {
        guard let entry = redoEntries.popLast() else { return false }
        try ProjectEditing.apply(entry.forward, to: &project)
        if let proposalID = entry.proposalID {
            adoptedProposalItems[proposalID, default: []].formUnion(entry.proposalItemIDs)
        }
        project.revision = entry.revisionAfter
        project.modifiedAt = entry.modifiedAtAfter
        undoEntries.append(entry)
        return true
    }

    /// 打开另一个版本（重新载入、或采纳 AI 提案后重置历史）。
    public func replaceProject(_ project: StoryProject, keepingHistory: Bool = false) {
        self.project = project
        if !keepingHistory {
            undoEntries.removeAll()
            redoEntries.removeAll()
            adoptedProposalItems.removeAll()
        }
    }

    /// 一组采纳作为一笔撤销。已存在的撤销栈保留。
    public func adopt(_ operations: [EditOperation], name: String) throws {
        try apply(operations, name: name)
    }

    /// 采纳一份校验过的提案：整份一次撤销；同一份提案的同一项只落地一次。
    ///
    /// 给 `itemIDs` 就只采纳这几项（按组采纳），没给的项下次还能采纳。
    @discardableResult
    public func adopt(_ validated: ValidatedProposal, itemIDs: [String]? = nil) throws -> Int {
        switch validated.status {
        case .ready:
            break
        case let .stale(base, current):
            throw ProposalApplyError.stale(base: base, current: current)
        case let .conflicted(titles):
            throw ProposalApplyError.conflicted(titles)
        }

        let already = adoptedProposalItems[validated.proposal.id] ?? []
        let remaining = validated.acceptedItems.filter { !already.contains($0.id) }
        let chosen: [ProposalItem]
        if let itemIDs {
            let wanted = Set(itemIDs)
            chosen = remaining.filter { wanted.contains($0.id) }
        } else {
            chosen = remaining
        }
        guard !chosen.isEmpty else { throw ProposalApplyError.duplicate(validated.proposal.id) }

        var working = project
        let operations = try chosen.flatMap { item in
            let planned = try item.action == .addNode ? item.insertionOperations(in: working) : item.operations
            return try planned.map { operation in
                let rebased = try operation.forProposal(in: working, title: item.title)
                try rebased.apply(to: &working)
                return rebased
            }
        }
        guard !operations.isEmpty else { throw ProposalApplyError.empty }
        let name = chosen.count == remaining.count ? "采纳 AI 提案" : "采纳 AI 提案（\(chosen.count) 项）"
        let itemIDs = Set(chosen.map(\.id))
        try apply(operations, name: name, proposalID: validated.proposal.id, proposalItemIDs: itemIDs)
        adoptedProposalItems[validated.proposal.id, default: []].formUnion(itemIDs)
        return chosen.count
    }

    public func hasAdopted(_ proposalID: UUID) -> Bool {
        adoptedProposalItems[proposalID] != nil
    }

    /// 这份提案里已经落地的项，界面用来标「已采纳」。
    public func adoptedItems(of proposalID: UUID) -> Set<String> {
        adoptedProposalItems[proposalID] ?? []
    }

    private func push(_ entry: UndoEntry) {
        if let coalescingKey = entry.coalescingKey,
           var last = undoEntries.popLast(),
           last.coalescingKey == coalescingKey,
           entry.time.timeIntervalSince(last.time) <= coalescingWindow {
            last = UndoEntry(
                name: entry.name,
                forward: last.forward + entry.forward,
                backward: entry.backward + last.backward,
                time: entry.time,
                coalescingKey: coalescingKey,
                proposalID: last.proposalID,
                proposalItemIDs: last.proposalItemIDs,
                revisionBefore: last.revisionBefore,
                revisionAfter: entry.revisionAfter,
                modifiedAtBefore: last.modifiedAtBefore,
                modifiedAtAfter: entry.modifiedAtAfter
            )
            undoEntries.append(last)
        } else {
            undoEntries.append(entry)
        }
    }
}

private extension ProposalItem {
    /// 插卡预览中带着临时的追加和移动步骤，采纳时只需要按可用锚点插入一次。
    func insertionOperations(in project: StoryProject) throws -> [EditOperation] {
        guard case let .insertNode(node, _) = operations.first,
              let chapterID = node.chapterID, let chapter = project.chapter(chapterID),
              case let .replaceChapter(_, planned) = operations.last,
              let position = planned.order.firstIndex(of: node.id) else {
            throw ProposalApplyError.conflicted([title])
        }
        let preceding = planned.order[..<position].reversed()
            .lazy.compactMap { chapter.order.firstIndex(of: $0) }.first
        let following = planned.order.dropFirst(position + 1)
            .lazy.compactMap { chapter.order.firstIndex(of: $0) }.first
        let index = position == 0 ? 0 : preceding.map { $0 + 1 } ?? following ?? chapter.order.count
        var updated = chapter
        updated.order.insert(node.id, at: index)
        return [
            .insertNode(node, index: project.nodes.count),
            .replaceChapter(before: chapter, after: updated),
        ]
    }
}

private extension EditOperation {
    /// 审阅后作者仍可编辑。采纳时只提交提案修改的字段，重叠修改须重新审阅。
    func forProposal(in project: StoryProject, title: String) throws -> EditOperation {
        let conflict = ProposalApplyError.conflicted([title])
        switch self {
        case let .replaceNode(before, after):
            guard let current = project.node(before.id) else { throw conflict }
            var updated = current
            try merge(\.title, from: before, to: after, into: &updated, conflict: conflict)
            try merge(\.summary, from: before, to: after, into: &updated, conflict: conflict)
            try merge(\.body, from: before, to: after, into: &updated, conflict: conflict)
            try merge(\.kind, from: before, to: after, into: &updated, conflict: conflict)
            try merge(\.chapterID, from: before, to: after, into: &updated, conflict: conflict)
            try merge(\.settingIDs, from: before, to: after, into: &updated, conflict: conflict)
            updated.revision = current.revision + (after.revision - before.revision)
            if after.modifiedAt != before.modifiedAt || after.revision != before.revision {
                updated.modifiedAt = Timestamp.now()
            }
            return .replaceNode(before: current, after: updated)
        case let .replaceEdge(before, after):
            guard let current = project.edge(before.id) else { throw conflict }
            var updated = current
            try merge(\.label, from: before, to: after, into: &updated, conflict: conflict)
            try merge(\.condition, from: before, to: after, into: &updated, conflict: conflict)
            try merge(\.kind, from: before, to: after, into: &updated, conflict: conflict)
            return .replaceEdge(before: current, after: updated)
        case let .replaceSetting(before, after):
            guard let current = project.setting(before.id), current.isLocked == before.isLocked else { throw conflict }
            var updated = current
            try merge(\.title, from: before, to: after, into: &updated, conflict: conflict)
            try merge(\.text, from: before, to: after, into: &updated, conflict: conflict)
            try merge(\.attachedNodeIDs, from: before, to: after, into: &updated, conflict: conflict)
            return .replaceSetting(before: current, after: updated)
        case let .replaceChapter(before, after):
            guard let current = project.chapter(before.id), current.order == before.order else { throw conflict }
            var updated = current
            updated.order = after.order
            return .replaceChapter(before: current, after: updated)
        case let .replaceLibraryEntry(before, after):
            guard project.libraryEntry(before.id) == before else { throw conflict }
            return .replaceLibraryEntry(before: before, after: after)
        case let .replaceDiscussion(before, after):
            guard project.discussions.first(where: { $0.id == before.id }) == before else { throw conflict }
            return .replaceDiscussion(before: before, after: after)
        case let .deleteNode(node, _):
            guard let index = project.nodes.firstIndex(where: { $0.id == node.id }),
                  !project.edges.contains(where: { $0.from == node.id || $0.to == node.id }),
                  !project.ambientLines.contains(where: { $0.nodeID == node.id }),
                  !project.settings.contains(where: { $0.attachedNodeIDs.contains(node.id) }),
                  !project.library.contains(where: { $0.attachedNodeIDs.contains(node.id) }),
                  !project.discussions.contains(where: { $0.anchorNodeID == node.id }) else { throw conflict }
            let current = project.nodes[index]
            var reviewed = node
            reviewed.modifiedAt = current.modifiedAt
            guard reviewed == current else { throw conflict }
            return .deleteNode(current, index: index)
        case let .deleteEdge(edge, _):
            guard let index = project.edges.firstIndex(of: edge) else { throw conflict }
            return .deleteEdge(edge, index: index)
        case let .deleteSetting(setting, _):
            guard let index = project.settings.firstIndex(of: setting),
                  !project.nodes.contains(where: { $0.settingIDs.contains(setting.id) }) else { throw conflict }
            return .deleteSetting(setting, index: index)
        case let .deleteAmbientLine(line, _):
            guard let index = project.ambientLines.firstIndex(of: line) else { throw conflict }
            return .deleteAmbientLine(line, index: index)
        case let .insertNode(node, _):
            guard node.chapterID.map({ project.chapter($0) != nil }) ?? true,
                  node.characterIDs.allSatisfy({ id in project.characters.contains { $0.id == id } }),
                  node.placeIDs.allSatisfy({ id in project.places.contains { $0.id == id } }),
                  node.settingIDs.allSatisfy({ project.setting($0) != nil }) else { throw conflict }
            var inserted = node
            inserted.isEntry = node.isEntry && project.nodes.isEmpty
            return .insertNode(inserted, index: project.nodes.count)
        case let .insertEdge(edge, _):
            guard project.node(edge.from) != nil, project.node(edge.to) != nil else { throw conflict }
            return .insertEdge(edge, index: project.edges.count)
        case let .setCanvasPoint(id, before, _):
            guard project.canvas[id] == before else { throw conflict }
            return self
        default:
            return self
        }
    }

    func merge<Value, Field: Equatable>(
        _ keyPath: WritableKeyPath<Value, Field>,
        from before: Value,
        to after: Value,
        into current: inout Value,
        conflict: ProposalApplyError
    ) throws {
        guard before[keyPath: keyPath] != after[keyPath: keyPath] else { return }
        guard current[keyPath: keyPath] == before[keyPath: keyPath] else { throw conflict }
        current[keyPath: keyPath] = after[keyPath: keyPath]
    }
}
