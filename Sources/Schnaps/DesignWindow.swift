import AppKit
@preconcurrency import ApplicationServices
@preconcurrency import ScreenCaptureKit

struct DesignWindow: Identifiable {
  let id: UInt32
  let title: String
}

/// Keep ScreenCaptureKit, WindowServer and Accessibility lookups separate. Their
/// window lists can differ, and only Accessibility can resize another app.
@MainActor
struct WindowSystem {
  struct Window {
    let pid: pid_t
    let bounds: CGRect
  }
  struct ResizableWindow {
    let bounds: CGRect
    let resize: (CGSize) -> Bool
  }

  var permission: ScreenRecordingPermission = .shared
  var shareable: @MainActor () async throws -> [DesignWindow] = {
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    let previews = Set(NSApp.windows.filter {
      $0.isVisible && $0.identifier == BrowserPreview.windowIdentifier
    }.map(\.windowNumber))
    return content.windows.filter {
      ($0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier
        || previews.contains(Int($0.windowID)))
        && $0.windowLayer == 0 && $0.frame.width > 20 && $0.frame.height > 20
    }.map {
      DesignWindow(id: $0.windowID, title: ($0.owningApplication?.applicationName ?? "Window")
        + " — " + ($0.title ?? "Untitled"))
    }
  }
  var onScreen: () -> [UInt32: Window] = {
    let list = CGWindowListCopyWindowInfo(
      [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    var windows: [UInt32: Window] = [:]
    for info in list {
      guard let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
        let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
        let dictionary = info[kCGWindowBounds as String] as? [String: Any],
        let bounds = CGRect(dictionaryRepresentation: dictionary as CFDictionary)
      else { continue }
      windows[id] = Window(pid: pid, bounds: bounds)
    }
    return windows
  }
  var trusted: () -> Bool = {
    AXIsProcessTrustedWithOptions(
      [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
  }
  var openAccessibility: @MainActor () -> Void = {
    NSWorkspace.shared.open(URL(string:
      "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
  }
  var resizable: (pid_t) -> [ResizableWindow]? = { pid in
    accessibilityWindows(for: AXUIElementCreateApplication(pid))
  }

  static func accessibilityWindows(
    for app: AXUIElement,
    read: (AXUIElement, CFString) -> CFTypeRef? = { element, key in
      var value: CFTypeRef?
      return AXUIElementCopyAttributeValue(element, key, &value) == .success ? value : nil
    },
    writeSize: @escaping (AXUIElement, AXValue) -> Bool = { window, value in
      AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) == .success
    }
  ) -> [ResizableWindow]? {
    guard let windows = read(app, kAXWindowsAttribute as CFString) as? [AXUIElement] else { return nil }
    return windows.compactMap { window in
      guard let position = read(window, kAXPositionAttribute as CFString),
        let size = read(window, kAXSizeAttribute as CFString),
        CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
      else { return nil }
      var p = CGPoint.zero
      var s = CGSize.zero
      guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &p),
        AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &s),
        p.x.isFinite, p.y.isFinite, s.width.isFinite, s.height.isFinite, s.width > 0, s.height > 0
      else { return nil }
      return ResizableWindow(bounds: CGRect(origin: p, size: s)) { proposed in
        var size = proposed
        guard let value = AXValueCreate(.cgSize, &size) else { return false }
        return writeSize(window, value)
      }
    }
  }
}

extension DesignTools {
  func refreshWindows() {
    refreshWindows { [weak self] in self?.error = $0 }
  }

  func refreshWindows(reportError: @escaping (String?) -> Void) {
    windowRefresh?.cancel()
    windowRefresh = nil
    let system = windowSystem
    system.permission.refresh()
    guard system.permission.granted else {
      availableWindows = []
      reportError("Allow Screen Recording in Settings → Permissions to list windows.")
      return
    }
    windowRefresh = Task { [weak self] in
      do {
        let windows = try await system.shareable()
        guard !Task.isCancelled, let self else { return }
        availableWindows = windows.sorted { $0.title < $1.title }
        reportError(nil)
      } catch {
        guard !Task.isCancelled else { return }
        self?.availableWindows = []
        reportError(error.localizedDescription)
      }
    }
  }

  func resizeAttachedWindow(width: Double) {
    guard width.isFinite, width >= 240, width <= 16000,
      let id = selected?.attachedWindow, let window = windowSystem.onScreen()[id]
    else {
      error = "Choose an attached window first."
      return
    }
    guard windowSystem.trusted() else {
      error = "Allow Schnaps in System Settings → Privacy & Security → Accessibility to resize another app’s window."
      windowSystem.openAccessibility()
      return
    }
    guard let windows = windowSystem.resizable(window.pid) else {
      error = "This application does not expose resizable windows."
      return
    }
    let rect = window.bounds
    let candidates = windows.filter {
      abs($0.bounds.minX - rect.minX) < 2 && abs($0.bounds.minY - rect.minY) < 2
        && abs($0.bounds.width - rect.width) < 2 && abs($0.bounds.height - rect.height) < 2
    }
    guard candidates.count == 1 else {
      error = "The selected window could not be identified unambiguously. Use Responsive Preview instead."
      return
    }
    guard candidates[0].resize(CGSize(width: width, height: rect.height)) else {
      error = "This window cannot be resized to that width."
      return
    }
    error = nil
  }
}
