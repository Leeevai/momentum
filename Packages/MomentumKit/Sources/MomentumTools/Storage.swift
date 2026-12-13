import Foundation
import MomentumCore

/// Where the tools read and change Momentum's data.
public protocol MomentumStorage: Sendable {
    /// Where the data is, for messages.
    var location: String { get }
    /// The data as it is now.
    func read() throws -> AppData
    /// Applies `change` to the latest data and saves it, stamped for sync. Returns the data before
    /// and after; equal when the change made no difference, and then nothing is saved.
    @discardableResult
    func change(_ change: (inout AppData) -> Void) throws -> (before: AppData, after: AppData)
}

/// The data file itself, through `FileStore`, as the widgets and Siri write it. For a Momentum
/// whose file other programs may open: not the sandboxed Mac app's, which macOS keeps to itself.
public struct FileStorage: MomentumStorage {
    public let store: FileStore

    public init(store: FileStore) {
        self.store = store
    }

    public var location: String { store.fileURL.path }

    public func read() throws -> AppData {
        guard FileManager.default.fileExists(atPath: store.fileURL.path) else {
            throw ToolError("Momentum's data file isn't at \(store.fileURL.path). Open Momentum once, or pass its path with --data.")
        }
        guard FileManager.default.isReadableFile(atPath: store.fileURL.path) else {
            throw ToolError("macOS doesn't let this program read \(store.fileURL.path). Use the sync folder instead (--sync-folder).")
        }
        guard !store.isUnreadable else {
            throw ToolError("Momentum's data file can't be read by this version (damaged, or written by a newer Momentum). Nothing was changed.")
        }
        return store.load()
    }

    public func change(_ change: (inout AppData) -> Void) throws -> (before: AppData, after: AppData) {
        _ = try read()
        let result = store.transform(change)
        return (result.before, result.after)
    }
}

/// Momentum's sync folder, as one more device: it merges every device's copy, as the apps do,
/// and saves its own copy there, which the apps merge in turn. It works whether the Mac app is
/// open or not, reaches the iPhone and the watch through the sync service, and never opens the
/// app's sandboxed container.
public final class SyncFolderStorage: MomentumStorage {
    let folder: SyncFolder
    let deviceName: String
    let lockURL: URL
    let clock: @Sendable () -> Date

    public static let platform = "Claude"

    /// `deviceID` names this copy in the folder; keep it the same from run to run. `lockURL` is a
    /// file only this tool uses, so two of it running at once take turns.
    public init(folderURL: URL, deviceID: String, deviceName: String = "Claude", lockURL: URL,
                clock: @escaping @Sendable () -> Date = { Date() }) {
        folder = SyncFolder(url: folderURL, deviceID: deviceID)
        self.deviceName = deviceName
        self.lockURL = lockURL
        self.clock = clock
    }

    public var location: String { folder.url.path }

    public func read() throws -> AppData {
        guard FileManager.default.fileExists(atPath: folder.url.path) else {
            throw ToolError("There's no sync folder at \(folder.url.path). Turn on sync in Momentum's settings, or pass the folder with --sync-folder.")
        }
        let now = clock()
        let own = try ownCopy()
        let look = folder.look(since: [:], now: now, startingFresh: own == nil)
        if let device = look.newer.values.first {
            throw ToolError("\(device) uses a newer version of Momentum's data. Update this tool (scripts/install-mcp.sh) before changing anything.")
        }
        guard own != nil || !look.envelopes.isEmpty else {
            throw ToolError("The sync folder has no device's copy yet. Open Momentum with sync on first.")
        }
        return look.envelopes.reduce(own ?? AppData()) { SyncMerge.merge($0, $1.data) }
    }

    public func change(_ change: (inout AppData) -> Void) throws -> (before: AppData, after: AppData) {
        try withLock {
            let before = try read()
            var after = before
            change(&after)
            guard after != before else { return (before, after) }
            let now = clock()
            SyncStamper.stamp(&after, from: before, at: now)
            try folder.write(SyncEnvelope(deviceID: folder.deviceID, deviceName: deviceName, platform: Self.platform,
                                          savedAt: now, data: after))
            return (before, after)
        }
    }

    /// This tool's own copy, if it has saved one.
    private func ownCopy() throws -> AppData? {
        guard FileManager.default.fileExists(atPath: folder.ownFileURL.path) else { return nil }
        switch folder.read(folder.ownFileURL, now: clock()) {
        case .read(let envelope), .stale(let envelope): return envelope.data
        case .newer: throw ToolError("This tool's own copy is in a newer data format. Update it with scripts/install-mcp.sh.")
        case .unreadable: throw ToolError("This tool's copy in the sync folder can't be read right now. Try again in a moment.")
        }
    }

    /// Runs `body` holding an exclusive lock on `lockURL`.
    private func withLock<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: lockURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        guard descriptor >= 0 else { throw ToolError("Couldn't open the lock file \(lockURL.path).") }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else { throw ToolError("Couldn't lock \(lockURL.path).") }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }
}
