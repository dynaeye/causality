import Foundation

/// 一批编辑操作的文字形式：给命令行、MCP 与以后的自动化用的稳定接口。
///
/// 一份脚本长这样：
///
/// ```json
/// {
///   "version": 1,
///   "ops": [
///     { "op": "addCard", "chapter": "第三幕 · 从东渡出发", "title": "S10 尾声", "body": "…", "after": "S09 归家" },
///     { "op": "connect", "from": "S09 归家", "to": "S10 尾声", "label": "带回来的方子" }
///   ]
/// }
/// ```
///
/// 引用卡片、章节、人物、地点、设定时，写名字或写 UUID 都行；重名会报错并列出候选。
public struct OperationScript: Decodable, Sendable, Equatable {
    public var version: Int
    public var ops: [ScriptOp]

    private enum CodingKeys: String, CodingKey {
        case version, ops
    }

    public init(version: Int = 1, ops: [ScriptOp]) {
        self.version = version
        self.ops = ops
    }

    /// 版本号可以省，缺一条 `ops` 才报错。
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        ops = try container.decode([ScriptOp].self, forKey: .ops)
    }
}

/// 单条操作。命名与 `ProjectMutations` 一一对应，只把 ID 换成了可读的名字。
public enum ScriptOp: Sendable, Equatable {
    case updateHeader(title: String?, logline: String?)
    case arrangeCanvas(columns: Int?)

    case addChapter(title: String, summary: String?)
    case updateChapter(chapter: String, title: String?, summary: String?)
    case moveChapter(chapter: String, index: Int)
    case deleteChapter(chapter: String)

    case addCard(CardDraft)
    case updateCard(card: String, patch: CardPatch)
    case moveCard(card: String, chapter: String?, index: Int?)
    case deleteCard(card: String)
    case setEntry(card: String, isEntry: Bool)

    case connect(from: String, to: String, kind: EdgeKind?, label: String?, condition: String?, mainline: Bool?)
    case updateEdge(edge: String, label: String?, condition: String?, kind: EdgeKind?, mainline: Bool?)
    case deleteEdge(edge: String)

    case addCharacter(name: String, summary: String?, notes: String?)
    case updateCharacter(character: String, name: String?, summary: String?, notes: String?)
    case deleteCharacter(character: String)
    case addRelation(from: String, to: String, kind: RelationKind)

    case addPlace(name: String, summary: String?, notes: String?)
    case updatePlace(place: String, name: String?, summary: String?, notes: String?)

    case addSetting(title: String, text: String?, confirmed: Bool?, locked: Bool?)
    case updateSetting(setting: String, title: String?, text: String?, confirmed: Bool?, locked: Bool?)
    case attachSetting(setting: String, card: String)
    case detachSetting(setting: String, card: String)
    case deleteSetting(setting: String)

    case addLibraryEntry(LibraryDraft)
    case updateLibraryEntry(entry: String, patch: LibraryPatch)
    case deleteLibraryEntry(entry: String)
    case adjustLibraryValue(entry: String, delta: Double)

    case addAmbient(card: String, draft: AmbientDraft)
    case updateAmbient(ambient: String, patch: AmbientPatch)
    case deleteAmbient(ambient: String)

    case addThread(name: String, kind: ThreadKind, summary: String?, notes: String?)
    case updateThread(thread: String, name: String?, kind: ThreadKind?, summary: String?, notes: String?)
    case deleteThread(thread: String)
    case addThreadEntry(thread: String, card: String, role: ThreadRole, text: String?)
    case removeThreadEntry(thread: String, card: String, role: ThreadRole)

    case setProtagonist(character: String)

    case addCategory(kind: LibraryKind, name: String, summary: String?)
    case updateCategory(category: String, name: String?, summary: String?)
    case deleteCategory(category: String)
    case addRecipe(kind: LibraryKind, inputs: [RecipeRefDraft], output: RecipeRefDraft, note: String?)
    case updateRecipe(recipe: String, inputs: [RecipeRefDraft]?, output: RecipeRefDraft?, note: String?, enabled: Bool?)
    case deleteRecipe(recipe: String)
}

