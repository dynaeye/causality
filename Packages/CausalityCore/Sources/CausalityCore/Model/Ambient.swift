import Foundation

/// 旁白卡的类型。这些文字不推动剧情，只负责味道：主角的内心、宠物的碎念、环境的声响。
public enum AmbientKind: String, Codable, Sendable, CaseIterable, Hashable {
    case narration
    case inner
    case pet
    case environment
    case system

    public var displayName: String {
        switch self {
        case .narration: "旁白"
        case .inner: "内心"
        case .pet: "宠物"
        case .environment: "环境"
        case .system: "提示"
        }
    }

    public var symbolName: String {
        switch self {
        case .narration: "text.quote"
        case .inner: "brain.head.profile"
        case .pet: "pawprint"
        case .environment: "wind"
        case .system: "info.circle"
        }
    }
}

/// 激活条件能看的维度。取值是自由文字，跟玩家状态表对上即可。
public enum AmbientDimension: String, Codable, Sendable, CaseIterable, Hashable {
    case weather
    case timeOfDay
    case emotion
    case eventState
    case companion
    case location
    case custom

    public var displayName: String {
        switch self {
        case .weather: "天气"
        case .timeOfDay: "时段"
        case .emotion: "情绪"
        case .eventState: "事态"
        case .companion: "同行"
        case .location: "地点"
        case .custom: "自定义"
        }
    }
}

/// 一条激活条件：某个维度等于某个值。多个条件之间是「且」。
///
/// 取值可以写多个候选，用 `|`、`、` 或 `,` 隔开；留空表示只要这个维度有值就成立。
public struct AmbientCondition: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var dimension: AmbientDimension
    public var value: String

    public init(id: UUID = UUID(), dimension: AmbientDimension = .weather, value: String = "") {
        self.id = id
        self.dimension = dimension
        self.value = value
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        dimension = try container.decodeIfPresent(AmbientDimension.self, forKey: .dimension) ?? .custom
        value = try container.decodeIfPresent(String.self, forKey: .value) ?? ""
    }

    public var isAlways: Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 条件是否被这个维度的当前取值满足。
    public func matches(_ current: String?) -> Bool {
        let wanted = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return true }
        let actual = (current ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !actual.isEmpty else { return false }
        let candidates = wanted
            .components(separatedBy: CharacterSet(charactersIn: "|、,"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !candidates.isEmpty else { return true }
        return candidates.contains { $0.compare(actual, options: .caseInsensitive) == .orderedSame }
    }
}

/// 一张旁白卡：绑定某一个场景，按条件决定什么时候出现。
public struct AmbientLine: Codable, Sendable, Identifiable, Hashable {
    public var id: AmbientID
    /// 绑定的场景卡。旁白离开场景没有意义，所以这个字段必填。
    public var nodeID: NodeID
    public var kind: AmbientKind
    /// 说话的人。宠物、路人先在人物库里建一条就能挂上来。
    public var speakerCharacterID: CharacterID?
    /// 没建人物时用的自由署名（例如「旅店的猫」）。
    public var speakerName: String
    public var text: String
    /// 全部满足才出现；空数组表示无条件出现。
    public var conditions: [AmbientCondition]
    /// 同时命中多条时，权重大的排在前面。
    public var weight: Int
    public var isEnabled: Bool
    public var createdAt: Date
    public var modifiedAt: Date
    public var revision: Int

    public init(
        id: AmbientID = AmbientID(),
        nodeID: NodeID,
        kind: AmbientKind = .narration,
        speakerCharacterID: CharacterID? = nil,
        speakerName: String = "",
        text: String = "",
        conditions: [AmbientCondition] = [],
        weight: Int = 0,
        isEnabled: Bool = true,
        createdAt: Date = Timestamp.now(),
        modifiedAt: Date = Timestamp.now(),
        revision: Int = 0
    ) {
        self.id = id
        self.nodeID = nodeID
        self.kind = kind
        self.speakerCharacterID = speakerCharacterID
        self.speakerName = speakerName
        self.text = text
        self.conditions = conditions
        self.weight = weight
        self.isEnabled = isEnabled
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.revision = revision
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(AmbientID.self, forKey: .id)
        nodeID = try container.decode(NodeID.self, forKey: .nodeID)
        kind = try container.decodeIfPresent(AmbientKind.self, forKey: .kind) ?? .narration
        speakerCharacterID = try container.decodeIfPresent(CharacterID.self, forKey: .speakerCharacterID)
        speakerName = try container.decodeIfPresent(String.self, forKey: .speakerName) ?? ""
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        conditions = try container.decodeIfPresent([AmbientCondition].self, forKey: .conditions) ?? []
        weight = try container.decodeIfPresent(Int.self, forKey: .weight) ?? 0
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Timestamp.now()
        modifiedAt = try container.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? Timestamp.now()
        revision = try container.decodeIfPresent(Int.self, forKey: .revision) ?? 0
    }

    /// 这条旁白在当前内外状态下是否该出现。
    public func isTriggered(by context: AmbientContext) -> Bool {
        guard isEnabled else { return false }
        return conditions.allSatisfy { $0.matches(context.value(for: $0.dimension)) }
    }
}

/// 场景当下的内外状态：天气、时段、情绪、事态……缺的维度按空处理。
public struct AmbientContext: Sendable, Equatable {
    public var values: [AmbientDimension: String]

    public init(values: [AmbientDimension: String] = [:]) {
        self.values = values
    }

    public init(weather: String = "", timeOfDay: String = "", emotion: String = "", eventState: String = "") {
        values = [
            .weather: weather,
            .timeOfDay: timeOfDay,
            .emotion: emotion,
            .eventState: eventState,
        ]
    }

    public func value(for dimension: AmbientDimension) -> String? {
        let value = values[dimension] ?? ""
        return value.isEmpty ? nil : value
    }
}

/// 从工程里取旁白并按条件筛选。试玩、导出与界面预览共用这一套判定。
public enum AmbientResolver {
    public static func lines(at nodeID: NodeID, in project: StoryProject) -> [AmbientLine] {
        project.ambientLines
            .filter { $0.nodeID == nodeID }
            .sorted(by: order)
    }

    public static func matchedLines(
        at nodeID: NodeID,
        context: AmbientContext,
        in project: StoryProject
    ) -> [AmbientLine] {
        lines(at: nodeID, in: project).filter { $0.isTriggered(by: context) }
    }

    private static func order(_ lhs: AmbientLine, _ rhs: AmbientLine) -> Bool {
        if lhs.weight != rhs.weight { return lhs.weight > rhs.weight }
        return lhs.createdAt < rhs.createdAt
    }
}
