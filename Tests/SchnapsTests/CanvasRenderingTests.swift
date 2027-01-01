import AppKit
import MeasurementCore
import Testing
@testable import Schnaps

extension OverlayStartupTests {
    private func drawCanvas(_ canvas: DesignCanvas) throws -> NSBitmapImageRep {
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 500, pixelsHigh: 420,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        canvas.draw(canvas.bounds)
        return bitmap
    }

    @Test func onlyVisibleMockupsStayInTheCanvasCache() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let tools = DesignTools(defaults: defaults, imageFolder: folder)
        let controller = DesignToolsController(state: tools, captureScreens: { [:] })
        defer { controller.stop() }
        let display = try #require(NSScreen.main)
        tools.add(.overlay, screen: display)
        let canvas = try #require(NSApp.windows.compactMap { $0.contentView as? DesignCanvas }
            .first { $0.state === tools && $0.display == display })
        let image = NSImage(cgImage: try testSnapshot().image, size: CGSize(width: 100, height: 100))
        tools.attachImage(image)
        let first = try #require(tools.selected?.imageName)
        _ = try drawCanvas(canvas)
        #expect(canvas.imageCache[first] != nil)
        tools.duplicate()
        tools.attachImage(image)
        let second = try #require(tools.selected?.imageName)
        _ = try drawCanvas(canvas)
        #expect(Set(canvas.imageCache.keys) == [first, second])
        tools.remove()
        #expect(Set(canvas.imageCache.keys) == [first])
        tools.hide()
        #expect(canvas.imageCache.isEmpty)
        tools.visible = true
        _ = try drawCanvas(canvas)
        #expect(Set(canvas.imageCache.keys) == [first])
        tools.update { $0.imageName = nil }
        #expect(canvas.imageCache.isEmpty)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(first).path))
    }

    @Test func canvasDrawsMarkersFiltersAndPinnedTools() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let tools = DesignTools(defaults: defaults, imageFolder: folder)
        let display = try #require(NSScreen.main)
        let id = DesignTools.displayID(display)
        let frame = CGRect(x: 0, y: 0, width: 500, height: 420)
        let canvas = DesignCanvas(frame: frame, screen: display, state: tools)
        let snapshot = try testSnapshot()
        canvas.snapshot = { snapshot }
        func render() throws -> Data {
            let bitmap = try drawCanvas(canvas)
            return try #require(bitmap.representation(using: .png, properties: [:]))
        }
        let blank = try render()
        tools.visible = true
        tools.editing = true
        var images = Set<Data>()
        for tool in [DesignTool.ruler, .guides, .overlay, .frames, .screens] {
            let marker = DesignMarker(tool: tool, display: id, x: 30, y: 60, width: 140, height: 100,
                angle: 30, columns: 3, rows: 4, spacing: 10, calipers: true, square: true, safeAreas: true,
                topInset: 10, bottomInset: 12, leftInset: 8, rightInset: 8, keyboardHeight: 16)
            tools.markers = [marker]
            tools.selectMarker(marker.id)
            if tool == .overlay {
                tools.attachImage(NSImage(cgImage: snapshot.image, size: CGSize(width: 100, height: 100)))
                let name = try #require(tools.selected?.imageName)
                #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path))
                #expect(tools.selected?.width == 100)
            }
            images.insert(try render())
            if tool == .guides {
                tools.duplicate()
                tools.update { $0.y += 24 }
                images.insert(try render())
                tools.update { $0.vertical = true }
                images.insert(try render())
                let two = try render()
                for index in [3, 2, 1] {
                    tools.markers.append(DesignMarker(tool: .guides, display: id,
                        x: 30 + Double(index) * 100, y: 60, vertical: true))
                }
                let multiple = try render()
                #expect(multiple != two)
                let guide = try #require(tools.selected)
                let captions = canvas.markerLabelRects(for: guide)
                try #require(captions.count == 2)
                // Use the nearest following guide even though it was added last.
                let midpoint = CGFloat((guide.x + 130) / 2)
                #expect(captions[1].minX == midpoint)
            }
        }
        #expect(images.count == 7)
        #expect(!images.contains(blank))
        tools.retinaPreview = true
        tools.vision = .protanopia
        let simulated = try render()
        #expect(!images.contains(simulated))
        tools.visible = false
        tools.vision = .normal
        tools.loupe = true
        tools.crosshair = true
        tools.relativeOrigin = display.frame.desktopPoint(from: CGPoint(x: 50, y: 50))
        tools.frozenLoupe = display.frame.desktopPoint(from: CGPoint(x: 80, y: 80))
        tools.frozenCrosshair = tools.frozenLoupe
        tools.contrastSample = InspectorColor(hex: "#FFFFFF")
        let pinned = try render()
        #expect(pinned != blank)
        #expect(canvas.floatingText(.crosshair).contains("30.0"))
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        #expect(tools.colorSample?.hex == "#000000")
        #expect(tools.contrast == "21.00:1")
        tools.frozenLoupe = display.frame.desktopPoint(from: CGPoint(x: 1, y: 1))
        _ = try render()
        tools.loupe = false
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        #expect(tools.colorSample?.hex != "#FFFFFF")
        tools.hide()
        let cleared = try render()
        #expect(cleared == blank)
    }

    @Test func synchronizedRulersRespectLocks() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = DesignTools(defaults: defaults)
        let first = DesignMarker(tool: .ruler, display: 1)
        let locked = DesignMarker(tool: .ruler, display: 1, locked: true)
        tools.markers = [first, locked]
        tools.selectMarker(first.id)
        tools.synchronizeLength = true
        tools.synchronizeAngle = true
        tools.linked = true
        tools.update { $0.width = 190; $0.angle = 45; $0.x += 10 }
        #expect(tools.markers[1] == locked)
        tools.markers[1].locked = false
        tools.update { $0.width = 195; $0.angle = 55; $0.x += 8 }
        #expect(tools.markers[1].width == 195)
        #expect(tools.markers[1].angle == 55)
        #expect(tools.markers[1].x == locked.x + 8)
    }
}