/// 配方一头的文字写法：写条目名或分类名，最后按 category/entry 解析成 UUID。
public struct RecipeRefDraft: Sendable, Equatable, Decodable {
    public var refKind: RecipeRefKind
    public var name: String
    public var count: Int

    public init(refKind: RecipeRefKind = .entry, name: String, count: Int = 1) {
        self.refKind = refKind
        self.name = name
        self.count = count
    }

    private enum CodingKeys: String, CodingKey {
        case refKind, name, count, entry, category
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let raw = try container.decodeIfPresent(String.self, forKey: .refKind),
           let kind = RecipeRefKind(rawValue: raw) {
            refKind = kind
        } else {
            refKind = .entry
        }
        if let value = try container.decodeIfPresent(String.self, forKey: .entry) {
            name = value
            refKind = .entry
        } else if let value = try container.decodeIfPresent(String.self, forKey: .category) {
            name = value
            refKind = .category
        } else {
            name = try container.decode(String.self, forKey: .name)
        }
        count = max(1, try container.decodeIfPresent(Int.self, forKey: .count) ?? 1)
    }
}

/// 新建资料的字段。属性与技能必须写 owners；scenes 只对物品有效。
public struct LibraryDraft: Sendable, Equatable {
    public var kind: LibraryKind
    public var name: String
    public var summary: String
    public var detail: String
    public var tags: [String]
    public var categories: [String]
    public var owners: [String]
    public var scenes: [String]
    public var value: Double?
    public var maxValue: Double?

    public init(
        kind: LibraryKind,
        name: String,
        summary: String = "",
        detail: String = "",
        tags: [String] = [],
        categories: [String] = [],
        owners: [String] = [],
        scenes: [String] = [],
        value: Double? = nil,
        maxValue: Double? = nil
    ) {
        self.kind = kind
        self.name = name
        self.summary = summary
        self.detail = detail
        self.tags = tags
        self.categories = categories
        self.owners = owners
        self.scenes = scenes
        self.value = value
        self.maxValue = maxValue
    }
}

/// 改资料：写到的字段才改，owners / scenes 是整表替换。
public struct LibraryPatch: Sendable, Equatable {
    public var name: String?
    public var summary: String?
    public var detail: String?
    public var tags: [String]?
    public var categories: [String]?
    public var owners: [String]?
    public var scenes: [String]?
    public var value: Double?
    public var maxValue: Double?

    public init(
        name: String? = nil,
        summary: String? = nil,
        detail: String? = nil,
        tags: [String]? = nil,
        categories: [String]? = nil,
        owners: [String]? = nil,
        scenes: [String]? = nil,
        value: Double? = nil,
        maxValue: Double? = nil
    ) {
        self.name = name
        self.summary = summary
        self.detail = detail
        self.tags = tags
        self.categories = categories
        self.owners = owners
        self.scenes = scenes
        self.value = value
        self.maxValue = maxValue
    }

    public var isEmpty: Bool {
        name == nil && summary == nil && detail == nil && tags == nil && categories == nil
            && owners == nil && scenes == nil && value == nil && maxValue == nil
    }
}

public struct AmbientConditionDraft: Sendable, Equatable, Decodable {
    public var dimension: AmbientDimension
    public var value: String

    public init(dimension: AmbientDimension, value: String = "") {
        self.dimension = dimension
        self.value = value
    }

    private enum CodingKeys: String, CodingKey {
        case dimension, value
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try container.decode(String.self, forKey: .dimension)
        guard let dimension = AmbientDimension(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(
                forKey: .dimension,
                in: container,
                debugDescription: "不认识的维度：\(raw)"
            )
        }
        self.dimension = dimension
        value = try container.decodeIfPresent(String.self, forKey: .value) ?? ""
    }
}

public struct AmbientDraft: Sendable, Equatable {
    public var card: String
    public var kind: AmbientKind
    public var speaker: String?
    public var label: String?
    public var text: String
    public var conditions: [AmbientConditionDraft]
    public var weight: Int
    public var enabled: Bool

