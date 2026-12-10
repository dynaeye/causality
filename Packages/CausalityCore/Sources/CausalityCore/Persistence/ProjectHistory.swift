import Foundation

/// 工程包的历史快照。
///
/// 每次写入前先把当前的 `project.json` 存进包内 `history/`，`undo` 就是把最近一份写回去。
/// 快照只放元数据（图片在 `assets/` 里按内容去重，回退时不需要重写）。
public struct SnapshotEntry: Codable, Sendable, Equatable, Identifiable {
    /// 快照文件名去掉扩展名，恢复时用它定位。
    public var id: String
    public var title: String
    public var revision: Int
    public var savedAt: Date
    public var byteCount: Int

    public init(id: String, title: String, revision: Int, savedAt: Date, byteCount: Int) {
        self.id = id
        self.title = title
        self.revision = revision
        self.savedAt = savedAt
        self.byteCount = byteCount
    }
}

public enum ProjectHistory {
    public static let directoryName = "history"
    /// 一个包最多留多少份快照，超过就丢最旧的。
    public static let limit = 20

    public static func directory(in packageURL: URL) -> URL {
        packageURL.appendingPathComponent(directoryName, isDirectory: true)
    }

    /// 改动之前调用：把磁盘上当前的 `project.json` 存一份。
    /// 内容与最新一份快照相同时不重复存。
    @discardableResult
    public static func snapshotCurrent(in packageURL: URL) throws -> SnapshotEntry? {
        guard FileManager.default.fileExists(atPath: ProjectPackage.metadataURL(in: packageURL).path) else { return nil }
        return try PackageLock.withExclusiveLock(at: packageURL) {
            guard let data = try? Data(contentsOf: ProjectPackage.metadataURL(in: packageURL)) else { return nil }
            let project = try ProjectCoding.decode(data)
            let staged = try stageSnapshot(data, revision: project.revision, in: directory(in: packageURL))
            if staged != nil { finishSave(in: packageURL) }
            return try latest(in: packageURL)
        }
    }

    /// 在持有包锁时调用。写主文件失败时可以收回本次新增的快照。
    static func stageSnapshot(_ data: Data, revision: Int, in dir: URL) throws -> URL? {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let latest = snapshotURLs(in: dir).first
        if let latest, (try? Data(contentsOf: latest)) == data { return nil }
        // 即使连续写在同一毫秒内，新快照也必须排在栈顶。
        let previousTime = latest.flatMap { stampFormatter.date(from: String($0.lastPathComponent.prefix(19))) }
        let time = max(Date(), previousTime?.addingTimeInterval(0.001) ?? .distantPast)
        let name = "\(stampFormatter.string(from: time))-r\(revision)"
        let url = dir.appendingPathComponent(name + ".json")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func discardStagedSnapshot(_ snapshot: URL, in directory: URL) {
        guard snapshot.deletingLastPathComponent().path == directory.path else { return }
        try? FileManager.default.removeItem(at: snapshot)
    }

    static func finishSave(in packageURL: URL, pruningHistory: Bool = true) {
        clearRedoUnlocked(in: packageURL)
        if pruningHistory { pruneUnlocked(in: packageURL) }
    }

    /// 新的在前。
    public static func list(in packageURL: URL) throws -> [SnapshotEntry] {
        list(inDirectory: directory(in: packageURL))
    }

    /// redo 栈，新的在前。
    public static func redoList(in packageURL: URL) throws -> [SnapshotEntry] {
        list(inDirectory: redoDirectory(in: packageURL))
    }

    public static func redoDirectory(in packageURL: URL) -> URL {
        directory(in: packageURL).appendingPathComponent("redo", isDirectory: true)
    }

    public static func clearRedo(in packageURL: URL) {
        guard FileManager.default.fileExists(atPath: redoDirectory(in: packageURL).path) else { return }
        try? PackageLock.withExclusiveLock(at: packageURL) { clearRedoUnlocked(in: packageURL) }
    }

    private static func clearRedoUnlocked(in packageURL: URL) {
        try? FileManager.default.removeItem(at: redoDirectory(in: packageURL))
    }

    private static func snapshotURLs(in dir: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.hasSuffix(".json") }.sorted(by: >).map { dir.appendingPathComponent($0) }
    }

    private static func list(inDirectory dir: URL) -> [SnapshotEntry] {
        snapshotURLs(in: dir).compactMap(snapshotEntry)
    }

    private static func snapshotEntry(at url: URL) -> SnapshotEntry? {
        guard let data = try? Data(contentsOf: url),
              let project = try? ProjectCoding.decode(data) else { return nil }
        return SnapshotEntry(
            id: url.deletingPathExtension().lastPathComponent,
            title: project.title,
            revision: project.revision,
            savedAt: fileDate(url) ?? project.modifiedAt,
            byteCount: data.count
        )
    }

    static func assetMetadataURLs(in packageURL: URL) -> [URL] {
        [ProjectPackage.previousMetadataURL(in: packageURL)]
            + snapshotURLs(in: directory(in: packageURL))
            + snapshotURLs(in: redoDirectory(in: packageURL))
    }

