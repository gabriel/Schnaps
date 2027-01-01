import AppKit
import Testing
@testable import Schnaps

@MainActor @Test func statusTracksVisibleToolsAndMeasurementPrioritySynchronously() throws {
    let suite = "Schnaps.Status.Tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let tools = DesignTools(defaults: defaults)
    let status = MenuBarStatus(designTools: tools)
    #expect(status.state == .idle)
    tools.markers = [DesignMarker(tool: .ruler, display: 0)]
    #expect(status.state == .idle) // A saved, hidden layout isn't active.
    tools.visible = true
    #expect(status.state == .marksVisible)
    status.measurementChanged(.findDimensions)
    #expect(status.state == .findDimensions)
    tools.hide()
    #expect(status.state == .findDimensions)
    status.measurementChanged(.area)
    #expect(status.state == .measureArea)
    tools.crosshair = true
    #expect(status.state == .measureArea)
    status.measurementChanged(nil)
    #expect(status.state == .marksVisible)
    tools.crosshair = false
    #expect(status.state == .idle)
    tools.loupe = true
    #expect(status.state == .marksVisible)
    tools.loupe = false
    tools.visible = true
    #expect(status.state == .marksVisible)
    _ = tools.dismissLastTool()
    #expect(status.state == .idle) // Last Escape updates immediately, despite willSet publishers.
    tools.editing = true
    #expect(status.state == .idle)
}

@MainActor @Test func statusNoticesExpireIndependentlyOfTheToolAndNeverCrossSessions() async throws {
    let suite = "Schnaps.Status.Tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let tools = DesignTools(defaults: defaults)
    let status = MenuBarStatus(designTools: tools)
    let copied = MeasurementNotice("Copied", detail: "width: 123px\nheight: 45px", kind: .success)
    let error = MeasurementNotice("Screenshot failed", detail: "No access", kind: .warning)
    status.measurementChanged(.area)
    status.show(copied, for: .zero)
    status.show(error)
    await Task.yield()
    #expect(status.notice == error)
    #expect(status.lastNotice == error)
    #expect(status.state == .measureArea)

    status.show(copied, for: .zero)
    for _ in 0..<100 where status.notice != nil { try await Task.sleep(for: .milliseconds(5)) }
    #expect(status.notice == nil)
    #expect(status.lastNotice == copied)
    #expect(status.state == .measureArea)
    status.measurementChanged(.findDimensions)
    #expect(status.notice == nil && status.lastNotice == nil)
    status.show(error)
    status.measurementChanged(nil)
    #expect(status.state == .idle)
    #expect(status.notice == nil && status.lastNotice == nil)
    status.show(MeasurementNotice("Screenshot saved", kind: .success))
    tools.loupe = true
    #expect(status.state == .marksVisible && status.notice == nil)
}

@MainActor @Test func splitCaliperHasFourDistinctTemplateMasksAtBothDisplayScales() throws {
    for scale in [1, 2] {
        let size = 22 * scale
        var masks = Set<Data>()
        for state in MenuBarIconState.allCases {
            let image = MenuBarIcon.image(for: state, development: false)
            #expect(image.isTemplate && image.size == NSSize(width: 22, height: 22))
            let context = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            image.draw(in: NSRect(x: 0, y: 0, width: 22, height: 22))
            NSGraphicsContext.restoreGraphicsState()
            let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
            let alpha = Data((0..<(size * size)).map { pixels[$0 * 4 + 3] })
            #expect(alpha.contains { $0 > 0 })
            #expect((0..<size).allSatisfy { alpha[$0] == 0 && alpha[(size - 1) * size + $0] == 0 })
            masks.insert(alpha)
        }
        #expect(masks.count == 4)
    }
}

@MainActor @Test func developmentStatusIconsHaveVisibleDebugBadges() throws {
    for state in MenuBarIconState.allCases {
        let image = MenuBarIcon.image(for: state, development: true)
        #expect(image.isTemplate && image.size == NSSize(width: 32, height: 22))
        #expect(image.accessibilityDescription == "SchnapsDebug — \(state.title)")
        let tiff = try #require(image.tiffRepresentation)
        let bitmap = try #require(NSBitmapImageRep(data: tiff))
        let badge = (23..<31).contains { x in
            (0..<22).contains { y in (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0 }
        }
        #expect(badge)
    }
}

extension OverlayStartupTests {
    @Test func menuBarLabelsFitAndDistinguishSnapStatesInEveryLanguage() {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: PreferenceKey.language)
        defer { defaults.set(previous, forKey: PreferenceKey.language) }
        let keys = ["Find Dimensions", "Measure Area", "Screen points", "Display pixels", "Area snap on",
                    "Area snap off", "Capture failed", "Select an area", "Screenshot failed", "Screenshot copied",
                    "Screenshot saved", "Pinned", "Cleared", "Copied", "Copy failed"]
        for language in ["en", "zh-Hans", "es", "fr", "it", "ja", "ru"] {
            defaults.set(language, forKey: PreferenceKey.language)
            #expect(L("Area snap on", compact: true) != L("Area snap off", compact: true))
            for key in keys {
                let title = L(key, compact: true)
                let width = (title as NSString).size(withAttributes: [.font: NSFont.menuBarFont(ofSize: 13)]).width
                #expect(width <= 120, "\(language) · \(title)")
            }
        }
    }
}