    public init(
        card: String,
        kind: AmbientKind = .narration,
        speaker: String? = nil,
        label: String? = nil,
        text: String = "",
        conditions: [AmbientConditionDraft] = [],
        weight: Int = 0,
        enabled: Bool = true
    ) {
        self.card = card
        self.kind = kind
        self.speaker = speaker
        self.label = label
        self.text = text
        self.conditions = conditions
        self.weight = weight
        self.enabled = enabled
    }
}

public struct AmbientPatch: Sendable, Equatable {
    public var kind: AmbientKind?
    public var speaker: String?
    public var label: String?
    public var text: String?
    public var conditions: [AmbientConditionDraft]?
    public var weight: Int?
    public var enabled: Bool?

    public init(
        kind: AmbientKind? = nil,
        speaker: String? = nil,
        label: String? = nil,
        text: String? = nil,
        conditions: [AmbientConditionDraft]? = nil,
        weight: Int? = nil,
        enabled: Bool? = nil
    ) {
        self.kind = kind
        self.speaker = speaker
        self.label = label
        self.text = text
        self.conditions = conditions
        self.weight = weight
        self.enabled = enabled
    }

    public var isEmpty: Bool {
        kind == nil && speaker == nil && label == nil && text == nil
            && conditions == nil && weight == nil && enabled == nil
    }
}

public struct CardDraft: Sendable, Equatable {
    public var chapter: String?
    public var title: String
    public var summary: String
    public var body: String
    public var kind: NodeKind
    public var status: NodeStatus
    public var isEntry: Bool
    public var after: String?
    public var index: Int?
    public var characters: [String]
    public var places: [String]
    public var settings: [String]

    public init(
        chapter: String? = nil,
        title: String,
        summary: String = "",
        body: String = "",
        kind: NodeKind = .event,
        status: NodeStatus = .draft,
        isEntry: Bool = false,
        after: String? = nil,
        index: Int? = nil,
        characters: [String] = [],
        places: [String] = [],
        settings: [String] = []
    ) {
        self.chapter = chapter
        self.title = title
        self.summary = summary
        self.body = body
        self.kind = kind
        self.status = status
        self.isEntry = isEntry
        self.after = after
        self.index = index
        self.characters = characters
        self.places = places
        self.settings = settings
    }
}

/// 改卡只说改哪几项，没写的保持原样。
public struct CardPatch: Sendable, Equatable {
    public var title: String?
    public var summary: String?
    public var body: String?
    public var kind: NodeKind?
    public var status: NodeStatus?
    public var isEntry: Bool?
    public var chapter: String?
    public var characters: [String]?
    public var places: [String]?
    public var annotation: String?

    public init(
        title: String? = nil,
        summary: String? = nil,
        body: String? = nil,
        kind: NodeKind? = nil,
        status: NodeStatus? = nil,
        isEntry: Bool? = nil,
        chapter: String? = nil,
        characters: [String]? = nil,
        places: [String]? = nil,
        annotation: String? = nil
    ) {
        self.title = title
        self.summary = summary
        self.body = body
        self.kind = kind
        self.status = status
        self.isEntry = isEntry
        self.chapter = chapter
        self.characters = characters
        self.places = places
        self.annotation = annotation
    }

    var isEmpty: Bool {
        title == nil && summary == nil && body == nil && kind == nil && status == nil
            && isEntry == nil && chapter == nil && characters == nil && places == nil
            && annotation == nil
    }
}

// MARK: - 解码

extension ScriptOp: Decodable {
    private enum CodingKeys: String, CodingKey {
        case op
        case title, logline, summary, text, notes, name, body
        case chapter, card, after, index, isEntry, kind, status, condition, label, mainline, columns
        case from, to, edge, character, place, setting, confirmed, locked
        case characters, places, settings, annotation
        case entry, owners, scenes, value, maxValue, delta, tags, detail
        case ambient, thread, role, conditions, speaker, weight, enabled
        case category, recipe, inputs, output, refKind, note, categories
    }

    /// 读字段的小工具，省掉每处 try? / ?? 的噪音。
    private struct Reader {
        let tag: String
        let container: KeyedDecodingContainer<CodingKeys>

        func text(_ key: CodingKeys) -> String? {
            try? container.decodeIfPresent(String.self, forKey: key)
        }

