import AppKit

/// Native panels share one dismissal rule. A cancelled panel can still have a URL.
@MainActor
struct FileDialogs {
    var choose: (NSSavePanel) -> URL? = { panel in
        panel.runModal() == .OK ? panel.url : nil
    }
    var confirm: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }

    func screenshotFolder(current: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: current)
        return choose(panel)
    }

    /// Limit the read itself, including when a file grows after selection.
    static func readSmallFile(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: 1_000_001) ?? Data()
        guard data.count <= 1_000_000 else { throw CocoaError(.fileReadTooLarge) }
        return data
    }
}
