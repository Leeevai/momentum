import Foundation

/// One `ProgressEngine` per version of a data file, shared by everyone in the process.
///
/// The widget extension is asked for many timelines at once: every widget on screen, and each
/// configured Goal widget on its own. Built per timeline, every one of them would hold its own
/// indexes over the whole history. The file's modification date says when the data changed.
public final class EngineCache: @unchecked Sendable {
    private let store: FileStore
    private let lock = NSLock()
    private var cached: (modification: Date, calendar: Calendar, engine: ProgressEngine)?
    private var buildCount = 0

    public init(store: FileStore) {
        self.store = store
    }

    /// The engine for the data on disk now: the one already built while the file is unchanged.
    public func engine(calendar: Calendar = .current) -> ProgressEngine {
        lock.lock()
        defer { lock.unlock() }
        let snapshot = store.loadSnapshot()
        if let cached, let modification = snapshot.modification,
           cached.modification == modification, cached.calendar == calendar {
            return cached.engine
        }
        let engine = ProgressEngine(data: snapshot.data, calendar: calendar)
        buildCount += 1
        // A file that isn't there yet has no date to key on: build afresh until it exists.
        cached = snapshot.modification.map { ($0, calendar, engine) }
        return engine
    }

    /// How many engines it has built, for tests.
    var builds: Int {
        lock.lock()
        defer { lock.unlock() }
        return buildCount
    }
}