        func int(_ key: CodingKeys) -> Int? {
            try? container.decodeIfPresent(Int.self, forKey: key)
        }

        func bool(_ key: CodingKeys) -> Bool? {
            try? container.decodeIfPresent(Bool.self, forKey: key)
        }

        func strings(_ key: CodingKeys) -> [String]? {
            try? container.decodeIfPresent([String].self, forKey: key)
        }

        func double(_ key: CodingKeys) -> Double? {
            try? container.decodeIfPresent(Double.self, forKey: key)
        }

        func conditions() -> [AmbientConditionDraft]? {
            try? container.decodeIfPresent([AmbientConditionDraft].self, forKey: .conditions)
        }

        func recipeRefs(_ key: CodingKeys) -> [RecipeRefDraft]? {
            try? container.decodeIfPresent([RecipeRefDraft].self, forKey: key)
        }

        func recipeRef(_ key: CodingKeys) -> RecipeRefDraft? {
            try? container.decodeIfPresent(RecipeRefDraft.self, forKey: key)
        }

        func require(_ key: CodingKeys) throws -> String {
            guard let value = text(key), !value.isEmpty else {
                throw DecodingError.dataCorruptedError(
                    forKey: key, in: container, debugDescription: "\(tag) 缺少 \(key.rawValue)"
                )
            }
            return value
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let tag = try container.decode(String.self, forKey: .op)
        let reader = Reader(tag: tag, container: container)

        if let op = try Self.decodeBoard(tag, reader) { self = op; return }
        if let op = try Self.decodeCards(tag, reader) { self = op; return }
        if let op = try Self.decodeEdges(tag, reader) { self = op; return }
        if let op = try Self.decodeEntities(tag, reader) { self = op; return }
        if let op = try Self.decodeSettings(tag, reader) { self = op; return }
        if let op = try Self.decodeLibrary(tag, reader) { self = op; return }
        if let op = try Self.decodeAmbient(tag, reader) { self = op; return }
        if let op = try Self.decodeThreads(tag, reader) { self = op; return }
        if let op = try Self.decodeProtagonist(tag, reader) { self = op; return }
        if let op = try Self.decodeLibraryGraph(tag, reader) { self = op; return }
        throw DecodingError.dataCorruptedError(
            forKey: .op, in: container, debugDescription: "不认识的 op：\(tag)"
        )
    }

    private static func decodeBoard(_ tag: String, _ reader: Reader) throws -> ScriptOp? {
        switch tag {
        case "updateHeader":
            return .updateHeader(title: reader.text(.title), logline: reader.text(.logline))
        case "arrangeCanvas":
            return .arrangeCanvas(columns: reader.int(.columns))
        case "addChapter":
            return .addChapter(title: try reader.require(.title), summary: reader.text(.summary))
        case "updateChapter":
            return .updateChapter(chapter: try reader.require(.chapter), title: reader.text(.title), summary: reader.text(.summary))
        case "moveChapter":
            guard let index = reader.int(.index) else {
                throw DecodingError.dataCorruptedError(forKey: .index, in: reader.container, debugDescription: "moveChapter 需要 index（从 0 开始）")
            }
            return .moveChapter(chapter: try reader.require(.chapter), index: index)
        case "deleteChapter":
            return .deleteChapter(chapter: try reader.require(.chapter))
        default:
            return nil
        }
    }

