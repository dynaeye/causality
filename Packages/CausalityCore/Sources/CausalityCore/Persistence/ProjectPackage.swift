import CryptoKit
import Foundation

public enum PackageError: Error, CustomStringConvertible, LocalizedError, Equatable {
    case notAPackage(String)
    case missingMetadata(String)
    case unreadableMetadata(String)
    case unsupportedSchema(found: Int, supported: Int)
    case assetWriteFailed(String)
    case conflict(expected: PackageStamp, current: PackageStamp?)
    case destinationExists(String)

    public var errorDescription: String? { description }

    public var description: String {
        switch self {
        case let .notAPackage(path): CoreText.format("不是可读的项目包：%@", path)
        case let .missingMetadata(path): CoreText.format("缺少 project.json：%@", path)
        case let .unreadableMetadata(reason): CoreText.format("project.json 无法解析：%@", reason)
        case let .unsupportedSchema(found, supported):
            CoreText.format(
                "工程包版本 %lld 比当前 App 支持的 %lld 新，请先更新 App 再打开。",
                found, supported
            )
        case let .assetWriteFailed(reason): CoreText.format("配图写入失败：%@", reason)
        case let .destinationExists(path):
            CoreText.format("目标已存在：%@", path)
        case let .conflict(expected, current):
            CoreText.format(
                "工程包已被其它程序改动（%@）。先重新打开，或另存为。",
                expected.conflictDetail(with: current)
            )
        }
    }
}

/// 工程包在某一刻的版本指纹。保存时可以带上打开时的指纹，磁盘变了就拒绝覆盖。
public struct PackageStamp: Sendable, Equatable {
    public var revision: Int
    public var modifiedAt: Date
    /// project.json 的文件修改时间。CLI / MCP 的改动不一定抬 revision，靠它兜底。
    public var fileModifiedAt: Date?
    fileprivate var contentDigest: SHA256Digest?
    fileprivate var recoveryDigest: SHA256Digest?

    public init(revision: Int, modifiedAt: Date, fileModifiedAt: Date? = nil) {
        self.revision = revision
        self.modifiedAt = modifiedAt
        self.fileModifiedAt = fileModifiedAt
    }

    public static func == (lhs: PackageStamp, rhs: PackageStamp) -> Bool {
        switch (lhs.contentDigest, rhs.contentDigest) {
        case let (.some(left), .some(right)):
            return left == right && lhs.recoveryDigest == rhs.recoveryDigest
        case (.none, .none):
            if let recovery = lhs.recoveryDigest { return recovery == rhs.recoveryDigest }
            guard rhs.recoveryDigest == nil else { return false }
            return lhs.revision == rhs.revision && lhs.modifiedAt == rhs.modifiedAt
                && lhs.fileModifiedAt == rhs.fileModifiedAt
        default:
            return false
        }
    }

    /// 给冲突提示用的一句人话。CLI / MCP 的改动常常不抬 revision，这时说文件被改写。
    public func conflictDetail(with current: PackageStamp?) -> String {
        guard let current else { return CoreText.text("磁盘上的 project.json 不见了") }
        if current.revision != revision {
            return "revision \(revision) → \(current.revision)"
        }
        return CoreText.text("磁盘上的 project.json 已被改写")
    }
}

/// 保存过程中的注入点，用于验收“写到一半退出”。
public struct SaveHooks: Sendable {
    public var beforeMetadataCommit: (@Sendable () throws -> Void)?

    public init(beforeMetadataCommit: (@Sendable () throws -> Void)? = nil) {
        self.beforeMetadataCommit = beforeMetadataCommit
    }
}

/// 一次保存做了什么。验收用例靠它判断“改一句台词时原图零写入”。
public struct SaveReport: Sendable, Equatable {
    public var packageURL: URL
    public var stamp: PackageStamp
    public var writtenAssetIDs: [AssetID]
    /// 从别的工程包复制过来的图片（另存为时）。
    public var copiedAssetIDs: [AssetID]
    public var reusedAssetIDs: [AssetID]
    public var missingAssetIDs: [AssetID]
    public var prunedAssetFileNames: [String]
    public var metadataByteCount: Int
    public var previousVersionBackedUp: Bool
}

