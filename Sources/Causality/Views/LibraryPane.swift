import CausalityCore
import SwiftUI

/// 资料库：物品、技能、属性各成一类，左边列表、右边条目详情或分类关系图。
enum LibraryViewMode: String, CaseIterable, Identifiable {
    case list
    case graph

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .list: "条目"
        case .graph: "关系图"
        }
    }
}

struct LibraryRecipeSheetTarget: Identifiable {
    let id = UUID()
    let kind: LibraryKind
    let existing: LibraryRecipe?
    let output: RecipeRef?
    let input: RecipeRef?
}

/// 资料库：物品、技能、属性各成一类，左边列表、右边条目详情。
/// 条目挂人、挂场景，PDF 与 Markdown 导出都按这份归类。
struct LibraryPane: View {
    @Environment(\.theme) private var theme
    @Bindable var session: ProjectSession

    @State private var newTag = ""
    @State private var mode: LibraryViewMode = .list
    @State private var showingCategories = false
    @State private var recipeSheet: LibraryRecipeSheetTarget?

    /// 当前操作的类别：看条目时跟条目，看分类时跟分类，否则跟上次新建的类别。
    private var activeKind: LibraryKind {
        if let entry = session.focusedLibraryEntry { return entry.kind }
        if case let .category(id) = session.libraryScope,
           let category = session.project?.category(id) {
            return category.kind
        }
        return session.libraryKind
    }

