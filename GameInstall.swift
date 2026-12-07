import AppKit

// Where World of Warcraft is installed.
//
// The watcher has to know this BEFORE the game starts: the canvas must exist when the client
// launches, or the client opens on the wrong display. The client can live anywhere, so the
// install is discovered, and the user can point at it by hand when discovery misses.
//
// The chosen folder is kept in a small file next to the app bundles, so the shell watcher can
// read it without going through the preferences daemon.
enum GameInstall {
    static let fileName = ".wow-span-gamedir"

    /// The path cannot be used as a game install.
    enum StoreError: LocalizedError {
        case invalidPath

        var errorDescription: String? {
            "That folder is not a World of Warcraft install. It needs a WTF folder with an Account folder inside, next to World of Warcraft.app."
        }
    }

    static var fileURL: URL {
        Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(fileName)
    }

    /// The folder that holds the client bundle and the WTF tree, or nil if this is not one.
    static func validated(_ url: URL) -> URL? {
        var root = url
        if url.pathExtension == "app" { root = url.deletingLastPathComponent() }
        let wtf = root.appendingPathComponent("WTF")
        guard FileManager.default.fileExists(atPath: wtf.appendingPathComponent("Account").path) else { return nil }
        // The game install is the client bundle, or at least the folder the game writes its
        // settings into. Anything else is somebody else's folder.
        let client = root.appendingPathComponent("World of Warcraft.app")
        let config = wtf.appendingPathComponent("Config.wtf")
        guard FileManager.default.fileExists(atPath: client.path)
                || FileManager.default.fileExists(atPath: config.path) else { return nil }
        return root
    }

    static func stored() -> URL? {
        guard let path = savedPath() else { return nil }
        return validated(URL(fileURLWithPath: path))
    }

    /// The path the user chose, whether or not it still points at an install.
    ///
    /// The Control app needs this to know that there is something to reset, even when the
    /// install it names is gone.
    static func savedPath() -> String? {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// Remember the install to use, or forget it.
    ///
    /// A path that is not an install is refused: the watcher would then point the canvas at a
    /// folder that holds no game.
    static func store(_ url: URL?) throws {
        guard let url else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        guard url.path.hasPrefix("/"), !url.path.contains("\n"), let valid = validated(url) else {
            throw StoreError.invalidPath
        }
        try (valid.path + "\n").write(to: fileURL, atomically: true, encoding: .utf8)
    }

    static func discovered() -> URL? {
        for root in candidateRoots() {
            if let valid = validated(root) { return valid }
        }
        return nil
    }

    /// The install in use: the one the user chose, otherwise the one we found.
    static func resolved() -> URL? { stored() ?? discovered() }

    private static func candidateRoots() -> [URL] {
        var roots: [URL] = []
        // Spotlight knows where the client is installed, wherever that is.
        if let output = run("/usr/bin/mdfind", ["kMDItemFSName == 'World of Warcraft.app'"]) {
            for line in output.split(separator: "\n").prefix(10) {
                roots.append(URL(fileURLWithPath: String(line)).deletingLastPathComponent())
            }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        roots.append(URL(fileURLWithPath: "/Applications"))
        roots.append(home.appendingPathComponent("Applications"))
        let games = home.appendingPathComponent("Games/World of Warcraft")
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: games.path) {
            for entry in entries { roots.append(games.appendingPathComponent(entry)) }
        }
        return roots
    }

    private static func run(_ path: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}