    /// 把某一份快照写回 `project.json`，并删掉它和比它新的快照。
    @discardableResult
    public static func restore(_ id: String, in packageURL: URL) throws -> StoryProject {
        try PackageLock.withExclusiveLock(at: packageURL) {
            try restoreUnlocked(id, in: packageURL)
        }
    }

    private static func restoreUnlocked(_ id: String, in packageURL: URL) throws -> StoryProject {
        let dir = directory(in: packageURL)
        let url = dir.appendingPathComponent(id + ".json")
        let data = try Data(contentsOf: url)
        let project = try ProjectPackage.restoreMetadata(data, in: packageURL)

        for entry in try list(in: packageURL) where entry.id >= id {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(entry.id + ".json"))
        }
        return project
    }

    /// 最近一份快照，没有就返回 nil。
    public static func latest(in packageURL: URL) throws -> SnapshotEntry? {
        snapshotURLs(in: directory(in: packageURL)).lazy.compactMap(snapshotEntry).first
    }

    /// 撤回最近 `steps` 步，返回每一份被写回的快照。撤回前把当前状态压进 redo 栈。
    @discardableResult
    public static func undo(steps: Int, in packageURL: URL, expecting: PackageStamp? = nil) throws -> [SnapshotEntry] {
        guard expecting != nil || FileManager.default.fileExists(atPath: packageURL.path) else { return [] }
        return try PackageLock.withExclusiveLock(at: packageURL) {
            try ProjectPackage.checkedMetadata(in: packageURL, expecting: expecting)
            var restored: [SnapshotEntry] = []
            let dir = redoDirectory(in: packageURL)
            for _ in 0..<max(1, steps) {
                guard let latest = try latest(in: packageURL) else { break }
                let staged = try stageCurrent(in: packageURL, to: dir)
                do {
                    _ = try restoreUnlocked(latest.id, in: packageURL)
                } catch {
                    if let staged { discardStagedSnapshot(staged, in: dir) }
                    throw error
                }
                restored.append(latest)
            }
            return restored
        }
    }

    /// 撤回前留一份前进状态。连续撤回时内容相同就不重复压栈。
    @discardableResult
    public static func recordRedoPoint(in packageURL: URL) -> SnapshotEntry? {
        guard FileManager.default.fileExists(atPath: packageURL.path) else { return nil }
        return try? PackageLock.withExclusiveLock(at: packageURL) {
            let dir = redoDirectory(in: packageURL)
            _ = try stageCurrent(in: packageURL, to: dir)
            return snapshotURLs(in: dir).lazy.compactMap(snapshotEntry).first
        }
    }

    private static func stageCurrent(in packageURL: URL, to dir: URL) throws -> URL? {
        guard let data = try? Data(contentsOf: ProjectPackage.metadataURL(in: packageURL)),
              let project = try? ProjectCoding.decode(data) else { return nil }
        return try stageSnapshot(data, revision: project.revision, in: dir)
    }

    /// 重做 `steps` 步：把当前状态压回普通历史，再把 redo 栈顶写回。
    @discardableResult
    public static func redo(steps: Int, in packageURL: URL, expecting: PackageStamp? = nil) throws -> [SnapshotEntry] {
        guard expecting != nil || FileManager.default.fileExists(atPath: packageURL.path) else { return [] }
        return try PackageLock.withExclusiveLock(at: packageURL) {
            try ProjectPackage.checkedMetadata(in: packageURL, expecting: expecting)
            var redone: [SnapshotEntry] = []
            let dir = directory(in: packageURL)
            for _ in 0..<max(1, steps) {
                guard let latest = snapshotURLs(in: redoDirectory(in: packageURL)).lazy.compactMap(snapshotEntry).first else { break }
                let url = redoDirectory(in: packageURL).appendingPathComponent(latest.id + ".json")
                let data = try Data(contentsOf: url)
                let staged = try stageCurrent(in: packageURL, to: dir)
                do {
                    _ = try ProjectPackage.restoreMetadata(data, in: packageURL)
                } catch {
                    if let staged { discardStagedSnapshot(staged, in: dir) }
                    throw error
                }
                try? FileManager.default.removeItem(at: url)
                pruneUnlocked(in: packageURL)
                redone.append(latest)
            }
            return redone
        }
    }

    public static func prune(in packageURL: URL) {
        guard FileManager.default.fileExists(atPath: directory(in: packageURL).path) else { return }
        try? PackageLock.withExclusiveLock(at: packageURL) { pruneUnlocked(in: packageURL) }
    }

    private static func pruneUnlocked(in packageURL: URL) {
        for snapshot in snapshotURLs(in: directory(in: packageURL)).dropFirst(limit) {
            try? FileManager.default.removeItem(at: snapshot)
        }
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter
    }()

    private static func fileDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))
            .flatMap { $0[.creationDate] as? Date }
    }
}
