import Foundation
import Testing
@testable import MomentumCore

/// The widget extension reads the data for many widgets at once; it should hold one copy.
struct SharedLoadTests {
    private func makeFile(goals: [Goal]) throws -> (url: URL, folder: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("momentum-shared-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("data.json")
        FileStore(fileURL: url).replace(with: AppData(goals: goals))
        return (url, folder)
    }

    @Test("Reads that arrive together decode the file once")
    func concurrentReadsDecodeOnce() async throws {
        let (url, folder) = try makeFile(goals: [checkInGoal(), timeGoal()])
        defer { try? FileManager.default.removeItem(at: folder) }
        // A fresh store, as in a widget process that has read nothing yet.
        let store = FileStore(fileURL: url)
        let counts = await withTaskGroup(of: Int.self) { group in
            for _ in 0..<16 { group.addTask { store.load().goals.count } }
            return await group.reduce(into: [Int]()) { $0.append($1) }
        }
        #expect(counts == Array(repeating: 2, count: 16))
        #expect(store.decodeCount == 1)
    }
}
