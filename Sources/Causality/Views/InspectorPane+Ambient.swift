import CausalityCore
import SwiftUI

/// 场景详情里的两段：这场的旁白卡，以及挂在这场的资料条目。
extension InspectorPane {
    // MARK: 旁白

    func ambientSection(_ node: StoryNode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            let lines = AmbientResolver.lines(at: node.id, in: session.project ?? .empty())
            if lines.isEmpty {
                Text("这一场还没有旁白。旁白不推动剧情，只在天气、情绪或事态对上时出现。")
                    .font(theme.fontMin)
                    .foregroundStyle(theme.textTertiary)
            }
            ForEach(lines) { line in
                ambientRow(line)
            }
            Menu {
                ForEach(AmbientKind.allCases, id: \.self) { kind in
                    Button(LocalizedStringKey(kind.displayName)) {
                        session.addAmbientLine(to: node.id, kind: kind)
                    }
                }
            } label: {
                Label("添加旁白", systemImage: "plus")
                    .font(theme.fontMin)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private func ambientRow(_ line: AmbientLine) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Picker("类型", selection: kindBinding(line)) {
                    ForEach(AmbientKind.allCases, id: \.self) { kind in
                        Text(LocalizedStringKey(kind.displayName)).tag(kind)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 96)

                Picker("署名", selection: speakerPickerBinding(line)) {
                    Text("无署名").tag(CharacterID?.none)
                    ForEach(session.project?.characters ?? []) { character in
                        Text(verbatim: character.name).tag(CharacterID?.some(character.id))
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 116)

                Spacer(minLength: 0)

                Button {
                    session.updateAmbientLine(line.id) { $0.isEnabled.toggle() }
                } label: {
                    Image(systemName: line.isEnabled ? "pause.circle" : "play.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help(line.isEnabled ? "停用这条旁白" : "启用这条旁白")

                Button {
                    session.deleteAmbientLine(line.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("删除这条旁白")
            }

            if line.speakerCharacterID == nil {
                TextField("自由署名（例如「旅店的猫」）", text: speakerTextBinding(line))
                    .textFieldStyle(.roundedBorder)
                    .font(theme.fontMin)
            }
            TextField("旁白文字", text: stringBinding(line, field: "text"), axis: .vertical)
                .lineLimit(1 ... 6)
                .textFieldStyle(.roundedBorder)
                .font(theme.fontMin)
            HStack(spacing: 6) {
                Text("优先级")
                    .font(theme.fontMin)
                    .foregroundStyle(theme.textSecondary)
                Stepper(
                    "\(line.weight)",
                    value: weightBinding(line),
                    in: 0 ... 9
                )
                .labelsHidden()
                .controlSize(.small)
                Spacer(minLength: 0)
            }

            conditionEditor(line)

            if !line.isEnabled {
                Text("已停用")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.warning)
            }
        }
        .padding(8)
        .background(theme.border.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
        .opacity(line.isEnabled ? 1 : 0.6)
    }

    private func conditionEditor(_ line: AmbientLine) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(line.conditions) { condition in
                HStack(spacing: 5) {
                    Picker("维度", selection: dimensionBinding(condition, line: line)) {
                        ForEach(AmbientDimension.allCases, id: \.self) { dimension in
                            Text(LocalizedStringKey(dimension.displayName)).tag(dimension)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 90)
                    TextField("取值", text: valueBinding(condition, line: line))
                        .textFieldStyle(.roundedBorder)
                        .font(theme.fontMin)
                        .help("可写多个候选，用 | 或 、 隔开；留空表示这个维度有值就成立。")
                    Button {
                        session.removeAmbientCondition(condition.id, from: line.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            Menu {
                ForEach(AmbientDimension.allCases, id: \.self) { dimension in
                    Button(LocalizedStringKey(dimension.displayName)) {
                        session.addAmbientCondition(
                            AmbientCondition(dimension: dimension),
                            to: line.id
                        )
                    }
                }
            } label: {
                Label("添加激活条件", systemImage: "plus.circle")
                    .font(theme.fontMin)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            if line.conditions.isEmpty {
                Text("无条件：每次经过这一场都出现。")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textTertiary)
            }
        }
        .padding(.leading, 2)
    }

    private func speakerLabel(_ line: AmbientLine) -> String {
        if !line.speakerName.isEmpty { return line.speakerName }
        if let id = line.speakerCharacterID,
           let name = session.project?.characters.first(where: { $0.id == id })?.name {
            return name
        }
        return InterfaceLanguage.label("自由署名")
    }

    private func weightBinding(_ line: AmbientLine) -> Binding<Int> {
        Binding(
            get: { self.session.project?.ambientLine(line.id)?.weight ?? 0 },
            set: { value in self.session.updateAmbientLine(line.id) { $0.weight = value } }
        )
    }

    private func speakerPickerBinding(_ line: AmbientLine) -> Binding<CharacterID?> {
        Binding(
            get: { self.session.project?.ambientLine(line.id)?.speakerCharacterID },
            set: { value in
                self.session.updateAmbientLine(line.id) {
                    $0.speakerCharacterID = value
                    $0.speakerName = ""
                }
            }
        )
    }

    private func speakerTextBinding(_ line: AmbientLine) -> Binding<String> {
        Binding(
            get: { self.session.project?.ambientLine(line.id)?.speakerName ?? "" },
            set: { value in
                self.session.updateAmbientLine(line.id, coalescingKey: "ambient:\(line.id):speaker") {
                    $0.speakerName = value
                }
            }
        )
    }

    private func kindBinding(_ line: AmbientLine) -> Binding<AmbientKind> {
        Binding(
            get: { self.session.project?.ambientLine(line.id)?.kind ?? .narration },
            set: { value in self.session.updateAmbientLine(line.id) { $0.kind = value } }
        )
    }

    private func stringBinding(_ line: AmbientLine, field: String) -> Binding<String> {
        Binding(
            get: { self.session.project?.ambientLine(line.id)?.text ?? "" },
            set: { value in
                self.session.updateAmbientLine(line.id, coalescingKey: "ambient:\(line.id):\(field)") {
                    $0.text = value
                }
            }
        )
    }

    private func dimensionBinding(
        _ condition: AmbientCondition,
        line: AmbientLine
    ) -> Binding<AmbientDimension> {
        Binding(
            get: {
                self.session.project?.ambientLine(line.id)?
                    .conditions.first { $0.id == condition.id }?
                    .dimension ?? .custom
            },
            set: { value in
                self.session.updateAmbientCondition(condition.id, on: line.id) {
                    $0.dimension = value
                }
            }
        )
    }

    private func valueBinding(
        _ condition: AmbientCondition,
        line: AmbientLine
    ) -> Binding<String> {
        Binding(
            get: {
                self.session.project?.ambientLine(line.id)?
                    .conditions.first { $0.id == condition.id }?
                    .value ?? ""
            },
            set: { value in
                self.session.updateAmbientCondition(
                    condition.id,
                    on: line.id,
                    coalescingKey: "ambient:\(line.id):\(condition.id)"
                ) {
                    $0.value = value
                }
            }
        )
    }

    // MARK: 资料

    func librarySection(_ node: StoryNode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            let attached = (session.project?.library ?? [])
                .filter { $0.kind == .item && $0.attachedNodeIDs.contains(node.id) }
            if attached.isEmpty {
                Text("这一场还没有挂资料。点下面的条目就能挂上。")
                    .font(theme.fontMin)
                    .foregroundStyle(theme.textTertiary)
            } else {
                ForEach(attached) { entry in
                    Button {
                        session.openLibrary(focus: entry.id)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: entry.kind.symbolName)
                                .font(theme.fontMin)
                                .foregroundStyle(theme.textTertiary)
                            Text(verbatim: entry.name)
                                .font(theme.fontMin)
                                .foregroundStyle(theme.textPrimary)
                            Text(LocalizedStringKey(entry.kind.displayName))
                                .font(.system(size: 10))
                                .foregroundStyle(theme.textTertiary)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("打开资料库")
                }
            }

            tokenRow(
                items: session.libraryEntries.filter { $0.kind == .item }.map {
                    (id: $0.id.rawValue.uuidString, title: "\(InterfaceLanguage.label($0.kind.displayName)) · \($0.name)")
                },
                selected: attached.map(\.id.rawValue.uuidString)
            ) { idString, _ in
                guard let id = LibraryID(string: idString) else { return }
                session.toggleLibraryScene(node.id, entryID: id)
            }

            Button {
                guard let id = session.addLibraryEntry(kind: .item) else { return }
                session.toggleLibraryScene(node.id, entryID: id)
            } label: {
                Label("新建物品并挂到本场", systemImage: "plus")
                    .font(theme.fontMin)
            }
            .buttonStyle(.link)
        }
    }
}
