import AppKit
import Combine
@preconcurrency import ScreenCaptureKit

@MainActor
final class ScreenRecordingPermission: ObservableObject {
    static let shared = ScreenRecordingPermission()
    private static let requestedKey = "screenRecordingPermissionRequested"
    private let defaults: UserDefaults
    private let preflight: () -> Bool
    private let requestAccess: @MainActor () async throws -> Void
    private let open: (URL) -> Void
    @Published private(set) var granted: Bool
    @Published private(set) var requesting = false
    @Published private(set) var hasRequested: Bool

    init(defaults: UserDefaults = .standard,
         preflight: @escaping () -> Bool = CGPreflightScreenCaptureAccess,
         requestAccess: @escaping @MainActor () async throws -> Void = {
             // ScreenCaptureKit registers the app with the system consent prompt.
             _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
         },
         open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.defaults = defaults
        self.preflight = preflight
        self.requestAccess = requestAccess
        self.open = open
        granted = preflight()
        hasRequested = defaults.bool(forKey: Self.requestedKey)
    }

    var buttonTitle: String {
        granted || hasRequested ? "Open Screen Recording Settings…" : "Allow Screen Recording…"
    }

    func refresh() { granted = preflight() }

    func request() async {
        guard !requesting else { return }
        requesting = true
        hasRequested = true
        defaults.set(true, forKey: Self.requestedKey)
        defer { requesting = false }
        do {
            try await requestAccess()
            granted = true
        } catch {
            refresh()
        }
        // Declining consent leaves the user in the app. Settings opens only on request.
    }

    /// Switching tools can cancel the activation while macOS finishes processing consent.
    func requestForTool(_ activate: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task {
            guard !Task.isCancelled, !requesting else { return }
            await request()
            if !Task.isCancelled && granted { activate() }
        }
    }

    func openSettings() {
        open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
}
