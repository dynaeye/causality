import Foundation

/// 资料条目的三类。物品、技能、属性都属于「人物身上能被单独记下来的东西」，
/// 与正文叙事分开存，方便按人物和场景跟踪。
public enum LibraryKind: String, Codable, Sendable, CaseIterable, Hashable {
    case item
    case skill
    case attribute

    public var displayName: String {
        switch self {
        case .item: "物品"
        case .skill: "技能"
        case .attribute: "属性"
        }
    }

    public var symbolName: String {
        switch self {
        case .item: "shippingbox"
        case .skill: "sparkle"
        case .attribute: "chart.bar"
        }
    }

    /// 属性与技能长在人物身上，必须有持有人；物品可以只属于某个场景。
    public var requiresCharacter: Bool { self != .item }
}

/// 一条资料：谁持有、在哪些场景出现、具体是什么。
///
/// 与 `Setting` 的分工：设定是「世界成立的事实」，资料是「人和物身上的条目」。
/// 两者都能挂场景，但资料额外记持有人，导出时按三类分开排。
public struct LibraryEntry: Codable, Sendable, Identifiable, Hashable {
    public var id: LibraryID
    public var kind: LibraryKind
    public var name: String
    /// 一句话作用，列表和 PDF 都用它。
    public var summary: String
    /// 详细说明：数值、来历、限制。
    public var detail: String
    /// 自由标签，导出时原样跟着条目走。
    public var tags: [String]
    /// 所属分类。物品常见「药草 / 伤药」，技能常见「武技 / 毒」；一条可以属于多个。
    public var categoryIDs: [CategoryID]
    /// 持有人。可以多人共有一件东西，也可以暂时没人持有。
    public var ownerCharacterIDs: [CharacterID]
    /// 物品在哪些场景出现。属性与技能跟随人物，这一项恒为空。
    public var attachedNodeIDs: [NodeID]
    /// 当前数值（血量、耐力、好感度……）。属性与技能可以增减，最低为 0。
    public var value: Double?
    /// 数值上限。为空表示没有上限。
    public var maxValue: Double?
    public var createdAt: Date
    public var modifiedAt: Date
    public var revision: Int

    public init(
        id: LibraryID = LibraryID(),
        kind: LibraryKind = .item,
        name: String,
        summary: String = "",
        detail: String = "",
        tags: [String] = [],
        categoryIDs: [CategoryID] = [],
        ownerCharacterIDs: [CharacterID] = [],
        attachedNodeIDs: [NodeID] = [],
        value: Double? = nil,
        maxValue: Double? = nil,
        createdAt: Date = Timestamp.now(),
        modifiedAt: Date = Timestamp.now(),
        revision: Int = 0
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.summary = summary
        self.detail = detail
        self.tags = tags
        self.categoryIDs = categoryIDs
        self.ownerCharacterIDs = ownerCharacterIDs
        self.attachedNodeIDs = attachedNodeIDs
        self.value = value
        self.maxValue = maxValue
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.revision = revision
        normalize()
    }

    /// 旧工程包里没有资料库，缺字段按空处理。
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(LibraryID.self, forKey: .id)
        kind = try container.decodeIfPresent(LibraryKind.self, forKey: .kind) ?? .item
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
        detail = try container.decodeIfPresent(String.self, forKey: .detail) ?? ""
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        categoryIDs = try container.decodeIfPresent([CategoryID].self, forKey: .categoryIDs) ?? []
        ownerCharacterIDs = try container.decodeIfPresent([CharacterID].self, forKey: .ownerCharacterIDs) ?? []
        attachedNodeIDs = try container.decodeIfPresent([NodeID].self, forKey: .attachedNodeIDs) ?? []
        value = try container.decodeIfPresent(Double.self, forKey: .value)
        maxValue = try container.decodeIfPresent(Double.self, forKey: .maxValue)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Timestamp.now()
        modifiedAt = try container.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? Timestamp.now()
        revision = try container.decodeIfPresent(Int.self, forKey: .revision) ?? 0
        // 旧包里的数值可能越界；只夹数值，不悄悄清掉历史场景挂载。
        if let current = value { value = max(0, current) }
        if let limit = maxValue { maxValue = max(0, limit) }
        if let current = value, let limit = maxValue, current > limit { value = limit }
    }

    /// 属性与技能不挂场景；数值最低为 0，且不超过上限。
    public mutating func normalize() {
        if kind != .item { attachedNodeIDs = [] }
        if let current = value { value = max(0, current) }
        if let limit = maxValue { maxValue = max(0, limit) }
        if let current = value, let limit = maxValue, current > limit { value = limit }
    }

    /// 界面与导出共用的数值写法：「72 / 100」；没有数值时为空。
    public var valueDescription: String? {
        guard let value else { return nil }
        let current = Self.format(value)
        guard let maxValue else { return current }
        return "\(current) / \(Self.format(maxValue))"
    }

    private static func format(_ value: Double) -> String {
        if value == value.rounded() { return String(Int(value)) }
        return String(format: "%g", value)
    }
}