    private static func decodeCards(_ tag: String, _ reader: Reader) throws -> ScriptOp? {
        switch tag {
        case "addCard":
            return .addCard(CardDraft(
                chapter: reader.text(.chapter),
                title: try reader.require(.title),
                summary: reader.text(.summary) ?? "",
                body: reader.text(.body) ?? "",
                kind: (reader.text(.kind).flatMap(NodeKind.init(rawValue:))) ?? .event,
                status: (reader.text(.status).flatMap(NodeStatus.init(rawValue:))) ?? .draft,
                isEntry: reader.bool(.isEntry) ?? false,
                after: reader.text(.after),
                index: reader.int(.index),
                characters: reader.strings(.characters) ?? [],
                places: reader.strings(.places) ?? [],
                settings: reader.strings(.settings) ?? []
            ))
        case "updateCard":
            return .updateCard(card: try reader.require(.card), patch: CardPatch(
                title: reader.text(.title),
                summary: reader.text(.summary),
                body: reader.text(.body),
                kind: reader.text(.kind).flatMap(NodeKind.init(rawValue:)),
                status: reader.text(.status).flatMap(NodeStatus.init(rawValue:)),
                isEntry: reader.bool(.isEntry),
                chapter: reader.text(.chapter),
                characters: reader.strings(.characters),
                places: reader.strings(.places),
                annotation: reader.text(.annotation)
            ))
        case "moveCard":
            return .moveCard(card: try reader.require(.card), chapter: reader.text(.chapter), index: reader.int(.index))
        case "deleteCard":
            return .deleteCard(card: try reader.require(.card))
        case "setEntry":
            return .setEntry(card: try reader.require(.card), isEntry: try reader.container.decode(Bool.self, forKey: .isEntry))
        default:
            return nil
        }
    }

    private static func decodeEdges(_ tag: String, _ reader: Reader) throws -> ScriptOp? {
        switch tag {
        case "connect":
            return .connect(
                from: try reader.require(.from),
                to: try reader.require(.to),
                kind: reader.text(.kind).flatMap(EdgeKind.init(rawValue:)),
                label: reader.text(.label),
                condition: reader.text(.condition),
                mainline: reader.bool(.mainline)
            )
        case "updateEdge":
            return .updateEdge(
                edge: try reader.require(.edge),
                label: reader.text(.label),
                condition: reader.text(.condition),
                kind: reader.text(.kind).flatMap(EdgeKind.init(rawValue:)),
                mainline: reader.bool(.mainline)
            )
        case "deleteEdge":
            return .deleteEdge(edge: try reader.require(.edge))
        default:
            return nil
        }
    }

