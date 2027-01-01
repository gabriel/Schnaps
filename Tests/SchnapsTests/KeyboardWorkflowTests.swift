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
    @Test func failedTextCopiesReportTheFailureAndAllowRetry() throws {
        @MainActor final class Board: TextPasteboard {
            var writable = false
            var value: String?
            func replaceText(_ text: String) -> Bool {
                value = writable ? text : nil
                return writable
            }
        }
        let board = Board()
        let failure = L("The text could not be copied. Try again.")
        let view = MeasurementView(frame: CGRect(x: 0, y: 0, width: 500, height: 400),
            scale: 1, snapshot: nil, mode: .area, pasteboard: board)
        defer { view.retire() }
        view.pinned = [CGRect(x: 50, y: 50, width: 80, height: 40)]
        for distance in [false, true] {
            if distance {
                view.pinned = []
                view.pinnedDistances = [DimensionSpan(start: .zero, end: CGPoint(x: 80, y: 0))]
            }
            board.writable = false
            view.keyDown(with: try key(36))
            #expect(board.value == nil && view.message == failure)
            board.writable = true
            view.keyDown(with: try key(36))
            #expect(board.value?.contains("80") == true && view.message != failure)
        }
        let inspector = TextInspectorSession(pasteboard: board)
        inspector.output = "manually edited"
        board.writable = false
        inspector.copyResult()
        #expect(inspector.error == failure && inspector.output == "manually edited")
        board.writable = true
        inspector.copyResult()
        #expect(inspector.error == nil && board.value == "manually edited")
    }

    @Test func editingAPinReplacesAnyHeldOrPendingReading() throws {
        let frame = try testSnapshot()
        let pin = CGRect(x: 270, y: 280, width: 60, height: 70)
        for useUndo in [false, true] {
            for waitForFrame in [false, true] {
                let view = MeasurementView(frame: CGRect(x: 0, y: 0, width: 500, height: 500), scale: 1,
                    snapshot: waitForFrame ? nil : frame, mode: .findDimensions)
                view.pinned = [pin]
                view.mouseDown(with: try mouse(.leftMouseDown, view, 90, 90))
                view.mouseUp(with: try mouse(.leftMouseUp, view, 90, 90))
                #expect((view.heldDimensions == nil) == waitForFrame)
                if useUndo {
                    view.keyDown(with: try key(6, "z", .command))
                } else {
                    view.mouseDown(with: try mouse(.leftMouseDown, view, pin.midX, pin.midY))
                    view.mouseUp(with: try mouse(.leftMouseUp, view, pin.midX, pin.midY))
                }
                if waitForFrame { view.updateSnapshot(frame) }
                #expect(view.selection == pin)
                #expect(view.labelControls().map(\.target) == [.selection])
                view.keyDown(with: try key(4, "h"))
                #expect(view.pinnedDistances.isEmpty)
            }
        }
    }

    @Test func draggingAGuideByItsCaptionStopsAtCanvasEdges() throws {
        let view = MeasurementView(frame: CGRect(x: 0, y: 0, width: 500, height: 500), scale: 1,
            snapshot: nil, mode: .findDimensions)
        view.mouseMoved(with: try mouse(.mouseMoved, view, 150, 150))
        view.keyDown(with: try key(9, "v", .shift))
        let label = try #require(view.labelControls().first { $0.target == .guide(0) }).label
        view.mouseDown(with: try mouse(.leftMouseDown, view, label.midX, label.midY))
        view.mouseDragged(with: try mouse(.leftMouseDragged, view, 0, label.midY))
        view.mouseUp(with: try mouse(.leftMouseUp, view, 0, label.midY))
        let guide = try #require(view.labelControls().first { $0.target == .guide(0) })
        #expect(guide.text.hasPrefix("x 0"))
    }

    @Test func commandsDuringFirstCaptureUseTheFinishedMeasurement() async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: PreferenceKey.snapDrawnAreas)
        defer { defaults.set(previous, forKey: PreferenceKey.snapDrawnAreas) }
        MeasurementPreferences.snapDrawnAreas = true
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let rect = CGRect(x: 0, y: 0, width: 200, height: 200)
        let panel = NSPanel(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let frame = try testSnapshot()
        var captured: [CGRect] = []
        func start() -> MeasurementView {
            let view = MeasurementView(frame: rect, scale: 1, snapshot: nil, mode: .findDimensions, pasteboard: board)
            panel.contentView = view
            view.isPresentationSuppressed = true
            view.onCapture = { region, _, _ in captured.append(region) }
            return view
        }
        func draw(_ view: MeasurementView, flags: NSEvent.ModifierFlags = []) throws {
            view.mouseDown(with: try mouse(.leftMouseDown, view, 20, 20, flags))
            view.mouseDragged(with: try mouse(.leftMouseDragged, view, 180, 180, flags))
            view.mouseUp(with: try mouse(.leftMouseUp, view, 180, 180, flags))
        }
        let area = start()
        try draw(area)
        area.keyDown(with: try key(36))
        area.keyDown(with: try key(8, "c"))
        area.keyDown(with: try key(49, " "))
        #expect(captured.isEmpty && area.pinned.isEmpty && board.string(forType: .string) == nil)
        area.updateSnapshot(frame)
        area.isPresentationSuppressed = false
        #expect(await area.areaDetection.completionForCurrent().value)
        let snapped = CGRect(x: 50, y: 50, width: 100, height: 100)
        #expect(area.pinned == [snapped])
        #expect(captured == [snapped])
        var presentation = MeasurementPreferences.presentation
        presentation.unit = .points
        #expect(board.string(forType: .string) == presentation.clipboard(snapped, scale: 1))

        let click = start()
        click.mouseDown(with: try mouse(.leftMouseDown, click, 90, 90))
        click.mouseUp(with: try mouse(.leftMouseUp, click, 90, 90))
        click.keyDown(with: try key(4, "h"))
        click.keyDown(with: try key(35, "p"))
        click.updateSnapshot(frame)
        click.isPresentationSuppressed = false
        #expect(click.pinnedDistances == [try #require(click.heldDimensions).horizontal])
        #expect(captured == [snapped, snapped])

        let cancelled = start()
        try draw(cancelled)
        cancelled.keyDown(with: try key(49, " "))
        cancelled.keyDown(with: try key(51))
        try draw(cancelled, flags: .option)
        cancelled.updateSnapshot(frame)
        cancelled.isPresentationSuppressed = false
        let raw = CGRect(x: 20, y: 20, width: 160, height: 160)
        #expect(cancelled.selection == raw && cancelled.pinned.isEmpty)

        let unavailable = start()
        try draw(unavailable)
        unavailable.keyDown(with: try key(49, " "))
        unavailable.updateSnapshot(nil)
        unavailable.isPresentationSuppressed = false
        #expect(unavailable.pinned == [raw])
    }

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