public struct LoadedProject: Sendable {
    public var project: StoryProject
    public var packageURL: URL
    public var warnings: [String]
    public var recoveredFromPreviousVersion: Bool
    public var stamp: PackageStamp
}

public enum Digest {
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

public enum ProjectCoding {
    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Formatters.shared.withFraction.string(from: date))
        }
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = Formatters.shared.withFraction.date(from: text) {
                return date
            }
            if let date = Formatters.shared.plain.date(from: text) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: CoreText.format("无法解析时间：%@", text)
            )
        }
        return decoder
    }

    public static func encode(_ project: StoryProject) throws -> Data {
        try makeEncoder().encode(project)
    }

    public static func decode(_ data: Data) throws -> StoryProject {
        try makeDecoder().decode(StoryProject.self, from: data)
    }

    /// 时间戳格式化器只建一次。每个日期现建一个 ISO8601DateFormatter 会让打开工程慢两个数量级
    /// （500 张卡大约两千五百个日期）。ISO8601DateFormatter 可以并发读字符串。
    private final class Formatters: @unchecked Sendable {
        static let shared = Formatters()

        let withFraction: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter
        }()

        let plain: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            return formatter
        }()
    }
}

/// .causal 工程包：一个目录，含一份元数据快照与按需增量写入的图片。
public enum ProjectPackage {
    public static let fileExtension = "causal"

    public static func isProjectPackage(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == fileExtension
    }
    public static let metadataFileName = "project.json"
    public static let previousMetadataFileName = "project.previous.json"
    public static let assetsDirectoryName = "assets"
    /// 不再被引用的配图先搬到这里，保留几天再删。图片是用户的原始素材，删掉就没法恢复。
    public static let trashDirectoryName = ".trash"
    public static let trashRetentionDays = 7

    public static func metadataURL(in packageURL: URL) -> URL {
        packageURL.appendingPathComponent(metadataFileName, isDirectory: false)
    }

    public static func previousMetadataURL(in packageURL: URL) -> URL {
        packageURL.appendingPathComponent(previousMetadataFileName, isDirectory: false)
    }

    public static func assetsDirectory(in packageURL: URL) -> URL {
        packageURL.appendingPathComponent(assetsDirectoryName, isDirectory: true)
    }

    public static func assetURL(for asset: Asset, in packageURL: URL) -> URL {
        assetsDirectory(in: packageURL).appendingPathComponent(asset.fileName, isDirectory: false)
    }

    // MARK: 保存

    @discardableResult
    public static func save(
        _ project: StoryProject,
        to packageURL: URL,
        newAssetData: [AssetID: Data] = [:],
        expecting: PackageStamp? = nil,
        copyingAssetsFrom sourcePackageURL: URL? = nil,
        recordingHistory: Bool = false,
        hooks: SaveHooks = SaveHooks()
    ) throws -> SaveReport {
        try PackageLock.withExclusiveLock(at: packageURL) {
            let current = try checkedMetadata(in: packageURL, expecting: expecting)
            let previousRevision = current.flatMap { data -> Int? in
                if let expecting, expecting.contentDigest != nil {
                    return expecting.recoveryDigest == nil ? expecting.revision : nil
                }
                return (try? ProjectCoding.decode(data))?.revision
            }
            return try saveUnlocked(
                project,
                to: packageURL,
                newAssetData: newAssetData,
                copyingAssetsFrom: sourcePackageURL,
                previousMetadata: current,
                previousRevision: previousRevision,
                recordingHistory: recordingHistory,
                hooks: hooks
            )
        }
    }

    /// 导入和 MCP 另存为先写好独立包，再原子移动到目标目录。
    public static func install(
        _ project: StoryProject,
        at destination: URL,
        allowingReplacement: Bool = false,
        copyingAssetsFrom source: URL? = nil
    ) throws -> SaveReport {
        if !allowingReplacement, FileManager.default.fileExists(atPath: destination.path) {
            throw PackageError.destinationExists(destination.path)
        }
        let parent = destination.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(".causal-staging-\(UUID().uuidString)", isDirectory: true)
        do {
            var report = try saveUnlocked(
                project, to: staging, newAssetData: [:], copyingAssetsFrom: source,
                previousMetadata: nil, previousRevision: nil, recordingHistory: false, hooks: SaveHooks()
            )
            if let missing = report.missingAssetIDs.first, let asset = project.asset(missing) {
                throw PackageError.assetWriteFailed(asset.fileName)
            }
            try replacePackage(at: destination, with: staging, allowingReplacement: allowingReplacement)
            report.packageURL = destination
            return report
        } catch {
            if FileManager.default.fileExists(atPath: staging.path) {
                try? FileManager.default.trashItem(at: staging, resultingItemURL: nil)
            }
            throw error
        }
    }

