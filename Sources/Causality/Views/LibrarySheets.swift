import CausalityCore
import SwiftUI

/// 分类管理：物品的「食物 / 武器 / 药草…」，技能的「武技 / 神通 / 毒…」。
struct LibraryCategorySheet: View {
    @Environment(\.theme) private var theme
    @Bindable var session: ProjectSession
    @Environment(\.dismiss) private var dismiss

    @State private var kind: LibraryKind
    @State private var newName = ""

    init(session: ProjectSession, kind: LibraryKind) {
        self.session = session
        _kind = State(initialValue: kind)
    }

    private var categories: [LibraryCategory] {
        session.libraryCategories(of: kind)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(String(format: InterfaceLanguage.label("%@分类"), InterfaceLanguage.label(kind.displayName)))
                    .font(theme.fontCardTitle)
                Spacer()
                Picker("类别", selection: $kind) {
                    ForEach(LibraryKind.allCases, id: \.self) { kind in
                        Text(LocalizedStringKey(kind.displayName)).tag(kind)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 200)
                .onChange(of: kind) { _, _ in newName = "" }
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Text("分类用来把同类的条目放在一起；关系既可以引用条目，也可以引用分类。删除分类不会删除条目。")
                .font(theme.fontMin)
                .foregroundStyle(theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(categories) { category in
                        HStack(spacing: 8) {
                            TextField(
                                "分类名",
                                text: binding(category, \.name, field: "name")
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(theme.fontBody)
                            TextField(
                                "一句说明",
                                text: binding(category, \.summary, field: "summary")
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(theme.fontMin)
                            .frame(maxWidth: 260)
                            Button {
                                session.deleteLibraryCategory(category.id)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(theme.textTertiary)
                            }
                            .buttonStyle(.plain)
                            .help("删除这个分类；引用它的配方会一起删除")
                        }
                        .padding(8)
                        .background(theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(minHeight: 120)

            HStack {
                TextField("新分类名", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addCategory() }
                Button("添加分类") { addCategory() }
                    .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .font(theme.fontMin)
        }
        .padding(20)
        .frame(width: 640, height: 460)
        .background(theme.background)
    }

    private func addCategory() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        session.addLibraryCategory(kind: kind, name: name)
        newName = ""
    }

    private func binding(
        _ category: LibraryCategory,
        _ keyPath: WritableKeyPath<LibraryCategory, String>,
        field: String
    ) -> Binding<String> {
        Binding(
            get: { self.session.project?.category(category.id)?[keyPath: keyPath] ?? "" },
            set: { value in
                self.session.updateLibraryCategory(
                    category.id,
                    coalescingKey: "category:\(category.id):\(field)"
                ) { $0[keyPath: keyPath] = value }
            }
        )
    }
}

/// 一条配方的编辑。输入和输出都可以引用条目或分类。
struct LibraryRecipeSheet: View {
    @Environment(\.theme) private var theme
    @Bindable var session: ProjectSession
    let kind: LibraryKind
    let existing: LibraryRecipe?
    let presetOutput: RecipeRef?
    let presetInput: RecipeRef?
    @Environment(\.dismiss) private var dismiss

    private struct Row: Identifiable {
        let id = UUID()
        var ref: RecipeRef?
        var count: Int
    }

    @State private var inputs: [Row] = []
    @State private var output: RecipeRef?
    @State private var note = ""

    private var refOptions: [RefOption] {
        let categories = session.libraryCategories(of: kind).map {
            RefOption(ref: RecipeRef(categoryID: $0.id), title: "\(InterfaceLanguage.label("分类")) · \($0.name)")
        }
        let entries = session.libraryEntries(of: kind).map {
            RefOption(ref: RecipeRef(entryID: $0.id), title: "\(InterfaceLanguage.label("条目")) · \($0.name)")
        }
        return categories + entries
    }

    private struct RefOption: Identifiable {
        let ref: RecipeRef
        let title: String
        var id: String { "\(ref.kind.rawValue)-\(ref.id.uuidString)" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(existing == nil ? LocalizedStringKey("新建关系") : LocalizedStringKey("编辑关系"))
                    .font(theme.fontCardTitle)
                Text(LocalizedStringKey(kind.displayName))
                    .font(theme.fontMin)
                    .foregroundStyle(theme.textTertiary)
                Spacer()
                Button("取消") { dismiss() }
            }

            Text("选材料与产物。材料可以选条目，也可以选分类，例如「任意药草 + 任意内丹 → 丹药」。")
                .font(theme.fontMin)
                .foregroundStyle(theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Text("产物")
                    .font(theme.fontMin)
                    .foregroundStyle(theme.textSecondary)
                Picker("产物", selection: $output) {
                    Text("选择产物").tag(RecipeRef?.none)
                    ForEach(refOptions) { option in
                        Text(verbatim: option.title).tag(RecipeRef?.some(option.ref))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)
            }

            HStack {
                Text("材料")
                    .font(theme.fontMin)
                    .foregroundStyle(theme.textSecondary)
                Spacer()
                Button {
                    inputs.append(Row(ref: nil, count: 1))
                } label: {
                    Label("加一份材料", systemImage: "plus")
                        .font(theme.fontMin)
                }
                .buttonStyle(.link)
            }

            ScrollView {
                VStack(spacing: 6) {
                    ForEach($inputs) { $row in
                        HStack(spacing: 8) {
                            Picker("材料", selection: $row.ref) {
                                Text("选择材料").tag(RecipeRef?.none)
                                ForEach(refOptions) { option in
                                    Text(verbatim: option.title).tag(RecipeRef?.some(option.ref))
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity)
                            Stepper("×\(row.count)", value: $row.count, in: 1 ... 99)
                                .fixedSize()
                            Button {
                                inputs.removeAll { $0.id == row.id }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(theme.textTertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if inputs.isEmpty {
                        Text("还没有材料。一条关系至少需要一份材料。")
                            .font(theme.fontMin)
                            .foregroundStyle(theme.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(minHeight: 100, maxHeight: 220)

            TextField("关系说明（可留空）", text: $note)
                .textFieldStyle(.roundedBorder)
                .font(theme.fontMin)

            HStack {
                Spacer()
                Button("保存") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(output == nil || inputs.contains { $0.ref == nil } || inputs.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 620, height: 520)
        .background(theme.background)
        .onAppear(perform: load)
    }

    private func load() {
        guard inputs.isEmpty, output == nil else { return }
        if let existing {
            output = existing.output
            inputs = existing.inputs.map { Row(ref: $0, count: max(1, $0.count)) }
            note = existing.note
            return
        }
        output = presetOutput
        if let presetInput {
            inputs = [Row(ref: presetInput, count: max(1, presetInput.count))]
        } else {
            inputs = [Row(ref: nil, count: 1)]
        }
    }

    private func save() {
        guard let output, !inputs.isEmpty else { return }
        let refs = inputs.compactMap { row -> RecipeRef? in
            guard var ref = row.ref else { return nil }
            ref.count = max(1, row.count)
            return ref
        }
        guard refs.count == inputs.count else { return }
        if let existing {
            session.updateLibraryRecipe(existing.id) { recipe in
                recipe.inputs = refs
                recipe.output = output
                recipe.note = note
            }
        } else {
            session.addLibraryRecipe(kind: kind, inputs: refs, output: output, note: note)
        }
        dismiss()
    }
}