extension OverlayStartupTests {
    @Test func rulerCaptionUsesTheSameScaleForLengthAndComponents() throws {
        let screen = try #require(NSScreen.main)
        let defaults = UserDefaults.standard
        let previousUnit = defaults.object(forKey: PreferenceKey.unit)
        defer { defaults.set(previousUnit, forKey: PreferenceKey.unit) }
        let canvas = DesignCanvas(frame: CGRect(origin: .zero, size: screen.frame.size),
                                  screen: screen, state: .shared)
        var marker = DesignMarker(tool: .ruler, display: DesignTools.displayID(screen), width: 320, scale: 4)
        defaults.set("pt", forKey: PreferenceKey.unit)
        #expect(canvas.markerCaption(marker)?.0 == "80.0 pt · 0.0° · Δ 80.0, 0.0")
        marker.angle = 90
        defaults.set("px", forKey: PreferenceKey.unit)
        let length = String(format: "%.1f", 80 * screen.backingScaleFactor)
        #expect(canvas.markerCaption(marker)?.0 == "\(length) px · 90.0° · Δ 0.0, \(length)")
    }

    @Test(arguments: [false, true])
    func optionDragDuplicatesAtPointerWithoutMovingOriginal(linked: Bool) throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let screen = try #require(NSScreen.main)
        let tools = DesignTools(defaults: defaults)
        let rect = CGRect(x: 0, y: 0, width: 700, height: 500)
        let view = DesignCanvas(frame: rect, screen: screen, state: tools)
        let panel = NSPanel(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        defer { panel.close() }
        tools.add(.frames, screen: screen)
        tools.linked = linked
        let original = try #require(tools.selected)
        let x = original.rect.midX, y = original.rect.midY
        view.mouseDown(with: try mouse(.leftMouseDown, view, x, y, .option))
        view.mouseDragged(with: try mouse(.leftMouseDragged, view, x + 65, y - 20, .option))
        view.mouseUp(with: try mouse(.leftMouseUp, view, x + 65, y - 20))
        #expect(tools.markers.count == 2)
        #expect(tools.markers.first == original)
        #expect(tools.selected?.rect == original.rect.offsetBy(dx: 65, dy: -20))
        #expect(DesignTools(defaults: defaults).markers == tools.markers)
        tools.duplicate()
        #expect(tools.selected?.rect == original.rect.offsetBy(dx: 85, dy: 0))
    }