    private static func decodeEntities(_ tag: String, _ reader: Reader) throws -> ScriptOp? {
        switch tag {
        case "addCharacter":
            return .addCharacter(name: try reader.require(.name), summary: reader.text(.summary), notes: reader.text(.notes))
        case "updateCharacter":
            return .updateCharacter(
                character: try reader.require(.character),
                name: reader.text(.name),
                summary: reader.text(.summary),
                notes: reader.text(.notes)
            )
        case "deleteCharacter":
            return .deleteCharacter(character: try reader.require(.character))
        case "addRelation":
            guard let kind = reader.text(.kind).flatMap(RelationKind.init(rawValue:)) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .kind, in: reader.container, debugDescription: "addRelation 需要 kind"
                )
            }
            return .addRelation(from: try reader.require(.from), to: try reader.require(.to), kind: kind)
        case "addPlace":
            return .addPlace(name: try reader.require(.name), summary: reader.text(.summary), notes: reader.text(.notes))
        case "updatePlace":
            return .updatePlace(place: try reader.require(.place), name: reader.text(.name), summary: reader.text(.summary), notes: reader.text(.notes))
        default:
            return nil
        }
    }

    private static func decodeSettings(_ tag: String, _ reader: Reader) throws -> ScriptOp? {
        switch tag {
        case "addSetting":
            return .addSetting(
                title: try reader.require(.title),
                text: reader.text(.text),
                confirmed: reader.bool(.confirmed),
                locked: reader.bool(.locked)
            )
        case "updateSetting":
            return .updateSetting(
                setting: try reader.require(.setting),
                title: reader.text(.title),
                text: reader.text(.text),
                confirmed: reader.bool(.confirmed),
                locked: reader.bool(.locked)
            )
        case "attachSetting":
            return .attachSetting(setting: try reader.require(.setting), card: try reader.require(.card))
        case "detachSetting":
            return .detachSetting(setting: try reader.require(.setting), card: try reader.require(.card))
        case "deleteSetting":
            return .deleteSetting(setting: try reader.require(.setting))
        default:
            return nil
        }
    }

    private static func decodeLibrary(_ tag: String, _ reader: Reader) throws -> ScriptOp? {
        switch tag {
        case "addLibraryEntry":
            guard let raw = reader.text(.kind), let kind = LibraryKind(rawValue: raw) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .kind, in: reader.container, debugDescription: "addLibraryEntry 需要 kind：item / skill / attribute"
                )
            }
            return .addLibraryEntry(LibraryDraft(
                kind: kind,
                name: try reader.require(.name),
                summary: reader.text(.summary) ?? "",
                detail: reader.text(.detail) ?? "",
                tags: reader.strings(.tags) ?? [],
                categories: reader.strings(.categories) ?? [],
                owners: reader.strings(.owners) ?? [],
                scenes: reader.strings(.scenes) ?? [],
                value: reader.double(.value),
                maxValue: reader.double(.maxValue)
            ))
        case "updateLibraryEntry":
            return .updateLibraryEntry(entry: try reader.require(.entry), patch: LibraryPatch(
                name: reader.text(.name),
                summary: reader.text(.summary),
                detail: reader.text(.detail),
                tags: reader.strings(.tags),
                categories: reader.strings(.categories),
                owners: reader.strings(.owners),
                scenes: reader.strings(.scenes),
                value: reader.double(.value),
                maxValue: reader.double(.maxValue)
            ))
        case "deleteLibraryEntry":
            return .deleteLibraryEntry(entry: try reader.require(.entry))
        case "adjustLibraryValue":
            guard let delta = reader.double(.delta) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .delta, in: reader.container, debugDescription: "adjustLibraryValue 需要 delta"
                )
            }
            return .adjustLibraryValue(entry: try reader.require(.entry), delta: delta)
        default:
            return nil
        }
    }

    private static func decodeAmbient(_ tag: String, _ reader: Reader) throws -> ScriptOp? {
        switch tag {
        case "addAmbient":
            return .addAmbient(card: try reader.require(.card), draft: AmbientDraft(
                card: try reader.require(.card),
                kind: reader.text(.kind).flatMap(AmbientKind.init(rawValue:)) ?? .narration,
                speaker: reader.text(.speaker),
                label: reader.text(.label),
                text: reader.text(.text) ?? "",
                conditions: reader.conditions() ?? [],
                weight: reader.int(.weight) ?? 0,
                enabled: reader.bool(.enabled) ?? true
            ))
        case "updateAmbient":
            return .updateAmbient(ambient: try reader.require(.ambient), patch: AmbientPatch(
                kind: reader.text(.kind).flatMap(AmbientKind.init(rawValue:)),
                speaker: reader.text(.speaker),
                label: reader.text(.label),
                text: reader.text(.text),
                conditions: reader.conditions(),
                weight: reader.int(.weight),
                enabled: reader.bool(.enabled)
            ))
        case "deleteAmbient":
            return .deleteAmbient(ambient: try reader.require(.ambient))
        default:
            return nil
        }
    }

    private static func decodeThreads(_ tag: String, _ reader: Reader) throws -> ScriptOp? {
        switch tag {
        case "addThread":
            return .addThread(
                name: try reader.require(.name),
                kind: reader.text(.kind).flatMap(ThreadKind.init(rawValue:)) ?? .foreshadow,
                summary: reader.text(.summary),
                notes: reader.text(.notes)
            )
        case "updateThread":
            return .updateThread(
                thread: try reader.require(.thread),
                name: reader.text(.name),
                kind: reader.text(.kind).flatMap(ThreadKind.init(rawValue:)),
                summary: reader.text(.summary),
                notes: reader.text(.notes)
            )
        case "deleteThread":
            return .deleteThread(thread: try reader.require(.thread))
        case "addThreadEntry":
            guard let raw = reader.text(.role), let role = ThreadRole(rawValue: raw) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .role, in: reader.container, debugDescription: "addThreadEntry 需要 role：plant / reinforce / payoff / subvert"
                )
            }
            return .addThreadEntry(
                thread: try reader.require(.thread),
                card: try reader.require(.card),
                role: role,
                text: reader.text(.text)
            )
        case "removeThreadEntry":
            guard let raw = reader.text(.role), let role = ThreadRole(rawValue: raw) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .role, in: reader.container, debugDescription: "removeThreadEntry 需要 role"
                )
            }
            return .removeThreadEntry(
                thread: try reader.require(.thread),
                card: try reader.require(.card),
                role: role
            )
        default:
            return nil
        }
    }

    private static func decodeProtagonist(_ tag: String, _ reader: Reader) throws -> ScriptOp? {
        guard tag == "setProtagonist" else { return nil }
        return .setProtagonist(character: try reader.require(.character))
    }

    private static func decodeLibraryGraph(_ tag: String, _ reader: Reader) throws -> ScriptOp? {
        switch tag {
        case "addCategory":
            return .addCategory(
                kind: reader.text(.kind).flatMap(LibraryKind.init(rawValue:)) ?? .item,
                name: try reader.require(.name),
                summary: reader.text(.summary)
            )
        case "updateCategory":
            return .updateCategory(
                category: try reader.require(.category),
                name: reader.text(.name),
                summary: reader.text(.summary)
            )
        case "deleteCategory":
            return .deleteCategory(category: try reader.require(.category))
        case "addRecipe", "addLibraryRelation":
            guard let output = reader.recipeRef(.output) else {
                throw DecodingError.dataCorruptedError(forKey: .output, in: reader.container, debugDescription: "\(tag) 需要 output")
            }
            guard let inputs = reader.recipeRefs(.inputs), !inputs.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: .inputs, in: reader.container, debugDescription: "\(tag) 需要 inputs")
            }
            return .addRecipe(
                kind: reader.text(.kind).flatMap(LibraryKind.init(rawValue:)) ?? .item,
                inputs: inputs,
                output: output,
                note: reader.text(.note)
            )
        case "updateRecipe", "updateLibraryRelation":
            return .updateRecipe(
                recipe: try reader.require(.recipe),
                inputs: reader.recipeRefs(.inputs),
                output: reader.recipeRef(.output),
                note: reader.text(.note),
                enabled: reader.bool(.enabled)
            )
        case "deleteRecipe", "deleteLibraryRelation":
            return .deleteRecipe(recipe: try reader.require(.recipe))
        default:
            return nil
        }
    }

    public var name: String {
        switch self {
        case .updateHeader: "updateHeader"
        case .arrangeCanvas: "arrangeCanvas"
        case .addChapter: "addChapter"
        case .updateChapter: "updateChapter"
        case .moveChapter: "moveChapter"
        case .deleteChapter: "deleteChapter"
        case .addCard: "addCard"
        case .updateCard: "updateCard"
        case .moveCard: "moveCard"
        case .deleteCard: "deleteCard"
        case .setEntry: "setEntry"
        case .connect: "connect"
        case .updateEdge: "updateEdge"
        case .deleteEdge: "deleteEdge"
        case .addCharacter: "addCharacter"
        case .updateCharacter: "updateCharacter"
        case .deleteCharacter: "deleteCharacter"
        case .addRelation: "addRelation"
        case .addPlace: "addPlace"
        case .updatePlace: "updatePlace"
        case .addSetting: "addSetting"
        case .updateSetting: "updateSetting"
        case .attachSetting: "attachSetting"
        case .detachSetting: "detachSetting"
        case .deleteSetting: "deleteSetting"
        case .addLibraryEntry: "addLibraryEntry"
        case .updateLibraryEntry: "updateLibraryEntry"
        case .deleteLibraryEntry: "deleteLibraryEntry"
        case .adjustLibraryValue: "adjustLibraryValue"
        case .addAmbient: "addAmbient"
        case .updateAmbient: "updateAmbient"
        case .deleteAmbient: "deleteAmbient"
        case .addThread: "addThread"
        case .updateThread: "updateThread"
        case .deleteThread: "deleteThread"
        case .addThreadEntry: "addThreadEntry"
        case .removeThreadEntry: "removeThreadEntry"
        case .setProtagonist: "setProtagonist"
        case .addCategory: "addCategory"
        case .updateCategory: "updateCategory"
        case .deleteCategory: "deleteCategory"
        case .addRecipe: "addRecipe"
        case .updateRecipe: "updateRecipe"
        case .deleteRecipe: "deleteRecipe"
        }
    }
}
