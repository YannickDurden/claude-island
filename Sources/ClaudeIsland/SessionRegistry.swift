import Foundation

/// Claude Code's registry of running sessions: one `~/.claude/sessions/<pid>.json` per process.
// ponytail: undocumented internal format; hooks stay the source of truth for live status.
enum SessionRegistry {
    struct Entry: Decodable {
        let pid: Int32
        let sessionId: String
        let cwd: String
        let status: String?
        let name: String?
        let hostSessionId: String?
        /// `claude-vscode` for the VS Code extension.
        let entrypoint: String?
        /// Milliseconds since 1970.
        let updatedAt: Double?
    }

    /// Entries whose process is still alive.
    static func load() -> [Entry] {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/sessions")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Entry.self, from: Data(contentsOf: $0)) }
            .filter { kill($0.pid, 0) == 0 }
    }

    /// One `~/.claude/ide/<port>.lock` per IDE window.
    private struct IDEWindow: Decodable {
        let pid: Int32
        let workspaceFolders: [String]
    }

    /// Folder to reopen to bring forward the IDE window holding `cwd`.
    static func ideFolder(containing cwd: String) -> String? {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/ide")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return folder(containing: cwd, windows: files.filter { $0.pathExtension == "lock" }
            .compactMap { try? JSONDecoder().decode(IDEWindow.self, from: Data(contentsOf: $0)) }
            .filter { kill($0.pid, 0) == 0 }
            .map(\.workspaceFolders))
    }

    // ponytail: multi-root windows are skipped (reopening one of their folders opens a new window);
    // the session then opens in the last active window.
    static func folder(containing cwd: String, windows: [[String]]) -> String? {
        windows.compactMap { $0.count == 1 ? $0[0] : nil }
            .filter { cwd == $0 || cwd.hasPrefix($0 + "/") }
            .max { $0.count < $1.count }
    }

    /// Terminal markers from the process environment (same user, so `ps -E` may read it).
    static func terminal(of pid: Int32) -> (program: String?, focusURL: URL?) {
        let ps = Process()
        ps.executableURL = URL(filePath: "/bin/ps")
        ps.arguments = ["-E", "-ww", "-o", "command=", "-p", String(pid)]
        let pipe = Pipe()
        ps.standardOutput = pipe
        guard (try? ps.run()) != nil else { return (nil, nil) }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        func env(_ name: String) -> String? {
            (output.firstMatch(of: try! Regex(" \(name)=(\\S+)"))?.output[1].substring).map(String.init)
        }
        return (env("TERM_PROGRAM"), .warp(env("WARP_FOCUS_URL")) ?? .otty(env("OTTY_PANE_ID")))
    }
}