    private var entries: [LibraryEntry] {
        switch session.libraryScope {
        case let .kind(kind):
            return session.libraryEntries(of: kind)
        case let .category(id):
            return session.libraryEntries.filter { $0.categoryIDs.contains(id) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(theme.border).frame(height: 1)
            if mode == .graph {
                LibraryGraphView(
                    session: session,
                    scope: session.libraryScope,
                    onSelectEntry: { id in
                        session.focusedLibraryEntryID = id
                    },
                    onSelectCategory: { id in
                        session.focusedLibraryEntryID = nil
                        session.libraryScope = .category(id)
                    },
                    onShowOverview: {
                        session.focusedLibraryEntryID = nil
                        session.libraryScope = .kind(activeKind)
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let entry = session.focusedLibraryEntry {
                editor(entry)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                browseView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(theme.background)
        .sheet(isPresented: $showingCategories) {
            LibraryCategorySheet(session: session, kind: activeKind)
        }
        .sheet(item: $recipeSheet) { target in
            LibraryRecipeSheet(
                session: session,
                kind: target.kind,
                existing: target.existing,
                presetOutput: target.output,
                presetInput: target.input
            )
        }
        .onAppear {
            syncKindToFocus()
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--library-graph") {
                mode = .graph
            }
            #endif
        }
        .onChange(of: session.focusedLibraryEntryID) { _, _ in
            syncKindToFocus()
            newTag = ""
        }
        .onChange(of: session.project?.libraryCategories.count) { _, _ in
            if case let .category(id) = session.libraryScope,
               session.project?.category(id) == nil {
                session.libraryScope = .kind(activeKind)
            }
        }
    }

    /// 从侧栏点进来时，列表跟着选中的条目换类别，左中右三处才不会各说一套。
    private func syncKindToFocus() {
        guard let entry = session.focusedLibraryEntry, entry.kind != session.libraryKind else { return }
        session.libraryKind = entry.kind
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("资料库")
                .font(theme.fontTitle)
            Text(String(format: InterfaceLanguage.label("%lld 条"), session.libraryEntries.count))
                .font(theme.fontMin)
                .foregroundStyle(theme.textTertiary)
            Picker("视图", selection: $mode) {
                ForEach(LibraryViewMode.allCases) { mode in
                    Text(LocalizedStringKey(mode.displayName)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 140)
            Spacer()
            Button {
                showingCategories = true
            } label: {
                Label("分类", systemImage: "folder")
            }
            .controlSize(.small)
            .help("管理分类：物品、技能、属性都可以建")
            Button {
                recipeSheet = LibraryRecipeSheetTarget(
                    kind: activeKind,
                    existing: nil,
                    output: nil,
                    input: nil
                )
            } label: {
                Label("新建关系", systemImage: "arrow.triangle.merge")
            }
            .controlSize(.small)
            .disabled(activeKind == .attribute)
            Menu {
                ForEach(LibraryKind.allCases, id: \.self) { kind in
                    Button(LocalizedStringKey(kind.displayName)) {
                        addEntry(kind: kind)
                    }
                }
            } label: {
                Label("新建条目", systemImage: "plus")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .controlSize(.small)
            Button {
                session.closeLibrary()
            } label: {
                Label("关闭", systemImage: "xmark")
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
        .background(theme.surface)
    }

    private func addEntry(kind: LibraryKind) {
        guard let id = session.addLibraryEntry(kind: kind) else { return }
        if case let .category(categoryID) = session.libraryScope,
           let category = session.project?.category(categoryID),
           category.kind == kind {
            session.updateLibraryEntry(id) { entry in
                if !entry.categoryIDs.contains(categoryID) {
                    entry.categoryIDs = [categoryID]
                }
            }
        }
    }

    @ViewBuilder
    private var browseView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                browseHeader
                switch session.libraryScope {
                case let .kind(kind):
                    categoryCards(kind)
                    entryCards(kind)
                case .category:
                    entryCards(activeKind)
                }
                if entries.isEmpty {
                    Text("这个范围里还没有条目。")
                        .font(theme.fontMin)
                        .foregroundStyle(theme.textTertiary)
                }
            }
            .padding(20)
            .frame(maxWidth: 980, alignment: .leading)
        }
    }

    @ViewBuilder
    private var browseHeader: some View {
        if case let .category(id) = session.libraryScope,
           let category = session.project?.category(id) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(verbatim: category.name)
                            .font(theme.fontTitle)
                        Text(LocalizedStringKey(category.kind.displayName))
                            .font(theme.fontMin)
                            .foregroundStyle(theme.textTertiary)
                    }
                    if !category.summary.isEmpty {
                        Text(category.summary)
                            .font(theme.fontMin)
                            .foregroundStyle(theme.textSecondary)
                    }
                    Text(String(format: InterfaceLanguage.label("%lld 条"), entries.count))
                        .font(theme.fontMin)
                        .foregroundStyle(theme.textTertiary)
                }
                Spacer()
                Button("编辑分类") { showingCategories = true }
                    .controlSize(.small)
                Button {
                    addEntry(kind: category.kind)
                } label: {
                    Label("新建条目", systemImage: "plus")
                }
                .controlSize(.small)
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(LocalizedStringKey(activeKind.displayName))
                    .font(theme.fontTitle)
                Text(String(format: InterfaceLanguage.label("%lld 条"), entries.count))
                    .font(theme.fontMin)
                    .foregroundStyle(theme.textTertiary)
                Spacer()
                Menu {
                    ForEach(LibraryKind.allCases, id: \.self) { kind in
                        Button(LocalizedStringKey(kind.displayName)) { addEntry(kind: kind) }
                    }
                } label: {
                    Label("新建条目", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .controlSize(.small)
            }
        }
    }

    private func categoryCards(_ kind: LibraryKind) -> some View {
        let categories = session.libraryCategories(of: kind)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("分类列表")
                    .font(theme.fontMinBold)
                    .foregroundStyle(theme.textSecondary)
                Spacer()
                Button("分类管理") { showingCategories = true }
                    .buttonStyle(.link)
                    .font(theme.fontMin)
            }
            if categories.isEmpty {
                Text("还没有分类。")
                    .font(theme.fontMin)
                    .foregroundStyle(theme.textTertiary)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 150), spacing: 10)],
                    alignment: .leading,
                    spacing: 10
                ) {
                    ForEach(categories) { category in
                        Button {
                            session.focusedLibraryEntryID = nil
                            session.libraryScope = .category(category.id)
                        } label: {
                            categoryCard(category)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func categoryCard(_ category: LibraryCategory) -> some View {
        let count = session.libraryEntries(of: category.kind).count { $0.categoryIDs.contains(category.id) }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "folder")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textTertiary)
                Text(verbatim: category.name)
                    .font(theme.fontBodyMedium)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(count)")
                    .font(theme.fontMin)
                    .foregroundStyle(theme.textTertiary)
            }
            if !category.summary.isEmpty {
                Text(verbatim: category.summary)
                    .font(theme.fontMin)
                    .foregroundStyle(theme.textTertiary)
                    .lineLimit(2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
        .background(theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9).strokeBorder(theme.border, lineWidth: 1)
        }
        .contentShape(Rectangle())
    }

    private func entryCards(_ kind: LibraryKind) -> some View {
        let list = session.libraryEntries(of: kind).filter { entry in
            if case let .category(id) = session.libraryScope {
                return entry.categoryIDs.contains(id)
            }
            return true
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(InterfaceLanguage.label(kind.displayName))列表")
                .font(theme.fontMinBold)
                .foregroundStyle(theme.textSecondary)
            if list.isEmpty {
                Text("还没有条目。")
                    .font(theme.fontMin)
                    .foregroundStyle(theme.textTertiary)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 200), spacing: 10)],
                    alignment: .leading,
                    spacing: 10
                ) {
                    ForEach(list) { entry in
                        Button {
                            session.focusedLibraryEntryID = entry.id
                        } label: {
                            entryCard(entry)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func entryCard(_ entry: LibraryEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: entry.kind.symbolName)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textTertiary)
                Text(verbatim: entry.name.isEmpty ? InterfaceLanguage.label("未命名条目") : entry.name)
                    .font(theme.fontBodyMedium)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let value = entry.valueDescription {
                    Text(verbatim: value)
                        .font(theme.fontMin)
                        .foregroundStyle(theme.textTertiary)
                }
            }
            let categories = entry.categoryIDs.compactMap { session.project?.category($0)?.name }
            if !categories.isEmpty {
                Text(verbatim: categories.joined(separator: " · "))
                    .font(.system(size: 10))
                    .foregroundStyle(theme.textTertiary)
                    .lineLimit(1)
            }
            if !entry.summary.isEmpty {
                Text(entry.summary)
                    .font(theme.fontMin)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(2)
            }
            if !entry.ownerCharacterIDs.isEmpty {
                Text(String(format: InterfaceLanguage.label("%lld 人持有"), entry.ownerCharacterIDs.count))
                    .font(.system(size: 10))
                    .foregroundStyle(theme.textTertiary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
        .background(theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9).strokeBorder(theme.border, lineWidth: 1)
        }
        .contentShape(Rectangle())
    }

    private func editor(_ entry: LibraryEntry) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Button {
                        session.focusedLibraryEntryID = nil
                        session.libraryScope = .kind(entry.kind)
                    } label: {
                        Label("返回列表", systemImage: "chevron.left")
                            .font(theme.fontMin)
                    }
                    .buttonStyle(.link)
                    Spacer()
                    Button(role: .destructive) {
                        session.deleteLibraryEntry(entry.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .help("删除这条资料")
                }

                HStack(spacing: 10) {
                    Picker("类别", selection: kindBinding(entry)) {
                        ForEach(LibraryKind.allCases, id: \.self) { kind in
                            Text(LocalizedStringKey(kind.displayName)).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                    Spacer()
                }

                field("名字") {
                    TextField("名字", text: stringBinding(entry, \.name, field: "name"))
                        .textFieldStyle(.roundedBorder)
                        .font(theme.fontBody)
                }
                field("一句话作用") {
                    TextField("一句话作用", text: stringBinding(entry, \.summary, field: "summary"))
                        .textFieldStyle(.roundedBorder)
                        .font(theme.fontMin)
                }
                field("详细说明") {
                    TextEditor(text: stringBinding(entry, \.detail, field: "detail"))
                        .font(theme.fontMin)
                        .frame(minHeight: 90, maxHeight: 200)
                        .padding(4)
                        .background(theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 6))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6).strokeBorder(theme.border, lineWidth: 1)
                        }
                }

                field("分类") {
                    let categories = session.libraryCategories(of: entry.kind)
                    if categories.isEmpty {
                        HStack(spacing: 6) {
                            Text("还没有分类。")
                                .font(theme.fontMin)
                                .foregroundStyle(theme.textTertiary)
                            Button("管理分类") { showingCategories = true }
                                .buttonStyle(.link)
                                .font(theme.fontMin)
                        }
                    } else {
                        FlowRow(spacing: 5) {
                            ForEach(categories) { category in
                                let selected = entry.categoryIDs.contains(category.id)
                                Button {
                                    session.updateLibraryEntry(entry.id) { value in
                                        if selected {
                                            value.categoryIDs.removeAll { $0 == category.id }
                                        } else if !value.categoryIDs.contains(category.id) {
                                            value.categoryIDs.append(category.id)
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 3) {
                                        if selected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 9, weight: .semibold))
                                        }
                                        Text(verbatim: category.name)
                                    }
                                    .font(theme.fontMin)
                                    .foregroundStyle(selected ? theme.accent : theme.textSecondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(
                                        selected ? theme.accent.opacity(0.14) : theme.border.opacity(0.18),
                                        in: Capsule()
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if entry.kind.requiresCharacter {
                    valueSection(entry)
                }
                recipeSection(entry)

                field("标签") {
                    FlowRow(spacing: 5) {
                        ForEach(entry.tags, id: \.self) { tag in
                            HStack(spacing: 3) {
                                Text(tag)
                                    .font(theme.fontMin)
                                Button {
                                    removeTag(tag, from: entry)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8, weight: .semibold))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(theme.accentSoft, in: Capsule())
                        }
                    }
                    HStack(spacing: 6) {
                        TextField("新标签", text: $newTag)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 160)
                        Button("添加") { addTag(to: entry) }
                            .disabled(newTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .font(theme.fontMin)
                }

                field("持有人") {
                    ownerFlow(entry)
                    if (session.project?.characters ?? []).isEmpty {
                        Text("人物库里还没有人。")
                            .font(theme.fontMin)
                            .foregroundStyle(theme.textTertiary)
                    } else if entry.kind.requiresCharacter && entry.ownerCharacterIDs.isEmpty {
                        Text("属性与技能必须挂在至少一个人物身上。")
                            .font(theme.fontMin)
                            .foregroundStyle(theme.warning)
                    }
                }

                if entry.kind == .item {
                    field("出现场景") {
                        tokenFlow(
                            items: sceneItems,
                            selected: entry.attachedNodeIDs.map(\.rawValue.uuidString)
                        ) { idString in
                            guard let id = NodeID(string: idString) else { return }
                            session.toggleLibraryScene(id, entryID: entry.id)
                        }
                    }
                } else {
                    Text("属性与技能跟随人物，场景由人物的出场决定。")
                        .font(theme.fontMin)
                        .foregroundStyle(theme.textTertiary)
                }
            }
            .padding(16)
            .frame(maxWidth: 760, alignment: .leading)
        }
    }

    private func valueSection(_ entry: LibraryEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("数值")
                .font(theme.fontMin)
                .foregroundStyle(theme.textSecondary)
            HStack(spacing: 6) {
                Button {
                    session.adjustLibraryValue(entry.id, by: -1)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.plain)
                .help("减一（最低 0）")
                TextField("当前值", text: numberBinding(entry, \.value, field: "value"))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 84)
                Text("/")
                    .foregroundStyle(theme.textTertiary)
                TextField("上限", text: numberBinding(entry, \.maxValue, field: "maxValue"))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 84)
                Button {
                    session.adjustLibraryValue(entry.id, by: 1)
                } label: {
                    Image(systemName: "plus.circle")
                }
                .buttonStyle(.plain)
                .help("加一（不超过上限）")
                Text("上限留空表示没有上限。")
                    .font(theme.fontMin)
                    .foregroundStyle(theme.textTertiary)
            }
        }
    }

    /// 持有人：主人公带星；属性与技能的最后一位持有人带锁，摘不掉。
    private func ownerFlow(_ entry: LibraryEntry) -> some View {
        FlowRow(spacing: 5) {
            ForEach(session.project?.characters ?? []) { character in
                let selected = entry.ownerCharacterIDs.contains(character.id)
                let locked = selected && entry.kind.requiresCharacter && entry.ownerCharacterIDs == [character.id]
                Button {
                    session.toggleLibraryOwner(character.id, entryID: entry.id)
                } label: {
                    HStack(spacing: 3) {
                        if character.isProtagonist {
                            Image(systemName: "star.fill")
                                .font(.system(size: 8))
                        }
                        if locked {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 8))
                        } else if selected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        Text(verbatim: character.name.isEmpty ? InterfaceLanguage.label("未命名人物") : character.name)
                            .lineLimit(1)
                    }
                    .font(theme.fontMin)
                    .foregroundStyle(selected ? theme.accent : theme.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        selected ? theme.accent.opacity(0.14) : theme.border.opacity(0.18),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .disabled(locked)
                .help(locked ? "不能摘下最后一个持有人" : "")
            }
        }
    }


    @ViewBuilder
    private func recipeSection(_ entry: LibraryEntry) -> some View {
        if entry.kind != .attribute {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("资料关系")
                        .font(theme.fontMin)
                        .foregroundStyle(theme.textSecondary)
                    Spacer(minLength: 0)
                    Menu {
                        Button("以它为产物") {
                            recipeSheet = LibraryRecipeSheetTarget(
                                kind: entry.kind,
                                existing: nil,
                                output: RecipeRef(entryID: entry.id),
                                input: nil
                            )
                        }
                        Button("以它为材料") {
                            recipeSheet = LibraryRecipeSheetTarget(
                                kind: entry.kind,
                                existing: nil,
                                output: nil,
                                input: RecipeRef(entryID: entry.id)
                            )
                        }
                    } label: {
                        Image(systemName: "plus.circle")
                            .font(theme.fontMin)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 18)
                }
                let recipes = session.libraryRecipes(involving: entry.id)
                if recipes.isEmpty {
                    Text("还没有关系用到它。")
                        .font(theme.fontMin)
                        .foregroundStyle(theme.textTertiary)
                } else {
                    ForEach(recipes) { recipe in
                        HStack(spacing: 6) {
                            Text(verbatim: recipeSummary(recipe))
                                .font(theme.fontMin)
                                .foregroundStyle(theme.textSecondary)
                                .lineLimit(2)
                            Spacer(minLength: 0)
                            Button {
                                recipeSheet = LibraryRecipeSheetTarget(
                                    kind: recipe.kind,
                                    existing: recipe,
                                    output: nil,
                                    input: nil
                                )
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 10))
                                    .foregroundStyle(theme.textTertiary)
                            }
                            .buttonStyle(.plain)
                            Button {
                                session.deleteLibraryRecipe(recipe.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 10))
                                    .foregroundStyle(theme.textTertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func recipeSummary(_ recipe: LibraryRecipe) -> String {
        let inputs = recipe.inputs.map { ref in
            let name = session.recipeRefName(ref)
            return ref.count > 1 ? "\(name) ×\(ref.count)" : name
        }.joined(separator: " + ")
        return "\(inputs) → \(session.recipeRefName(recipe.output))"
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LocalizedStringKey(title))
                .font(theme.fontMin)
                .foregroundStyle(theme.textSecondary)
            content()
        }
    }

    private func tokenFlow(
        items: [(id: String, title: String)],
        selected: [String],
        onTap: @escaping (String) -> Void
    ) -> some View {
        FlowRow(spacing: 5) {
            ForEach(items, id: \.id) { item in
                Button {
                    onTap(item.id)
                } label: {
                    HStack(spacing: 3) {
                        if selected.contains(item.id) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        Text(verbatim: item.title.isEmpty ? InterfaceLanguage.label("未命名") : item.title)
                            .lineLimit(1)
                    }
                    .font(theme.fontMin)
                    .foregroundStyle(selected.contains(item.id) ? theme.accent : theme.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        selected.contains(item.id)
                            ? theme.accent.opacity(0.14)
                            : theme.border.opacity(0.18),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 场景按大纲顺序排，不按建立卡片的先后。挑挂载点时和导出稿一致。
    private var sceneItems: [(id: String, title: String)] {
        guard let project = session.project else { return [] }
        let index = session.projectIndex ?? project.makeIndex()
        var items: [(id: String, title: String)] = index.chapterNodes
            .sorted { left, right in
                let leftOrder = project.chapters.firstIndex { $0.id == left.key } ?? Int.max
                let rightOrder = project.chapters.firstIndex { $0.id == right.key } ?? Int.max
                return leftOrder < rightOrder
            }
            .flatMap { chapterID, nodes in
                nodes.filter { $0.status == .draft }.map { node in
                    (
                        id: node.id.rawValue.uuidString,
                        title: "\(session.chapterTitle(chapterID)) · \(node.title)"
                    )
                }
            }
        for node in project.nodes where node.status == .draft && node.chapterID == nil {
            items.append((id: node.id.rawValue.uuidString, title: session.chapterTitle(nil) + " · " + node.title))
        }
        return items
    }

    private func addTag(to entry: LibraryEntry) {
        let tag = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else { return }
        session.updateLibraryEntry(entry.id, coalescingKey: "library:\(entry.id):tags") { value in
            if !value.tags.contains(tag) { value.tags.append(tag) }
        }
        newTag = ""
    }

    private func removeTag(_ tag: String, from entry: LibraryEntry) {
        session.updateLibraryEntry(entry.id) { value in
            value.tags.removeAll { $0 == tag }
        }
    }

    private func numberBinding(
        _ entry: LibraryEntry,
        _ keyPath: WritableKeyPath<LibraryEntry, Double?>,
        field: String
    ) -> Binding<String> {
        Binding(
            get: {
                guard let value = self.session.project?.libraryEntry(entry.id)?[keyPath: keyPath] else { return "" }
                if value == value.rounded() { return String(Int(value)) }
                return String(format: "%g", value)
            },
            set: { raw in
                let trimmed = raw
                    .replacingOccurrences(of: "，", with: ".")
                    .replacingOccurrences(of: ",", with: ".")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                self.session.updateLibraryEntry(
                    entry.id,
                    coalescingKey: "library:\(entry.id):\(field)"
                ) { value in
                    value[keyPath: keyPath] = trimmed.isEmpty ? nil : Double(trimmed)
                }
            }
        )
    }

    /// 每个按键都提交，用 coalescingKey 让撤销一次退回一整段输入。
    private func stringBinding(
        _ entry: LibraryEntry,
        _ keyPath: WritableKeyPath<LibraryEntry, String>,
        field: String
    ) -> Binding<String> {
        Binding(
            get: { self.session.project?.libraryEntry(entry.id)?[keyPath: keyPath] ?? "" },
            set: { value in
                self.session.updateLibraryEntry(
                    entry.id,
                    coalescingKey: "library:\(entry.id):\(field)"
                ) { $0[keyPath: keyPath] = value }
            }
        )
    }

    private func kindBinding(_ entry: LibraryEntry) -> Binding<LibraryKind> {
        Binding(
            get: { self.session.project?.libraryEntry(entry.id)?.kind ?? .item },
            set: { value in
                self.session.updateLibraryEntry(entry.id) { $0.kind = value }
                if value.requiresCharacter,
                   self.session.project?.libraryEntry(entry.id)?.ownerCharacterIDs.isEmpty == true,
                   let owner = self.session.project?.protagonist?.id
                       ?? self.session.project?.characters.first?.id {
                    self.session.toggleLibraryOwner(owner, entryID: entry.id)
                }
                self.session.libraryKind = value
            }
        )
    }
}
