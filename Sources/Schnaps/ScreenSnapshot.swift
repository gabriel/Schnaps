import AppKit
// Older macOS SDKs do not annotate ScreenCaptureKit's async results as Sendable.
// Capture objects are consumed only on the main actor after each await.
@preconcurrency import ScreenCaptureKit
import MeasurementCore

struct ScreenSnapshot: Sendable {
    typealias Capture = @MainActor () async throws -> [CGDirectDisplayID: ScreenSnapshot]

    let image: CGImage
    let pixels: PixelBuffer
    let scaleX: CGFloat
    let scaleY: CGFloat

    func dimensions(at point: CGPoint, tolerance: Int) -> Dimensions? {
        pixels.dimensions(at: CGPoint(x: point.x * scaleX, y: point.y * scaleY), tolerance: tolerance)?
            .scaled(x: 1 / scaleX, y: 1 / scaleY)
    }

    func objectBounds(in rect: CGRect, tolerance: Int, isCancelled: () -> Bool = { false }) -> CGRect? {
        let pixelsRect = CGRect(x: rect.minX * scaleX, y: rect.minY * scaleY,
                                width: rect.width * scaleX, height: rect.height * scaleY)
        guard let result = pixels.objectBounds(in: pixelsRect, tolerance: tolerance, isCancelled: isCancelled) else { return nil }
        return CGRect(x: result.minX / scaleX, y: result.minY / scaleY,
                      width: result.width / scaleX, height: result.height / scaleY)
    }

    /// Only immutable image/geometry values cross actors. AppKit and capture objects stay on main.
    static func converting(_ image: CGImage, logicalSize: CGSize) async throws -> ScreenSnapshot? {
        try Task.checkCancellation()
        guard logicalSize.width.isFinite, logicalSize.height.isFinite,
              logicalSize.width > 0, logicalSize.height > 0 else { return nil }
        let conversion = Task.detached(priority: .userInitiated) { () throws -> ScreenSnapshot? in
            try Task.checkCancellation()
            guard let pixels = PixelBuffer(image: image) else { return nil }
            try Task.checkCancellation()
            return ScreenSnapshot(image: image, pixels: pixels,
                                  scaleX: CGFloat(image.width) / logicalSize.width,
                                  scaleY: CGFloat(image.height) / logicalSize.height)
        }
        let result = try await withTaskCancellationHandler(
            operation: { try await conversion.value }, onCancel: { conversion.cancel() })
        try Task.checkCancellation()
        return result
    }

    @MainActor static func capture() async throws -> [CGDirectDisplayID: ScreenSnapshot] {
        try await capture(includingMarks: true)
    }

    /// Even an empty measurement canvas has a hit-testable backing that darkens captured colors.
    /// Live tools also need to avoid sampling their own lines or magnifying the previous frame.
    /// Keep ordinary windows (including Schnaps previews) in the sample.
    @MainActor static func sample() async throws -> [CGDirectDisplayID: ScreenSnapshot] {
        try await capture(includingMarks: false)
    }

    @MainActor private static func capture(includingMarks: Bool) async throws -> [CGDirectDisplayID: ScreenSnapshot] {
        var excluded = Set<Int>()
        for window in NSApp.windows where window.isVisible {
            // The floating controls are still interactive above a frozen canvas.
            // Including them would leave a second toolbar behind after moving it.
            if let palette = window.delegate as? ToolOverlayController {
                excluded.insert(window.windowNumber)
                if let inspector = palette.inspectorWindow { excluded.insert(inspector.windowNumber) }
            } else if !includingMarks && (window is OverlayWindow || window is DesignPanel) {
                excluded.insert(window.windowNumber)
            }
        }
        CATransaction.flush()
        var content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        // Widen the ScreenCaptureKit ID. AppKit window numbers can be negative or outside UInt32.
        var overlays = content.windows.filter { excluded.contains(Int($0.windowID)) }
        // A new panel can already be visible in the next screenshot while missing
        // from the window list. Bound retries in case it closes during discovery.
        for _ in 0..<2 {
            guard overlays.count < excluded.count else { break }
            try await Task.sleep(for: .milliseconds(16))
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            overlays = content.windows.filter { excluded.contains(Int($0.windowID)) }
        }
        var snapshots: [CGDirectDisplayID: ScreenSnapshot] = [:]
        for screen in NSScreen.screens {
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
                  let display = content.displays.first(where: { $0.displayID == id }) else { continue }
            let config = SCStreamConfiguration()
            config.width = Int(screen.frame.width * screen.backingScaleFactor)
            config.height = Int(screen.frame.height * screen.backingScaleFactor)
            config.showsCursor = false
            config.captureResolution = .best
            let filter = SCContentFilter(display: display, excludingWindows: overlays)
            try Task.checkCancellation()
            let logicalSize = screen.frame.size
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            if let snapshot = try await converting(image, logicalSize: logicalSize) {
                snapshots[id] = snapshot
            }
        }
        return snapshots
    }
}
