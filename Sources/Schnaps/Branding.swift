import AppKit

@MainActor
enum AppBranding {
    static func icon(dark: Bool, in bundle: Bundle = .main) -> NSImage? {
        let name = dark ? "Schnaps-Mark-Dark" : "Schnaps-Mark"
        guard let url = bundle.url(forResource: name, withExtension: "icns") else { return nil }
        return NSImage(contentsOf: url)
    }

    private static var appearanceObservation: NSKeyValueObservation?

    static func installIcon() {
        // Use the transparent brand mark wherever we control the icon, including
        // the running Dock icon on macOS 26. System-owned surfaces may add chrome.
        updateDockIcon()
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { _, _ in
            Task { @MainActor in updateDockIcon() }
        }
    }

    static func updateDockIcon(in bundle: Bundle = .main) {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        guard let dockIcon = icon(dark: dark, in: bundle) else { return }
        NSApp.applicationIconImage = dockIcon
    }
}