// MARK: - 分类

/// 资料分类：物品的「食物 / 武器 / 伤药 / 药草…」，技能的「武技 / 神通 / 毒…」。
/// 分类只挂在物品与技能上；属性是人物自身的数值，不参与分类。
public struct LibraryCategory: Codable, Sendable, Identifiable, Hashable {
    public var id: CategoryID
    public var kind: LibraryKind
    public var name: String
    public var summary: String
    /// 可选的自定义颜色，图上用来区分分支。
    public var colorHex: String
    public var createdAt: Date
    public var modifiedAt: Date
    public var revision: Int

    public init(
        id: CategoryID = CategoryID(),
        kind: LibraryKind = .item,
        name: String,
        summary: String = "",
        colorHex: String = "",
        createdAt: Date = Timestamp.now(),
        modifiedAt: Date = Timestamp.now(),
        revision: Int = 0
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.summary = summary
        self.colorHex = colorHex
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.revision = revision
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(CategoryID.self, forKey: .id)
        kind = try container.decodeIfPresent(LibraryKind.self, forKey: .kind) ?? .item
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
        colorHex = try container.decodeIfPresent(String.self, forKey: .colorHex) ?? ""
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Timestamp.now()
        modifiedAt = try container.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? Timestamp.now()
        revision = try container.decodeIfPresent(Int.self, forKey: .revision) ?? 0
    }
}

/// 配方里的一头：某个条目，或某个分类（「任意药草 + 任意内丹」这种）。
public enum RecipeRefKind: String, Codable, Sendable, CaseIterable, Hashable {
    case entry
    case category

    public var displayName: String {
        switch self {
        case .entry: "条目"
        case .category: "分类"
        }
    }
}

public struct RecipeRef: Codable, Sendable, Hashable, Identifiable {
    public var kind: RecipeRefKind
    public var id: UUID
    /// 需要几个。输出端恒为 1。
    public var count: Int

    public init(kind: RecipeRefKind, id: UUID, count: Int = 1) {
        self.kind = kind
        self.id = id
        self.count = count
    }

    public init(entryID: LibraryID, count: Int = 1) {
        self.init(kind: .entry, id: entryID.rawValue, count: count)
    }

    public init(categoryID: CategoryID, count: Int = 1) {
        self.init(kind: .category, id: categoryID.rawValue, count: count)
    }

    public var entryID: LibraryID? {
        kind == .entry ? LibraryID(rawValue: id) : nil
    }

    public var categoryID: CategoryID? {
        kind == .category ? CategoryID(rawValue: id) : nil
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decodeIfPresent(RecipeRefKind.self, forKey: .kind) ?? .entry
        id = try container.decode(UUID.self, forKey: .id)
        count = max(1, try container.decodeIfPresent(Int.self, forKey: .count) ?? 1)
    }
}

/// 一条合成关系：哪些条目/分类合在一起，得到哪个条目/分类。
/// 物品与技能共用这一张表，`kind` 决定这条配方属于哪一类图谱。
public struct LibraryRecipe: Codable, Sendable, Identifiable, Hashable {
    public var id: RecipeID
    public var kind: LibraryKind
    public var inputs: [RecipeRef]
    public var output: RecipeRef
    public var note: String
    public var isEnabled: Bool
    public var createdAt: Date
    public var modifiedAt: Date
    public var revision: Int

    public init(
        id: RecipeID = RecipeID(),
        kind: LibraryKind = .item,
        inputs: [RecipeRef] = [],
        output: RecipeRef,
        note: String = "",
        isEnabled: Bool = true,
        createdAt: Date = Timestamp.now(),
        modifiedAt: Date = Timestamp.now(),
        revision: Int = 0
    ) {
        self.id = id
        self.kind = kind
        self.inputs = inputs
        self.output = output
        self.note = note
        self.isEnabled = isEnabled
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.revision = revision
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(RecipeID.self, forKey: .id)
        kind = try container.decodeIfPresent(LibraryKind.self, forKey: .kind) ?? .item
        inputs = try container.decodeIfPresent([RecipeRef].self, forKey: .inputs) ?? []
        output = try container.decode(RecipeRef.self, forKey: .output)
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Timestamp.now()
        modifiedAt = try container.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? Timestamp.now()
        revision = try container.decodeIfPresent(Int.self, forKey: .revision) ?? 0
    }

    public func references(entryID: LibraryID) -> Bool {
        output.entryID == entryID || inputs.contains { $0.entryID == entryID }
    }

    public func references(categoryID: CategoryID) -> Bool {
        output.categoryID == categoryID || inputs.contains { $0.categoryID == categoryID }
    }
}
