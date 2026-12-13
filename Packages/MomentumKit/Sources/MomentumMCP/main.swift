// momentum-mcp: Momentum's MCP server, for Claude and other MCP clients, over stdio.
//
// Usage: momentum-mcp [--sync-folder PATH | --data PATH]
//
// By default it works through Momentum's sync folder (--sync-folder, $MOMENTUM_SYNC_FOLDER, or
// iCloud Drive/Momentum) as one more device: macOS keeps the sandboxed Mac app's own data file
// from other programs. --data (or $MOMENTUM_DATA_FILE) works on a data file directly instead.
// scripts/install-mcp.sh builds it and registers it with Claude Code.
import Foundation
import MomentumCore
import MomentumTools

func log(_ message: String) {
    FileHandle.standardError.write(Data("momentum-mcp: \(message)\n".utf8))
}

/// The value after `flag` on the command line, else the environment variable `name`.
func option(_ flag: String, env name: String) -> String? {
    let arguments = CommandLine.arguments
    if let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) {
        return (arguments[index + 1] as NSString).expandingTildeInPath
    }
    if let value = ProcessInfo.processInfo.environment[name], !value.isEmpty {
        return (value as NSString).expandingTildeInPath
    }
    return nil
}

let home = FileManager.default.homeDirectoryForCurrentUser
let support = home.appendingPathComponent("Library/Application Support/Momentum MCP", isDirectory: true)

/// This tool's device id in the sync folder, made once and kept, so it stays one device.
func deviceID() -> String {
    let file = support.appendingPathComponent("device-id")
    if let saved = try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
       UUID(uuidString: saved) != nil {
        return saved
    }
    let id = UUID().uuidString
    try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    try? id.write(to: file, atomically: true, encoding: .utf8)
    return id
}

let storage: MomentumStorage
if let path = option("--data", env: "MOMENTUM_DATA_FILE") {
    storage = FileStorage(store: FileStore(fileURL: URL(fileURLWithPath: path)))
} else {
    let folder = option("--sync-folder", env: "MOMENTUM_SYNC_FOLDER").map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Momentum", isDirectory: true)
    storage = SyncFolderStorage(folderURL: folder, deviceID: deviceID(), lockURL: support.appendingPathComponent("lock"))
}
log("using \(storage.location)")
let server = MCPServer(tools: MomentumTools(storage: storage))

// One JSON-RPC message per line in, one answer per line out.
while let line = readLine(strippingNewline: true) {
    guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
    if let answer = server.handle(line) {
        FileHandle.standardOutput.write(Data((answer + "\n").utf8))
    }
}
