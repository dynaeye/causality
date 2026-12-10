import CausalityCore
import SwiftUI

/// 关系图：只画已经建立关系的资料。
///
/// 左侧侧栏是分类/条目的树状列表，这里只负责把选中范围的「材料 → 产物」
/// 摊成几棵节点树。没有关系的条目不会出现，避免整库铺开。
struct LibraryGraphView: View {
    @Environment(\.theme) private var theme
    @Bindable var session: ProjectSession
    let scope: LibraryScope
    var onSelectEntry: (LibraryID) -> Void
    var onSelectCategory: (CategoryID) -> Void
    var onShowOverview: () -> Void

    private enum NodeKey: Hashable {
        case entry(LibraryID)
        case category(CategoryID)
    }

    private struct Node {
        let key: NodeKey
        let title: String
        let subtitle: String
        let caption: String
        let icon: String
    }

    private struct Tree {
        let root: Node
        let children: [Node]
    }

    private struct Frame {
        let node: Node
        let rect: CGRect
    }

    private struct Edge {
        let from: CGRect
        let to: CGRect
    }

    private struct Layout {
        let frames: [Frame]
        let edges: [Edge]
        let size: CGSize
    }

    var body: some View {
        let trees = relationTrees()
        VStack(alignment: .leading, spacing: 0) {
            header(trees: trees)
            if trees.isEmpty {
                ContentUnavailableView(
                    "还没有关系",
                    systemImage: "arrow.triangle.merge",
                    description: Text("先在条目详情或「新建关系」里把材料与产物连起来；没有关系的条目不会出现在这里。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                graph(trees: trees)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func header(trees: [Tree]) -> some View {
        HStack(spacing: 8) {
            Text("关系图")
                .font(theme.fontCardTitle)
            Text(rootTitle)
                .font(theme.fontMin)
                .foregroundStyle(theme.textTertiary)
                .lineLimit(1)
            if !trees.isEmpty {
                Text(String(format: InterfaceLanguage.label("%lld 组关系"), trees.count))
                    .font(theme.fontMin)
                    .foregroundStyle(theme.textTertiary)
            }
            Spacer()
            if session.focusedLibraryEntry != nil {
                Button("返回列表") { onShowOverview() }
                    .buttonStyle(.link)
                    .font(theme.fontMin)
            }
            Text("只画已建立关系的资料")
                .font(theme.fontMin)
                .foregroundStyle(theme.textTertiary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(theme.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.border).frame(height: 1)
        }
    }

    private func graph(trees: [Tree]) -> some View {
        let layout = makeLayout(trees)
        return ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for edge in layout.edges {
                        drawConnector(edge, in: &context)
                    }
                }
                .frame(width: layout.size.width, height: layout.size.height)

                ForEach(Array(layout.frames.enumerated()), id: \.offset) { _, frame in
                    nodeView(frame.node)
                        .frame(width: frame.rect.width, height: frame.rect.height)
                        .position(x: frame.rect.midX, y: frame.rect.midY)
                }
            }
            .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        }
        .overlay(alignment: .bottomLeading) {
            Text("方框 = 资料或分类　连线 = 已建立的关系　点节点可以把图移到它")
                .font(theme.fontMin)
                .foregroundStyle(theme.textTertiary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(theme.surface.opacity(0.92), in: RoundedRectangle(cornerRadius: 8))
                .padding(12)
                .allowsHitTesting(false)
        }
    }

    // MARK: 数据

    private var rootTitle: String {
        if let entry = session.focusedLibraryEntry {
            return entry.name
        }
        if case let .category(id) = scope, let category = session.project?.category(id) {
            return category.name
        }
        if case let .kind(kind) = scope {
            return InterfaceLanguage.label(kind.displayName)
        }
        return InterfaceLanguage.label("资料")
    }

    private func relationTrees() -> [Tree] {
        if let entry = session.focusedLibraryEntry {
            let recipes = session.libraryRecipes(of: entry.kind).filter { $0.references(entryID: entry.id) }
            let root = node(for: .entry(entry.id), caption: InterfaceLanguage.label(entry.kind.displayName))
            guard let root else { return [] }
            let children = relatedNodes(root: root.key, recipes: recipes, includeRole: true)
            return children.isEmpty ? [] : [Tree(root: root, children: children)]
        }

        if case let .category(id) = scope,
           let category = session.project?.category(id) {
            let recipes = session.libraryRecipes(of: category.kind).filter { $0.references(categoryID: id) }
            guard let root = node(for: .category(id), caption: InterfaceLanguage.label("分类")) else { return [] }
            let children = relatedNodes(root: root.key, recipes: recipes, includeRole: true)
            return children.isEmpty ? [] : [Tree(root: root, children: children)]
        }

        guard case let .kind(kind) = scope else { return [] }
        var groups: [NodeKey: [LibraryRecipe]] = [:]
        for recipe in session.libraryRecipes(of: kind) {
            guard let key = key(for: recipe.output) else { continue }
            groups[key, default: []].append(recipe)
        }
        return groups.keys
            .compactMap { key -> Tree? in
                guard let root = node(for: key, caption: InterfaceLanguage.label(kind.displayName)) else { return nil }
                let recipes = groups[key] ?? []
                let children = relatedNodes(root: key, recipes: recipes, includeRole: false)
                return children.isEmpty ? nil : Tree(root: root, children: children)
            }
            .sorted { $0.root.title.localizedStandardCompare($1.root.title) == .orderedAscending }
    }

    /// 只取与根直接相连的一层：材料与产物，不递归，避免整库铺开。
    private func relatedNodes(root: NodeKey, recipes: [LibraryRecipe], includeRole: Bool) -> [Node] {
        var result: [Node] = []
        var seen: Set<NodeKey> = [root]
        func add(_ ref: RecipeRef, role: String) {
            guard let key = key(for: ref), !seen.contains(key) else { return }
            guard let node = node(for: key, caption: includeRole ? role : InterfaceLanguage.label("材料")) else { return }
            seen.insert(key)
            result.append(node)
        }
        for recipe in recipes {
            if key(for: recipe.output) == root {
                for input in recipe.inputs {
                    add(input, role: InterfaceLanguage.label("材料"))
                }
            } else {
                add(recipe.output, role: InterfaceLanguage.label("产物"))
                for input in recipe.inputs where key(for: input) != root {
                    add(input, role: InterfaceLanguage.label("材料"))
                }
            }
        }
        return result
    }

    private func key(for ref: RecipeRef) -> NodeKey? {
        switch ref.kind {
        case .entry:
            let id = LibraryID(rawValue: ref.id)
            return session.project?.libraryEntry(id) == nil ? nil : .entry(id)
        case .category:
            let id = CategoryID(rawValue: ref.id)
            return session.project?.category(id) == nil ? nil : .category(id)
        }
    }

    private func node(for key: NodeKey, caption: String) -> Node? {
        switch key {
        case let .entry(id):
            guard let entry = session.project?.libraryEntry(id) else { return nil }
            return Node(
                key: key,
                title: entry.name.isEmpty ? InterfaceLanguage.label("未命名条目") : entry.name,
                subtitle: entry.summary,
                caption: caption,
                icon: entry.kind.symbolName
            )
        case let .category(id):
            guard let category = session.project?.category(id) else { return nil }
            return Node(
                key: key,
                title: category.name,
                subtitle: category.summary,
                caption: caption,
                icon: "folder"
            )
        }
    }

    // MARK: 布局

    private func makeLayout(_ trees: [Tree]) -> Layout {
        let nodeWidth: CGFloat = 150
        let nodeHeight: CGFloat = 52
        let hGap: CGFloat = 24
        let vGap: CGFloat = 44
        let treeGap: CGFloat = 42
        let padding: CGFloat = 32

        var frames: [Frame] = []
        var edges: [Edge] = []
        var y: CGFloat = padding
        var contentWidth: CGFloat = 0

        for tree in trees {
            let childCount = tree.children.count
            let childrenWidth = childCount > 0
                ? CGFloat(childCount) * nodeWidth + CGFloat(childCount - 1) * hGap
                : 0
            let treeWidth = max(nodeWidth, childrenWidth)
            let rootRect = CGRect(
                x: (treeWidth - nodeWidth) / 2,
                y: y,
                width: nodeWidth,
                height: nodeHeight
            )
            frames.append(Frame(node: tree.root, rect: rootRect))

            if childCount > 0 {
                let startX = (treeWidth - childrenWidth) / 2
                for (index, child) in tree.children.enumerated() {
                    let rect = CGRect(
                        x: startX + CGFloat(index) * (nodeWidth + hGap),
                        y: y + nodeHeight + vGap,
                        width: nodeWidth,
                        height: nodeHeight
                    )
                    frames.append(Frame(node: child, rect: rect))
                    edges.append(Edge(from: rootRect, to: rect))
                }
                y += nodeHeight + vGap + nodeHeight + treeGap
            } else {
                y += nodeHeight + treeGap
            }
            contentWidth = max(contentWidth, treeWidth)
        }

        return Layout(
            frames: frames,
            edges: edges,
            size: CGSize(
                width: max(contentWidth + padding * 2, 560),
                height: max(y + padding, 380)
            )
        )
    }

    private func drawConnector(_ edge: Edge, in context: inout GraphicsContext) {
        let start = CGPoint(x: edge.from.midX, y: edge.from.maxY)
        let end = CGPoint(x: edge.to.midX, y: edge.to.minY)
        let midY = start.y + (end.y - start.y) / 2
        var path = Path()
        path.move(to: start)
        path.addLine(to: CGPoint(x: start.x, y: midY))
        path.addLine(to: CGPoint(x: end.x, y: midY))
        path.addLine(to: end)
        context.stroke(
            path,
            with: .color(theme.accent.opacity(0.55)),
            style: StrokeStyle(lineWidth: 1.6, lineJoin: .round)
        )
        var arrow = Path()
        arrow.move(to: CGPoint(x: end.x - 4, y: end.y - 7))
        arrow.addLine(to: end)
        arrow.addLine(to: CGPoint(x: end.x + 4, y: end.y - 7))
        context.stroke(arrow, with: .color(theme.accent.opacity(0.75)), lineWidth: 1.6)
    }

    @ViewBuilder
    private func nodeView(_ node: Node) -> some View {
        Button {
            switch node.key {
            case let .entry(id):
                onSelectEntry(id)
            case let .category(id):
                onSelectCategory(id)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Image(systemName: node.icon)
                        .font(.system(size: 10))
                        .foregroundStyle(theme.textTertiary)
                    Text(verbatim: node.title)
                        .font(theme.fontBodyMedium)
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 4) {
                    Text(verbatim: node.caption)
                        .foregroundStyle(theme.textTertiary)
                    if !node.subtitle.isEmpty {
                        Text(verbatim: node.subtitle)
                            .lineLimit(1)
                    }
                }
                .font(.system(size: 10))
                .foregroundStyle(theme.textTertiary)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9).strokeBorder(theme.border, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
