import AppKit
import MeasurementCore
import Testing
@testable import Schnaps

@MainActor
private func key(_ code: UInt16, _ value: String = "", _ flags: NSEvent.ModifierFlags = [],
                 repeating: Bool = false) throws -> NSEvent {
    try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
        timestamp: 0, windowNumber: 0, context: nil, characters: value, charactersIgnoringModifiers: value,
        isARepeat: repeating, keyCode: code))
}

@MainActor
private func mouse(_ type: NSEvent.EventType, _ view: NSView, _ x: CGFloat, _ y: CGFloat,
                   _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: x, y: y), to: nil),
        modifierFlags: flags, timestamp: 0, windowNumber: view.window?.windowNumber ?? 0,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
}

extension OverlayStartupTests {
    @Test func measurementKeyboardUsesLogicalCSSAndPhysicalPixelSteps() throws {
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        let d = UserDefaults.standard
        let keys = [PreferenceKey.unit, PreferenceKey.roundPoints, PreferenceKey.showUnits, PreferenceKey.clipboardFormat]
        let previous = keys.map { ($0, d.object(forKey: $0)) }
        defer {
            board.releaseGlobally()
            for (key, value) in previous { d.set(value, forKey: key) }
        }
        d.set("pt", forKey: PreferenceKey.unit)
        d.set(false, forKey: PreferenceKey.roundPoints)
        d.set(true, forKey: PreferenceKey.showUnits)
        let rect = CGRect(x: 0, y: 0, width: 200, height: 200)
        let view = MeasurementView(frame: rect, scale: 2, snapshot: try testSnapshot(scale: 2),
                                   mode: .area, pasteboard: board)
        let panel = NSPanel(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        defer { panel.close() }
        var captures = 0
        view.onCapture = { _, _, _ in captures += 1 }
        view.keyDown(with: try key(8, "c"))
        view.keyDown(with: try key(36))
        #expect(captures == 0 && board.string(forType: .string) == nil)
        view.mouseDown(with: try mouse(.leftMouseDown, view, 10, 20))
        view.mouseDragged(with: try mouse(.leftMouseDragged, view, 50, 50))
        view.mouseUp(with: try mouse(.leftMouseUp, view, 50, 50))
        view.keyDown(with: try key(32, "u"))
        view.keyDown(with: try key(124))
        view.keyDown(with: try key(125, "", [.shift]))
        view.keyDown(with: try key(124, "", [.option]))
        view.keyDown(with: try key(126, "", [.shift, .option]))
        #expect(view.selection == CGRect(x: 10.5, y: 25, width: 40.5, height: 25))
        let expected: [ClipboardFormat: String] = [
            .widthHeight: "81 px, 50 px", .heightWidth: "50 px, 81 px",
            .cssWidthFirst: "width: 40.5px; height: 25px;", .cssHeightFirst: "height: 25px; width: 40.5px;",
            .sassWidthFirst: "width: 40.5px\nheight: 25px", .sassHeightFirst: "height: 25px\nwidth: 40.5px",
        ]
        for format in ClipboardFormat.allCases {
            d.set(format.rawValue, forKey: PreferenceKey.clipboardFormat)
            view.keyDown(with: try key(8, "c", .command))
            #expect(board.string(forType: .string) == expected[format])
            view.keyDown(with: try key(36, "", .shift))
            #expect(board.string(forType: .string) == expected[.cssWidthFirst])
        }
        view.keyDown(with: try key(35, "p", .option))
        #expect(captures == 1)
        view.clearMeasurements()
        view.pinned = [CGRect(x: 20, y: 10, width: 150, height: 160)]
        view.mouseDown(with: try mouse(.leftMouseDown, view, 55, 40))
        view.mouseDragged(with: try mouse(.leftMouseDragged, view, 65, 50))
        view.mouseUp(with: try mouse(.leftMouseUp, view, 65, 50))
        #expect(view.pinned.isEmpty)
        #expect(view.selection?.origin == CGPoint(x: 30, y: 20))
        view.mouseDown(with: try mouse(.leftMouseDown, view, 65, 50))
        view.mouseDragged(with: try mouse(.leftMouseDragged, view, 60, 45))
        view.mouseUp(with: try mouse(.leftMouseUp, view, 60, 45))
        #expect(view.selection?.origin == CGPoint(x: 25, y: 15))
        view.setMode(.findDimensions)
        view.keyDown(with: try key(32, "u"))
        view.mouseMoved(with: try mouse(.mouseMoved, view, 45, 45))
        view.mouseMoved(with: try mouse(.mouseMoved, view, 50, 50))
        view.keyDown(with: try key(4, "h"))
        view.keyDown(with: try key(9, "v"))
        view.keyDown(with: try key(49, " "))
        #expect(view.pinnedDistances.map(\.isHorizontal) == [true, false, true, false])
        view.keyDown(with: try key(4, "h", .shift))
        view.keyDown(with: try key(9, "v", .shift))
        view.keyDown(with: try key(7, "x"))
        view.updateTrackingAreas()
        view.updateTrackingAreas()
        view.resetCursorRects()
        view.flagsChanged(with: try key(56, "", .shift))
        view.reportCaptureFailure()
        view.synchronizeTolerance()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: rect))
        view.cacheDisplay(in: rect, to: bitmap)
        let distance = try #require(view.pinnedDistances.first)
        view.clearMeasurements()
        view.pinnedDistances = [distance]
        view.keyDown(with: try key(36))
        #expect(board.string(forType: .string) == "50 pt")
    }

    @Test func designKeyboardAndDragGeometry() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = DesignTools(defaults: defaults)
        let screen = try #require(NSScreen.main)
        let rect = CGRect(x: 0, y: 0, width: 700, height: 500)
        let panel = NSPanel(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        let view = DesignCanvas(frame: rect, screen: screen, state: tools)
        panel.contentView = view
        defer { panel.close() }
        view.updateTrackingAreas()
        tools.add(.ruler, screen: screen)
        tools.update { $0.x = 40; $0.y = 40; $0.width = 120 }
        #expect(view.cursor(at: CGPoint(x: 160, y: 40)) == .crosshair)
        view.mouseDown(with: try mouse(.leftMouseDown, view, 160, 40))
        view.mouseDragged(with: try mouse(.leftMouseDragged, view, 145, 140, .shift))
        view.mouseUp(with: try mouse(.leftMouseUp, view, 145, 140))
        #expect(tools.selected?.angle == 45)
        view.keyDown(with: try key(124, "", [.option, .shift]))
        view.keyDown(with: try key(123, "", [.control, .option]))
        view.keyDown(with: try key(126, "", .option))
        #expect(tools.selected?.angle == 50.9)
        view.keyDown(with: try key(124, "", .shift))
        view.keyDown(with: try key(125))
        #expect(tools.selected?.rect.origin == CGPoint(x: 50, y: 41))
        tools.add(.ruler, screen: screen)
        tools.selectedMarkerIsShown = false
        tools.add(.ruler, screen: screen)
        #expect(tools.markers.count == 2 && tools.selectedMarkerIsShown)
        tools.removeAllMarkers()
        tools.add(.frames, screen: screen)
        tools.update { $0.x = 20; $0.y = 20; $0.width = 100; $0.height = 100 }
        let snapshot = try testSnapshot()
        view.snapshot = { snapshot }
        #expect(view.cursor(at: CGPoint(x: 120, y: 120)) == .crosshair)
        view.mouseDown(with: try mouse(.leftMouseDown, view, 120, 120))
        view.mouseDragged(with: try mouse(.leftMouseDragged, view, 147, 147, .control))
        view.mouseUp(with: try mouse(.leftMouseUp, view, 147, 147))
        #expect(tools.selected?.rect.size == CGSize(width: 130, height: 130))
        tools.add(.guides, screen: screen)
        tools.update { $0.vertical = true }
        tools.add(.guides, screen: screen)
        tools.update { $0.vertical = false }
        view.keyDown(with: try key(9, "v"))
        #expect(tools.selected?.vertical == true)
        view.keyDown(with: try key(4, "h"))
        #expect(tools.selected?.vertical == false)
        view.keyDown(with: try key(3, "f"))
        #expect(tools.selected?.tool == .frames)
        var captures = [Bool]()
        tools.capture = { captures.append($0) }
        view.keyDown(with: try key(8, "c"))
        view.keyDown(with: try key(35, "p"))
        #expect(captures == [true, false])
        tools.loupe = true
        tools.colorSample = InspectorColor(hex: "#123456")
        view.keyDown(with: try key(8, "c", .shift))
        #expect(tools.swatches == ["#123456"])
        view.keyDown(with: try key(49, " "))
        #expect(tools.frozenLoupe != nil)
        tools.frozenLoupe = screen.frame.desktopPoint(from: CGPoint(x: 200, y: 180))
        let loupe = view.loupeRect(at: CGPoint(x: 200, y: 180))
        #expect(view.cursor(at: CGPoint(x: loupe.midX, y: loupe.midY)) == .openHand)
        tools.loupe = false
        tools.crosshair = true
        view.mouseDown(with: try mouse(.leftMouseDown, view, 560, 420))
        #expect(tools.relativeOrigin == screen.frame.desktopPoint(from: CGPoint(x: 560, y: 420)))
        tools.crosshair = false
        view.keyDown(with: try key(31, "o"))
        #expect(tools.relativeOrigin != nil)
        view.keyDown(with: try key(15, "r"))
        #expect(tools.relativeOrigin == nil)
        var dismissed = 0
        tools.dismiss = { dismissed += 1 }
        view.keyDown(with: try key(53))
        view.keyDown(with: try key(53, repeating: true))
        #expect(dismissed == 1)
    }
}