    @Test func resizeKeepsTheGrabOffsetAndSnapsToTheNearestEdge() throws {
        let screen = try #require(NSScreen.main)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = DesignTools(defaults: defaults)
        let view = DesignCanvas(frame: CGRect(x: 0, y: 0, width: 500, height: 400), screen: screen, state: tools)
        let panel = NSPanel(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        defer { panel.close() }
        func drag(_ start: CGPoint, _ end: CGPoint, flags: NSEvent.ModifierFlags = []) throws {
            view.mouseDown(with: try mouse(.leftMouseDown, view, start.x, start.y, flags))
            view.mouseDragged(with: try mouse(.leftMouseDragged, view, end.x, end.y, flags))
            view.mouseUp(with: try mouse(.leftMouseUp, view, end.x, end.y, flags))
        }
        tools.add(.ruler, screen: screen)
        tools.update { $0.x = 50; $0.y = 50; $0.width = 240 }
        try drag(CGPoint(x: 286, y: 46), CGPoint(x: 326, y: 46))
        #expect(tools.selected?.width == 280 && tools.selected?.angle == 0)
        tools.removeAllMarkers()
        tools.add(.frames, screen: screen)
        tools.update { $0.x = 50; $0.y = 50; $0.width = 240; $0.height = 160 }
        try drag(CGPoint(x: 287, y: 206), CGPoint(x: 327, y: 206))
        #expect(tools.selected?.rect.size == CGSize(width: 280, height: 160))

        // Both edges of this five-point run are within the snap radius.
        let frame = try testSnapshot(scale: 20)
        view.snapshot = { frame }
        tools.update { $0.x = 0; $0.y = 0; $0.width = 100; $0.height = 100 }
        try drag(CGPoint(x: 100, y: 100), CGPoint(x: 3, y: 7), flags: .control)
        #expect(tools.selected?.rect.size == CGSize(width: 2.5, height: 7.5))
    }

    @Test func linkedDragRespectsChangesMadeDuringTheDrag() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let screen = try #require(NSScreen.main)
        let id = DesignTools.displayID(screen)
        let tools = DesignTools(defaults: defaults)
        let rect = CGRect(x: 0, y: 0, width: 700, height: 500)
        let canvas = DesignCanvas(frame: rect, screen: screen, state: tools)
        let panel = NSPanel(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = canvas
        defer { panel.close() }
        let first = DesignMarker(tool: .frames, display: id, x: 20, y: 50, width: 130, height: 170)
        let other = DesignMarker(tool: .frames, display: id, x: 250, y: 50, width: 130, height: 170)
        tools.markers = [first, other]
        tools.visible = true
        tools.editing = true
        tools.linked = true
        let start = CGPoint(x: 21, y: 132)
        #expect(canvas.cursor(at: start) == .openHand)
        canvas.mouseMoved(with: try mouse(.mouseMoved, canvas, start.x, start.y))
        canvas.mouseDown(with: try mouse(.leftMouseDown, canvas, start.x, start.y))
        #expect(canvas.isDraggingMarker)
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, canvas, start.x + 10, start.y))
        #expect(tools.markers.map(\.x) == [30, 260])
        tools.markers[1].locked = true
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, canvas, start.x + 20, start.y))
        #expect(tools.markers.map(\.x) == [40, 260])
        #expect(tools.markers[1].locked)
        tools.removeMarker(id: first.id)
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, canvas, start.x + 30, start.y))
        canvas.mouseUp(with: try mouse(.leftMouseUp, canvas, start.x + 30, start.y))
        #expect(tools.markers.map(\.id) == [other.id])
        #expect(!canvas.isDragging)
    }
}

extension OverlayStartupTests {
    @Test func guideLineCanBeDraggedAwayFromItsLabel() throws {
        _ = NSApplication.shared
        let rect = CGRect(x: 0, y: 0, width: 480, height: 400)
        let view = MeasurementView(frame: rect, scale: 1, snapshot: nil, mode: .area)
        let panel = NSPanel(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        defer { panel.close() }
        view.mouseMoved(with: try mouse(.mouseMoved, view, 170, 130))
        view.keyDown(with: try key(9, "v", .shift))
        view.keyDown(with: try key(4, "h", .shift))
        #expect(view.interactionCursor(at: CGPoint(x: 170, y: 300)) == .openHand)
        view.mouseDown(with: try mouse(.leftMouseDown, view, 170, 300))
        view.mouseDragged(with: try mouse(.leftMouseDragged, view, 270, 310))
        view.mouseUp(with: try mouse(.leftMouseUp, view, 270, 310))
        #expect(view.interactionCursor(at: CGPoint(x: 170, y: 300)) == nil)
        #expect(view.interactionCursor(at: CGPoint(x: 270, y: 300)) == .openHand)
        #expect(view.interactionCursor(at: CGPoint(x: 400, y: 130)) == .openHand)
    }
}

extension OverlayStartupTests {
    @Test(.enabled(if: TestSession.visibleWindows))
    func releasingOutsideCanvasAndEndingEditBothCancelDrag() throws {
        let app = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = DesignTools(defaults: defaults)
        let controller = DesignToolsController(state: tools, captureScreens: { [:] })
        defer { controller.stop() }
        controller.activate(.frames)
        tools.update { $0.x = 30; $0.y = 30; $0.width = 120; $0.height = 120 }
        let canvas = try #require(app.windows.compactMap { $0.contentView as? DesignCanvas }.first {
            $0.state === tools && DesignTools.displayID($0.display) == tools.selected?.display
        })
        canvas.mouseDown(with: try mouse(.leftMouseDown, canvas, 60, 70))
        #expect(canvas.isDraggingMarker)
        app.sendEvent(try mouse(.leftMouseUp, canvas, -20, -20))
        #expect(!canvas.isDragging)
        canvas.mouseDown(with: try mouse(.leftMouseDown, canvas, 60, 70))
        #expect(canvas.isDraggingMarker)
        tools.editing = false
        #expect(!canvas.isDragging)
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, canvas, 120, 110))
        #expect(tools.selected?.x == 30)
    }
}