    /// 包名随标题更新时，旧、新路径都要和写入互斥。
    public static func relocatePackage(from source: URL, to destination: URL, expecting: PackageStamp?) throws {
        let urls = [source, destination].map { $0.resolvingSymlinksInPath().standardizedFileURL }
            .sorted { $0.path < $1.path }
        guard urls[0] != urls[1] else { return }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw PackageError.destinationExists(destination.path)
        }
        try PackageLock.withExclusiveLock(at: urls[0]) {
            try PackageLock.withExclusiveLock(at: urls[1]) {
                try checkedMetadata(in: source, expecting: expecting)
                try FileManager.default.moveItem(at: source, to: destination)
            }
        }
    }

    /// 用一份已经写完整的包替换 `destination`。
    ///
    /// 旧包先挪到同目录的隐藏临时名，替换成功再进废纸篓；替换失败就放回原处。
    /// 草稿转正、另存为和复制工程都走这里，中途失败不会把旧包先删掉。
    public static func replacePackage(
        at destination: URL,
        with completePackage: URL,
        allowingReplacement: Bool = true
    ) throws {
        if destination.standardizedFileURL == completePackage.standardizedFileURL { return }
        try PackageLock.withExclusiveLock(at: destination) {
            try replacePackageUnlocked(at: destination, with: completePackage, allowingReplacement: allowingReplacement)
        }
    }

    private static func replacePackageUnlocked(
        at destination: URL,
        with completePackage: URL,
        allowingReplacement: Bool
    ) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        guard fileManager.fileExists(atPath: destination.path) else {
            try fileManager.moveItem(at: completePackage, to: destination)
            return
        }
        guard allowingReplacement else { throw PackageError.destinationExists(destination.path) }

        let backup = destination.deletingLastPathComponent()
            .appendingPathComponent(
                "\(destination.lastPathComponent).\(UUID().uuidString.prefix(8)).old",
                isDirectory: true
            )
        try fileManager.moveItem(at: destination, to: backup)
        do {
            try fileManager.moveItem(at: completePackage, to: destination)
        } catch {
            // 换失败：旧包放回原处，草稿和工程都不能凭空消失。
            try fileManager.moveItem(at: backup, to: destination)
            throw error
        }
        try? fileManager.trashItem(at: backup, resultingItemURL: nil)
    }

    /// 磁盘上当前版本的指纹。恢复版本同时记录主文件与备份的内容。
    public static func stamp(in packageURL: URL) -> PackageStamp? {
        let url = metadataURL(in: packageURL)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try? Data(contentsOf: url)
        if let data, let project = try? ProjectCoding.decode(data) {
            return makeStamp(for: data, project: project, at: url)
        }
        guard let backup = try? Data(contentsOf: previousMetadataURL(in: packageURL)),
              let project = try? ProjectCoding.decode(backup) else {
            return nil
        }
        return makeStamp(for: data, project: project, at: url, backup: backup)
    }

    private static func makeStamp(for data: Data?, project: StoryProject, at url: URL, backup: Data? = nil) -> PackageStamp {
        let fileModifiedAt = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate
        var stamp = PackageStamp(
            revision: project.revision,
            modifiedAt: project.modifiedAt,
            fileModifiedAt: fileModifiedAt
        )
        stamp.contentDigest = data.map { SHA256.hash(data: $0) }
        stamp.recoveryDigest = backup.map { SHA256.hash(data: $0) }
        return stamp
    }

    /// 锁内读取并比较同一份字节，正文越长也无需为了冲突检查再次解码。
    @discardableResult
    static func checkedMetadata(in packageURL: URL, expecting: PackageStamp?) throws -> Data? {
        let url = metadataURL(in: packageURL)
        let data = try? Data(contentsOf: url)
        guard let expecting else { return data }
        if let recovery = expecting.recoveryDigest {
            if FileManager.default.fileExists(atPath: url.path),
               data.map({ SHA256.hash(data: $0) }) == expecting.contentDigest,
               let backup = try? Data(contentsOf: previousMetadataURL(in: packageURL)),
               SHA256.hash(data: backup) == recovery { return data }
        } else if let digest = expecting.contentDigest {
            if let data, SHA256.hash(data: data) == digest { return data }
        } else if let data, let project = try? ProjectCoding.decode(data) {
            let current = makeStamp(for: data, project: project, at: url)
            if current.revision == expecting.revision, current.modifiedAt == expecting.modifiedAt,
               current.fileModifiedAt == expecting.fileModifiedAt { return data }
        }
        throw PackageError.conflict(expected: expecting, current: stamp(in: packageURL))
    }

    /// 真正落盘。调用方要先拿到 `PackageLock`。
    private static func saveUnlocked(
        _ project: StoryProject,
        to packageURL: URL,
        newAssetData: [AssetID: Data],
        copyingAssetsFrom sourcePackageURL: URL?,
        previousMetadata: Data?,
        previousRevision: Int?,
        recordingHistory: Bool,
        hooks: SaveHooks
    ) throws -> SaveReport {
        let fileManager = FileManager.default
        let assetsURL = assetsDirectory(in: packageURL)
        try fileManager.createDirectory(at: assetsURL, withIntermediateDirectories: true)

        var written: [AssetID] = []
        var copied: [AssetID] = []
        var reused: [AssetID] = []
        var missing: [AssetID] = []
        let copySource = sourcePackageURL.flatMap { source in
            source.standardizedFileURL == packageURL.standardizedFileURL ? nil : source
        }

        for asset in project.assets.sorted(by: { $0.id.rawValue.uuidString < $1.id.rawValue.uuidString }) {
            let destination = assetURL(for: asset, in: packageURL)
            if fileManager.fileExists(atPath: destination.path), sizeMatches(asset, at: destination) {
                reused.append(asset.id)
                continue
            }
            if let data = newAssetData[asset.id] {
                do {
                    try data.write(to: destination, options: .atomic)
                } catch {
                    throw PackageError.assetWriteFailed("\(asset.fileName)：\(error.localizedDescription)")
                }
                written.append(asset.id)
                continue
            }
            // 另存为：包里已有的图片从原包复制过来，别只留下一条断掉的引用。
            if let copySource, copyAsset(asset, from: copySource, to: destination) {
                copied.append(asset.id)
                continue
            }
            if try restoreArchivedAsset(asset, in: packageURL) {
                copied.append(asset.id)
                continue
            }
            missing.append(asset.id)
        }

        // 图片先落盘，元数据最后提交：提交前退出，磁盘上仍是上一版完整工程。
        try hooks.beforeMetadataCommit?()

        var stored = project
        ProjectMigration.upgrade(&stored)
        let metadataData = try ProjectCoding.encode(stored)
        let metadataURL = metadataURL(in: packageURL)

        // 从损坏的主文件恢复后，保留已经验证过的上一版。
        let historyDirectory = ProjectHistory.directory(in: packageURL)
        let changed = previousMetadata != metadataData
        var snapshot: URL?
        var backedUp = false
        if let previousMetadata, let previousRevision {
            if recordingHistory, changed {
                snapshot = try ProjectHistory.stageSnapshot(previousMetadata, revision: previousRevision, in: historyDirectory)
            }
            backedUp = (try? previousMetadata.write(to: previousMetadataURL(in: packageURL), options: .atomic)) != nil
        }
        do {
            try metadataData.write(to: metadataURL, options: .atomic)
        } catch {
            if let snapshot { ProjectHistory.discardStagedSnapshot(snapshot, in: historyDirectory) }
            throw PackageError.unreadableMetadata(error.localizedDescription)
        }
        if changed {
            ProjectHistory.finishSave(in: packageURL, pruningHistory: recordingHistory)
        }

        let pruned = pruneOrphanAssets(in: packageURL, keeping: Set(project.assets.map(\.fileName)))

        return SaveReport(
            packageURL: packageURL,
            stamp: makeStamp(for: metadataData, project: stored, at: metadataURL),
            writtenAssetIDs: written,
            copiedAssetIDs: copied,
            reusedAssetIDs: reused,
            missingAssetIDs: missing,
            prunedAssetFileNames: pruned,
            metadataByteCount: metadataData.count,
            previousVersionBackedUp: backedUp
        )
    }

    // MARK: 读取

    public static func load(from packageURL: URL) throws -> LoadedProject {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: packageURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw PackageError.notAPackage(packageURL.path)
        }

        let metadataURL = metadataURL(in: packageURL)
        guard fileManager.fileExists(atPath: metadataURL.path) else {
            throw PackageError.missingMetadata(packageURL.path)
        }

        var warnings: [String] = []
        var recovered = false

        let current = try? Data(contentsOf: metadataURL)
        var backup: Data?
        var project: StoryProject
        do {
            guard let current else { throw PackageError.unreadableMetadata(metadataURL.path) }
            project = try ProjectCoding.decode(current)
        } catch {
            let previousURL = previousMetadataURL(in: packageURL)
            guard let previous = try? Data(contentsOf: previousURL),
                  let recoveredProject = try? ProjectCoding.decode(previous) else {
                throw PackageError.unreadableMetadata(error.localizedDescription)
            }
            warnings.append(CoreText.text("project.json 损坏，已回退到上一版本。"))
            recovered = true
            backup = previous
            project = recoveredProject
        }

        guard project.schemaVersion <= StoryProject.currentSchemaVersion else {
            throw PackageError.unsupportedSchema(
                found: project.schemaVersion,
                supported: StoryProject.currentSchemaVersion
            )
        }
        let stamp = makeStamp(for: current, project: project, at: metadataURL, backup: backup)

        if let note = ProjectMigration.warning(
            found: project.schemaVersion,
            current: StoryProject.currentSchemaVersion
        ) {
            warnings.append(note)
            ProjectMigration.upgrade(&project)
        }

        warnings.append(contentsOf: ProjectValidator.issues(in: project))

        for asset in project.assets where !fileManager.fileExists(atPath: assetURL(for: asset, in: packageURL).path) {
            warnings.append("配图文件缺失：\(asset.fileName)")
        }

        return LoadedProject(
            project: project,
            packageURL: packageURL,
            warnings: warnings,
            recoveredFromPreviousVersion: recovered,
            stamp: stamp
        )
    }

    // MARK: 内部

    /// 把原包里的一张图复制进新包。源文件缺失或大小对不上就不复制，留给报告说。
    private static func copyAsset(_ asset: Asset, from sourcePackageURL: URL, to destination: URL) -> Bool {
        let fileManager = FileManager.default
        let source = assetURL(for: asset, in: sourcePackageURL)
        guard fileManager.fileExists(atPath: source.path), sizeMatches(asset, at: source) else { return false }
        do {
            try fileManager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try fileManager.copyItem(at: source, to: destination)
            return true
        } catch {
            return false
        }
    }

    private static func sizeMatches(_ asset: Asset, at url: URL) -> Bool {
        guard let expected = asset.byteCount else { return true }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int else {
            return false
        }
        return size == expected
    }

    /// 兼容此前已经搬入包内回收目录的素材。复制完成后才允许恢复元数据。
    private static func restoreArchivedAsset(_ asset: Asset, in packageURL: URL) throws -> Bool {
        let manager = FileManager.default
        let trash = assetsDirectory(in: packageURL).appendingPathComponent(trashDirectoryName, isDirectory: true)
        let archives = (try? manager.contentsOfDirectory(atPath: trash.path)) ?? []
        let destination = assetURL(for: asset, in: packageURL)
        for archive in archives.sorted(by: >) {
            let candidate = trash.appendingPathComponent(archive, isDirectory: true).appendingPathComponent(asset.fileName)
            guard manager.fileExists(atPath: candidate.path), sizeMatches(asset, at: candidate),
                  let bytes = try? Data(contentsOf: candidate) else { continue }
            if let hash = asset.sha256, hash.count == 64, Digest.sha256Hex(bytes) != hash.lowercased() {
                continue
            }
            try bytes.write(to: destination, options: .atomic)
            return true
        }
        return false
    }

    static func restoreMetadata(_ data: Data, in packageURL: URL) throws -> StoryProject {
        let project = try ProjectCoding.decode(data)
        for asset in project.assets {
            let url = assetURL(for: asset, in: packageURL)
            if FileManager.default.fileExists(atPath: url.path), sizeMatches(asset, at: url) { continue }
            guard try restoreArchivedAsset(asset, in: packageURL) else {
                throw PackageError.assetWriteFailed(asset.fileName)
            }
        }
        try data.write(to: metadataURL(in: packageURL), options: .atomic)
        return project
    }

    private struct AssetManifest: Decodable {
        struct Entry: Decodable { let fileName: String }
        let assets: [Entry]?
    }

    private static func historicalAssetNames(in packageURL: URL) -> Set<String> {
        let decoder = JSONDecoder()
        var names: Set<String> = []
        for url in ProjectHistory.assetMetadataURLs(in: packageURL) + [metadataURL(in: packageURL)] {
            guard let data = try? Data(contentsOf: url),
                  let assets = try? decoder.decode(AssetManifest.self, from: data).assets else { continue }
            names.formUnion(assets.map(\.fileName))
        }
        return names
    }

    /// 把不再引用的配图搬进 `assets/.trash/<时间戳>/`，而不是直接删除。
    private static func pruneOrphanAssets(in packageURL: URL, keeping fileNames: Set<String>) -> [String] {
        let fileManager = FileManager.default
        let assetsURL = assetsDirectory(in: packageURL)
        guard let contents = try? fileManager.contentsOfDirectory(atPath: assetsURL.path) else { return [] }
        let orphans = contents.filter { !fileNames.contains($0) && !$0.hasPrefix(".") }
        guard !orphans.isEmpty else { return [] }
        let previous = try? Data(contentsOf: previousMetadataURL(in: packageURL))
        let manifest = previous.flatMap { try? JSONDecoder().decode(AssetManifest.self, from: $0) }
        let previousNames = Set(manifest?.assets?.map(\.fileName) ?? [])
        let eligible = orphans.filter { !previousNames.contains($0) }
        guard !eligible.isEmpty else { return [] }

        let stamp = "\(trashStampFormatter.string(from: Date()))-\(UUID().uuidString)"
        let trashURL = assetsURL
            .appendingPathComponent(trashDirectoryName, isDirectory: true)
            .appendingPathComponent(stamp, isDirectory: true)
        try? fileManager.createDirectory(at: trashURL, withIntermediateDirectories: true)

        var removed: [String] = []
        for name in eligible {
            let source = assetsURL.appendingPathComponent(name)
            let destination = trashURL.appendingPathComponent(name)
            if (try? fileManager.moveItem(at: source, to: destination)) != nil {
                removed.append(name)
            }
        }
        return removed.sorted()
    }

    /// 清掉回收站里超过保留期的目录。启动或保存时顺手跑一次。
    @discardableResult
    public static func purgeAssetTrash(in packageURL: URL, olderThan days: Int = trashRetentionDays) -> Int {
        guard FileManager.default.fileExists(atPath: packageURL.path) else { return 0 }
        return (try? PackageLock.withExclusiveLock(at: packageURL) {
            purgeAssetTrashUnlocked(in: packageURL, olderThan: days)
        }) ?? 0
    }

    private static func purgeAssetTrashUnlocked(in packageURL: URL, olderThan days: Int) -> Int {
        let fileManager = FileManager.default
        let trashURL = assetsDirectory(in: packageURL).appendingPathComponent(trashDirectoryName, isDirectory: true)
        guard let entries = try? fileManager.contentsOfDirectory(
            at: trashURL,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return 0 }

        let deadline = Date().addingTimeInterval(-Double(days) * 86_400)
        let protected = historicalAssetNames(in: packageURL)
        var purged = 0
        for entry in entries {
            let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            guard modified < deadline,
                  let names = try? fileManager.contentsOfDirectory(atPath: entry.path),
                  protected.isDisjoint(with: names) else { continue }
            if (try? fileManager.removeItem(at: entry)) != nil {
                purged += 1
            }
        }
        return purged
    }

    private static let trashStampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()
}
