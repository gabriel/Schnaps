import AppKit
import MeasurementCore
import Testing
@testable import Schnaps

enum TestSession {
    static let screenCapture = ProcessInfo.processInfo.environment["SCHNAPS_TEST_WINDOW_SERVER"] == "1"
    static let visibleWindows = screenCapture || ProcessInfo.processInfo.environment["SCHNAPS_TEST_UI"] == "1"
}

@MainActor
func testSnapshot(scale: CGFloat = 1) throws -> ScreenSnapshot {
    let context = try #require(CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8,
                                        bytesPerRow: 800, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(NSColor.white.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
    context.setFillColor(NSColor.black.cgColor)
    context.fill(CGRect(x: 50, y: 50, width: 100, height: 100))
    let image = try #require(context.makeImage())
    return ScreenSnapshot(image: image, pixels: try #require(PixelBuffer(image: image)), scaleX: scale, scaleY: scale)
}

@MainActor @Suite(.serialized)
struct OverlayStartupTests {
    @Test func overlayAppearsBeforeCaptureAndIgnoresCancelledCapture() async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let previousFreeze = defaults.object(forKey: PreferenceKey.freezeScreen)
        defaults.set(true, forKey: PreferenceKey.freezeScreen)
        defer {
            if let previousFreeze { defaults.set(previousFreeze, forKey: PreferenceKey.freezeScreen) }
            else { defaults.removeObject(forKey: PreferenceKey.freezeScreen) }
        }
        let screen = try #require(NSScreen.screens.first)
        let id = try #require(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).uint32Value
        let snapshot = try testSnapshot()
        let started = AsyncStream<Int>.makeStream()
        let finished = AsyncStream<Int>.makeStream()
        var starts = started.stream.makeAsyncIterator()
        var finishes = finished.stream.makeAsyncIterator()
        var gates: [CheckedContinuation<Void, Never>] = []
        let controller = OverlayController(captureScreens: {
            let index = gates.count
            await withCheckedContinuation { continuation in
                gates.append(continuation)
                started.continuation.yield(index)
            }
            finished.continuation.yield(index)
            return [id: snapshot]
        }, canCapture: { true })
        defer { controller.stop() }
        controller.toggle(mode: .findDimensions)
        #expect(controller.isActive)
        #expect(controller.windows.count == NSScreen.screens.count)
        #expect(controller.windows.allSatisfy { $0.isVisible })
        #expect(controller.windows.allSatisfy { $0.styleMask.contains(.nonactivatingPanel) })
        #expect(controller.windows.allSatisfy { !$0.canBecomeKey && !$0.canBecomeMain })
        #expect(gates.isEmpty) // Presentation is synchronous; capture has not even started.
        #expect(await starts.next() == 0)
        let firstView = try #require(controller.windows.first { $0.screen == screen }?.contentView as? MeasurementView)
        let distance = DimensionSpan(start: CGPoint(x: 40, y: 20), end: CGPoint(x: 40, y: 180))
        firstView.pinnedDistances = [distance]
        controller.stop()
        controller.toggle(mode: .findDimensions)
        #expect(await starts.next() == 1)
        gates[0].resume()
        #expect(await finishes.next() == 0)
        #expect(controller.windows.allSatisfy { ($0.contentView as? MeasurementView)?.captureSnapshot == nil })
        #expect(controller.windows.allSatisfy { !$0.canBecomeKey })
        let window = try #require(controller.windows.first { $0.screen == screen })
        let view = try #require(window.contentView as? MeasurementView)
        #expect(view.pinnedDistances == [distance])
        let context = try #require(CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8,
            bytesPerRow: 800, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let pixels = try #require(context.data)
        func renderStartupRegion() -> Data {
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            view.draw(CGRect(x: 0, y: 0, width: 200, height: 200))
            return Data(bytes: pixels, count: context.height * context.bytesPerRow)
        }
        let pendingWithPin = renderStartupRegion()
        view.pinnedDistances = []
        #expect(renderStartupRegion() == pendingWithPin)
        view.pinnedDistances = [distance]
        let point = view.convert(CGPoint(x: 100, y: 100), to: nil)
        let moveBeforeCapture = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: point,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 0, pressure: 0))
        view.mouseMoved(with: moveBeforeCapture)
        gates[1].resume()
        #expect(await finishes.next() == 1)
        #expect(view.captureSnapshot != nil)
        let readyWithPin = renderStartupRegion()
        view.pinnedDistances = []
        #expect(renderStartupRegion() != readyWithPin)
        #expect(view.labelControls().isEmpty)
        #expect(controller.windows.allSatisfy { $0.canBecomeKey && $0.canBecomeMain })
    }

    @Test func findDimensionsLabelsUseScreenPointsOnRetinaAndHonorAspectRatioPreference() throws {
        let defaults = UserDefaults.standard
        let keys = [PreferenceKey.aspectDistance, PreferenceKey.aspectStyle, PreferenceKey.aspectArea,
            PreferenceKey.unit, PreferenceKey.showUnits, PreferenceKey.showIndicators]
        let saved = keys.map { ($0, defaults.object(forKey: $0)) }
        defer {
            for (key, value) in saved {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.set("px", forKey: PreferenceKey.unit)
        defaults.set(false, forKey: PreferenceKey.showUnits)
        defaults.set(false, forKey: PreferenceKey.showIndicators)
        defaults.set(false, forKey: PreferenceKey.aspectArea)
        defaults.set(false, forKey: PreferenceKey.aspectDistance)
        defaults.set(AspectRatioStyle.commonOnly.rawValue, forKey: PreferenceKey.aspectStyle)
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        let view = MeasurementView(frame: bounds, scale: 2, snapshot: try testSnapshot(scale: 2), mode: .findDimensions)
        let panel = NSPanel(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        defer { panel.close() }
        let point = CGPoint(x: 50, y: 50)
        func mouse(_ type: NSEvent.EventType, at position: CGPoint? = nil) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: view.convert(position ?? point, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        }

        view.mouseMoved(with: try mouse(.mouseMoved))
        let baseText = try #require(view.labelControls().first { $0.target == .live }?.text)
        #expect(baseText == "50 × 50")
        let ratioText = baseText + "  1:1"
        defaults.set(true, forKey: PreferenceKey.aspectDistance)
        view.synchronizePreferences()
        #expect(view.labelControls().first { $0.target == .live }?.text == ratioText)

        view.mouseDown(with: try mouse(.leftMouseDown))
        view.mouseUp(with: try mouse(.leftMouseUp))
        #expect(view.labelControls().first { $0.target == .held }?.text == ratioText)
        let moved = CGPoint(x: 60, y: 60)
        view.mouseDown(with: try mouse(.leftMouseDown))
        view.mouseDragged(with: try mouse(.leftMouseDragged, at: moved))
        view.mouseUp(with: try mouse(.leftMouseUp, at: moved))
        let held = try #require(view.heldDimensions)
        #expect(held.rect.midX == moved.x)
        #expect(held.rect.midY == moved.y)
        view.pinnedDistances = [held.horizontal, held.vertical, held.horizontal]
        #expect(view.labelControls().first { $0.target == .distances(0, 2) }?.text == ratioText)
        let single = try #require(view.labelControls().first { $0.target == .distances(2, 1) })
        #expect(single.text == "50")

        view.pinned = [held.rect]
        #expect(view.labelControls().first { $0.target == .area(0) }?.text == "1  ·  50 × 50")
        let areaView = MeasurementView(frame: bounds, scale: 2, snapshot: nil, mode: .area)
        areaView.pinned = [held.rect]
        #expect(areaView.labelControls().first { $0.target == .area(0) }?.text == "1  ·  100 × 100")

        defaults.set(false, forKey: PreferenceKey.aspectDistance)
        view.synchronizePreferences()
        #expect(view.heldDimensions?.rect == held.rect)
        #expect(view.labelControls().first { $0.target == .held }?.text == baseText)
        #expect(view.labelControls().first { $0.target == .distances(0, 2) }?.text == baseText)
    }

    @Test func findDimensionsRefreshClearsMeasurementsOnAllDisplays() async throws {
        _ = NSApplication.shared
        let snapshot = try testSnapshot()
        let captured = AsyncStream<Void>.makeStream()
        var captures = captured.stream.makeAsyncIterator()
        let screen = try #require(NSScreen.screens.first)
        let id = try #require(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).uint32Value
        let controller = OverlayController(captureScreens: {
            captured.continuation.yield(())
            return [id: snapshot]
        }, canCapture: { true })
        defer { controller.stop() }
        controller.toggle(mode: .findDimensions)
        _ = await captures.next()
        let window = try #require(controller.windows.first { $0.screen == screen })
        let view = try #require(window.contentView as? MeasurementView)
        let dimensions = try #require(snapshot.dimensions(at: CGPoint(x: 100, y: 100), tolerance: 0))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type,
                location: CGPoint(x: 100, y: view.bounds.height - 100), modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1))
            if type == .leftMouseDown { view.mouseDown(with: event) }
            else { view.mouseUp(with: event) }
        }
        try #require(view.heldDimensions != nil)
        for window in controller.windows {
            let view = try #require(window.contentView as? MeasurementView)
            view.pinned = [dimensions.rect]
            view.pinnedDistances = [dimensions.horizontal]
        }

        let refresh = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "r", charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15))
        view.keyDown(with: refresh)
        let refreshedViews = controller.windows.compactMap { $0.contentView as? MeasurementView }
        #expect(refreshedViews.count == NSScreen.screens.count)
        for refreshed in refreshedViews {
            #expect(refreshed.mode == .findDimensions)
            #expect(refreshed.captureSnapshot == nil)
            #expect(refreshed.labelControls().isEmpty)
        }

        _ = await captures.next()
        let refreshed = try #require(controller.windows.first { $0.screen == screen }?.contentView as? MeasurementView)
        #expect(refreshed.captureSnapshot != nil)
        #expect(refreshed.heldDimensions == nil)
        #expect(refreshed.pinned.isEmpty)
        #expect(refreshed.pinnedDistances.isEmpty)
    }

    @Test func findDimensionsWaitsForCaptureBeforeDrawingMeasurement() throws {
        let size = 200
        let frame = CGRect(x: 0, y: 0, width: size, height: size)
        let view = MeasurementView(frame: frame, scale: 1, snapshot: nil, mode: .findDimensions)
        let context = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
            bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        func alpha(at point: Int) -> UInt8 { pixels[(point * size + point) * 4 + 3] }
        func mouse(at point: Int) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: point, y: size - point),
                modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 0, pressure: 0))
        }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        context.translateBy(x: 0, y: CGFloat(size))
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)

        view.mouseMoved(with: try mouse(at: 100))
        view.draw(frame)
        #expect(alpha(at: 100) <= 3)
        #expect(view.labelControls().isEmpty)

        view.mouseMoved(with: try mouse(at: 120))
        view.draw(frame)
        #expect(alpha(at: 100) <= 3)
        #expect(alpha(at: 120) <= 3)

        view.updateSnapshot(try testSnapshot())
        #expect(view.labelControls().contains { $0.target == .live })
    }

    enum FirstGesture { case click, leftDrag, rightDrag }

    @Test(arguments: [FirstGesture.click, .leftDrag, .rightDrag])
    func frozenFindDimensionsAcceptsFirstGestureBeforeCapture(gesture: FirstGesture) async throws {
        let drag = gesture != .click
        let right = gesture == .rightDrag
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let previousFreeze = defaults.object(forKey: PreferenceKey.freezeScreen)
        defaults.set(true, forKey: PreferenceKey.freezeScreen)
        defer { defaults.set(previousFreeze, forKey: PreferenceKey.freezeScreen) }

        let screen = try #require(NSScreen.screens.first)
        let id = DesignTools.displayID(screen)
        let snapshot = try testSnapshot()
        let captured = AsyncStream<Void>.makeStream()
        var captures = captured.stream.makeAsyncIterator()
        let controller = OverlayController(captureScreens: {
            captured.continuation.yield(())
            return [id: snapshot]
        }, canCapture: { true })
        defer { controller.stop() }
        controller.toggle(mode: .findDimensions)

        let window = try #require(controller.windows.first { $0.displayID == id })
        let view = window.measurementView
        let start = CGPoint(x: 100, y: 100)
        let end = CGPoint(x: 140, y: 130)
        func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                modifierFlags: [.option], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        }

        #expect(!window.canBecomeKey)
        #expect(view.captureSnapshot == nil)
        let down = try mouse(right ? .rightMouseDown : .leftMouseDown, at: start)
        #expect(view.acceptsFirstMouse(for: down))
        window.sendEvent(down)
        if drag { window.sendEvent(try mouse(right ? .rightMouseDragged : .leftMouseDragged, at: end)) }
        window.sendEvent(try mouse(right ? .rightMouseUp : .leftMouseUp, at: drag ? end : start))

        let expected = CGRect(x: 100, y: 100, width: 40, height: 30)
        #expect(view.selection == (drag ? expected : nil))
        #expect(view.heldDimensions == nil)
        // A quick copy must reach the selection even before the first frame arrives.
        var copied: CGRect?
        view.onCapture = { region, copy, _ in if copy { copied = region } }
        #expect(window.isKeyWindow)
        #expect(window.firstResponder === view)
        window.sendEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8)))
        #expect(copied == (drag ? expected : nil))
        _ = await captures.next()
        #expect(view.captureSnapshot != nil)
        if drag {
            #expect(view.selection == expected)
        } else {
            #expect(view.heldDimensions == snapshot.dimensions(at: start, tolerance: MeasurementPreferences.tolerance))
            #expect(view.heldDimensions != nil)
            #expect(copied == view.heldDimensions?.rect)
        }
    }

    @Test func clearAndModeSwitchApplyAcrossMeasurementPanels() async throws {
        _ = NSApplication.shared
        let snapshot = try testSnapshot()
        let screen = try #require(NSScreen.screens.first)
        let id = DesignTools.displayID(screen)
        let captured = AsyncStream<Void>.makeStream()
        var captures = captured.stream.makeAsyncIterator()
        let controller = OverlayController(captureScreens: {
            captured.continuation.yield(())
            return [id: snapshot]
        }, canCapture: { true })
        defer { controller.stop() }
        controller.toggle(mode: .findDimensions)
        _ = await captures.next()
        let window = try #require(controller.windows.first { $0.screen == screen })
        let view = try #require(window.contentView as? MeasurementView)
        let views = controller.windows.compactMap { $0.contentView as? MeasurementView }
        let position = CGPoint(x: 100, y: 100)
        func move(to position: CGPoint) throws {
            let event = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: view.convert(position, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 0, pressure: 0))
            view.mouseMoved(with: event)
        }
        func key(_ character: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
            view.keyDown(with: event)
        }
        let dimensions = try #require(snapshot.dimensions(at: position, tolerance: 0))
        for panel in views {
            panel.pinned = [dimensions.rect]
            panel.pinnedDistances = [dimensions.horizontal]
        }
        try move(to: CGPoint(x: 90, y: 90))
        try move(to: position)
        #expect(view.labelControls().contains { $0.target == .live })
        try key("k", code: 40, modifiers: .command)
        #expect(views.allSatisfy { $0.labelControls().isEmpty })
        try move(to: position)
        #expect(view.labelControls().isEmpty)
        try move(to: CGPoint(x: 110, y: 110))
        #expect(view.labelControls().contains { $0.target == .live })
        try key("s", code: 1)
        #expect(views.allSatisfy { $0.mode == .area && $0.labelControls().isEmpty })
        try key("s", code: 1)
        #expect(views.allSatisfy { $0.mode == .findDimensions })
    }

    @Test func crosshairKeepsGuideColorWhenScreenPixelsArrive() throws {
        let defaults = UserDefaults.standard
        let keys = [PreferenceKey.guideColor, PreferenceKey.autoContrast]
        let previous = keys.map { ($0, defaults.object(forKey: $0)) }
        defer {
            for (key, value) in previous {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.set("FF0000FF", forKey: PreferenceKey.guideColor)
        defaults.set(true, forKey: PreferenceKey.autoContrast)
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let screen = try #require(NSScreen.screens.first)
        let name = "Schnaps.CrosshairColor.Tests." + UUID().uuidString
        let stateDefaults = try #require(UserDefaults(suiteName: name))
        defer { stateDefaults.removePersistentDomain(forName: name) }
        let state = DesignTools(defaults: stateDefaults)
        state.crosshair = true
        state.frozenCrosshair = CGPoint(x: screen.frame.minX + 100, y: screen.frame.maxY - 100)
        state.lineWidth = 2
        let canvas = DesignCanvas(frame: frame, screen: screen, state: state)
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8,
            bytesPerRow: 800, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let center = 100 * context.bytesPerRow + 25 * 4
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        canvas.draw(frame)
        #expect(Array(UnsafeBufferPointer(start: pixels + center, count: 4)) == [255, 0, 0, 255])
        let snapshot = try testSnapshot()
        canvas.snapshot = { snapshot }
        canvas.draw(frame)
        #expect(Array(UnsafeBufferPointer(start: pixels + center, count: 4)) == [255, 0, 0, 255])
    }

    @Test func findDimensionsActivationIgnoresInitialPointerAndUnmatchedClick() throws {
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let view = MeasurementView(frame: frame, scale: 2, snapshot: nil, mode: .findDimensions)
        panel.contentView = view
        let start = CGPoint(x: 100, y: 100)
        let moved = CGPoint(x: 120, y: 110)
        func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        }

        view.initializePointer(at: panel.convertPoint(toScreen: view.convert(start, to: nil)))
        view.mouseMoved(with: try mouse(.mouseMoved, at: start))
        view.updateSnapshot(try testSnapshot())
        #expect(view.labelControls().isEmpty)
        view.mouseMoved(with: try mouse(.mouseMoved, at: CGPoint(x: start.x + 0.25, y: start.y)))
        #expect(view.labelControls().isEmpty)

        let enter = try #require(NSEvent.enterExitEvent(with: .mouseEntered,
            location: view.convert(moved, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        view.mouseEntered(with: enter)
        #expect(view.labelControls().isEmpty)

        view.mouseUp(with: try mouse(.leftMouseUp, at: start))
        view.mouseDragged(with: try mouse(.leftMouseDragged, at: moved))
        #expect(view.heldDimensions == nil)
        #expect(view.selection == nil)
        #expect(view.labelControls().isEmpty)

        view.mouseMoved(with: try mouse(.mouseMoved, at: moved))
        #expect(view.labelControls().first?.target == .live)

        // Installing the frozen frame and taking focus resets the hover reading.
        view.initializePointer(at: panel.convertPoint(toScreen: view.convert(moved, to: nil)))
        view.mouseMoved(with: try mouse(.mouseMoved, at: moved))
        #expect(view.labelControls().isEmpty)

        // A deliberate click can still hold the reading at the startup location.
        view.mouseDown(with: try mouse(.leftMouseDown, at: moved))
        view.mouseUp(with: try mouse(.leftMouseUp, at: moved))
        #expect(view.labelControls().first?.target == .held)
    }

    @Test func frozenOverlayRedrawErasesPreviousMeasurement() throws {
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let defaults = UserDefaults.standard
        let previousFreeze = defaults.object(forKey: PreferenceKey.freezeScreen)
        defaults.set(true, forKey: PreferenceKey.freezeScreen)
        defer {
            if let previousFreeze { defaults.set(previousFreeze, forKey: PreferenceKey.freezeScreen) }
            else { defaults.removeObject(forKey: PreferenceKey.freezeScreen) }
        }
        let context = try #require(CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8,
            bytesPerRow: 800, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        context.fill(frame)
        let image = try #require(context.makeImage())
        let snapshot = ScreenSnapshot(image: image, pixels: try #require(PixelBuffer(image: image)), scaleX: 1, scaleY: 1)
        let view = MeasurementView(frame: frame, scale: 1, snapshot: snapshot, mode: .findDimensions)
        let event = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: 100, y: 100),
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        context.translateBy(x: 0, y: frame.height)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        let pixels = try #require(context.data)
        func renderedPixels() -> Data { Data(bytes: pixels, count: context.bytesPerRow * context.height) }

        view.draw(frame)
        let background = renderedPixels()
        view.mouseMoved(with: event)
        #expect(view.labelControls().first?.target == .live)
        view.draw(frame)
        let drewMeasurement = renderedPixels() != background
        #expect(drewMeasurement)
        view.mouseExited(with: event)
        view.draw(frame)
        let restoredBackground = renderedPixels() == background
        #expect(restoredBackground)
    }

    @Test func measurementLabelDrawsWhiteTextInADarkCapsule() throws {
        let size = 240
        let frame = CGRect(x: 0, y: 0, width: size, height: size)
        let view = MeasurementView(frame: frame, scale: 1, snapshot: nil, mode: .area)
        view.pinned = [CGRect(x: 16, y: 92, width: 120, height: 80)]
        let label = try #require(view.labelControls().first?.label)
        let context = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
            bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        func offset(_ x: Int, _ y: Int) -> Int { (y * size + x) * 4 }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        context.translateBy(x: 0, y: CGFloat(size))
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        view.draw(frame)

        let corner = offset(Int(label.minX) + 1, Int(label.minY) + 1)
        #expect(pixels[corner + 3] < 10)
        let cap = offset(Int(label.minX) + 2, Int(label.midY))
        #expect(pixels[cap + 3] == 255)
        #expect((35...80).contains(pixels[cap]))
        let textPixels = (Int(label.minY)..<Int(label.maxY)).flatMap { y in
            (Int(label.minX)..<Int(label.maxX)).map { x in pixels[offset(x, y)] }
        }
        #expect(textPixels.filter { $0 > 220 }.count > 20)
    }

    @Test(arguments: [true, false])
    func frozenOverlayAcceptsKeyboardWhenCaptureIsUnavailable(permissionGranted: Bool) async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let previousFreeze = defaults.object(forKey: PreferenceKey.freezeScreen)
        defaults.set(true, forKey: PreferenceKey.freezeScreen)
        defer {
            if let previousFreeze { defaults.set(previousFreeze, forKey: PreferenceKey.freezeScreen) }
            else { defaults.removeObject(forKey: PreferenceKey.freezeScreen) }
        }
        struct CaptureFailure: Error {}
        let attempted = AsyncStream<Void>.makeStream()
        var attempts = attempted.stream.makeAsyncIterator()
        let controller = OverlayController(captureScreens: { throw CaptureFailure() },
                                           canCapture: {
                                               attempted.continuation.yield(())
                                               return permissionGranted
                                           })
        defer { controller.stop() }
        controller.toggle(mode: .area)
        #expect(controller.windows.allSatisfy { !$0.canBecomeKey })
        // The capture task must release focus even on errors or denied permission.
        _ = await attempts.next()
        #expect(!controller.windows.isEmpty)
        #expect(controller.windows.allSatisfy { $0.canBecomeKey && $0.canBecomeMain })
        #expect(controller.windows.allSatisfy { ($0.contentView as? MeasurementView)?.isPresentationSuppressed == false })
    }

    @Test func measurementsKeepOverlayColorAcrossBackgroundsAndHonorExplicitColorSwitch() throws {
        let defaults = UserDefaults.standard
        let previousContrast = defaults.object(forKey: PreferenceKey.autoContrast)
        defaults.set(true, forKey: PreferenceKey.autoContrast)
        defer {
            if let previousContrast { defaults.set(previousContrast, forKey: PreferenceKey.autoContrast) }
            else { defaults.removeObject(forKey: PreferenceKey.autoContrast) }
        }
        let primary = MeasurementPreferences.color(PreferenceKey.overlayColor)
        let alternative = MeasurementPreferences.color(PreferenceKey.alternativeColor)
        for mode in [MeasurementMode.findDimensions, .area] {
            for background in [primary, NSColor.white, NSColor.black] {
                let context = try #require(CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8,
                                                    bytesPerRow: 800, space: CGColorSpaceCreateDeviceRGB(),
                                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.setFillColor(background.cgColor)
                context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
                let image = try #require(context.makeImage())
                let snapshot = ScreenSnapshot(image: image, pixels: try #require(PixelBuffer(image: image)), scaleX: 1, scaleY: 1)
                let view = MeasurementView(frame: CGRect(x: 0, y: 0, width: 200, height: 200), scale: 1,
                                           snapshot: snapshot, mode: mode)
                #expect(view.measurementColor.schnapsHex == primary.schnapsHex)
                let toggle = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                          timestamp: 0, windowNumber: 0, context: nil,
                                                          characters: "x", charactersIgnoringModifiers: "x", isARepeat: false, keyCode: 7))
                view.keyDown(with: toggle)
                #expect(view.measurementColor.schnapsHex == alternative.schnapsHex)
                view.keyDown(with: toggle)
                #expect(view.measurementColor.schnapsHex == primary.schnapsHex)
            }
        }
    }

    @Test func automaticAreaSnapTracksModifiersAndAcceptsFirstFrameDuringDrag() async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let previousSnap = defaults.object(forKey: PreferenceKey.snapDrawnAreas)
        defaults.removeObject(forKey: PreferenceKey.snapDrawnAreas)
        defer { defaults.set(previousSnap, forKey: PreferenceKey.snapDrawnAreas) }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 200),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = MeasurementView(frame: CGRect(x: 0, y: 0, width: 200, height: 200),
                                   scale: 1, snapshot: nil, mode: .findDimensions)
        window.contentView = view
        func event(_ type: NSEvent.EventType, _ point: CGPoint, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x, y: 200 - point.y),
                                           modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let start = CGPoint(x: 20, y: 20), end = CGPoint(x: 180, y: 180)
        #expect(!view.wantsLiveSnapshot)
        view.mouseMoved(with: try event(.mouseMoved, start))
        #expect(view.wantsLiveSnapshot)
        view.mouseDown(with: try event(.leftMouseDown, start))
        view.mouseDragged(with: try event(.leftMouseDragged, end))
        #expect(!view.wantsLiveSnapshot)
        #expect(view.showsSnapIndicator)
        #expect(view.selection != nil)
        #expect(!view.labelControls().contains { $0.target == .selection })
        view.mouseDragged(with: try event(.leftMouseDragged, end, flags: .option))
        #expect(!view.showsSnapIndicator)
        view.mouseDragged(with: try event(.leftMouseDragged, end, flags: .shift))
        #expect(!view.showsSnapIndicator)
        view.mouseDragged(with: try event(.leftMouseDragged, end))
        #expect(view.showsSnapIndicator)
        view.updateSnapshot(try testSnapshot())
        #expect(view.captureSnapshot != nil)
        view.mouseUp(with: try event(.leftMouseUp, end))
        #expect(view.showsSnapIndicator)
        #expect(view.labelControls().contains { $0.target == .selection })
        view.rightMouseDown(with: try event(.rightMouseDown, start))
        view.rightMouseDragged(with: try event(.rightMouseDragged, end))
        #expect(!view.showsSnapIndicator)
        #expect(!view.labelControls().contains { $0.target == .selection })
        view.rightMouseUp(with: try event(.rightMouseUp, end))
        #expect(!view.showsSnapIndicator)
        #expect(view.labelControls().contains { $0.target == .selection })
        #expect(MeasurementPreferences.snapDrawnAreas)
        view.rightMouseDown(with: try event(.rightMouseDown, end))
        view.rightMouseUp(with: try event(.rightMouseUp, end))
        #expect(!MeasurementPreferences.snapDrawnAreas)
        let exactArea = CGRect(x: 20, y: 20, width: 160, height: 160)
        #expect(view.selection == exactArea)

        // The preference applies to another view and skips detection for a left-drag.
        let manual = MeasurementView(frame: view.frame, scale: 1, snapshot: try testSnapshot(), mode: .findDimensions)
        window.contentView = manual
        manual.mouseDown(with: try event(.leftMouseDown, start))
        manual.mouseDragged(with: try event(.leftMouseDragged, end))
        #expect(!manual.showsSnapIndicator)
        manual.mouseUp(with: try event(.leftMouseUp, end))
        #expect(manual.selection == exactArea)
        #expect(!manual.areaDetection.isPending)

        let toggle = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "a",
            charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        manual.keyDown(with: toggle)
        #expect(MeasurementPreferences.snapDrawnAreas)

        // Completing an area before the first capture must still snap once it arrives.
        let pending = MeasurementView(frame: view.frame, scale: 1, snapshot: nil, mode: .findDimensions)
        window.contentView = pending
        pending.mouseDown(with: try event(.leftMouseDown, start))
        pending.mouseDragged(with: try event(.leftMouseDragged, end))
        pending.mouseUp(with: try event(.leftMouseUp, end))
        #expect(pending.showsSnapIndicator)
        pending.updateSnapshot(try testSnapshot())
        let captured = AsyncStream<CGRect>.makeStream()
        var capturedRegions = captured.stream.makeAsyncIterator()
        pending.onCapture = { region, _, _ in captured.continuation.yield(region) }
        let capture = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                   timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                   characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8))
        pending.keyDown(with: capture)
        #expect(await capturedRegions.next() == CGRect(x: 50, y: 50, width: 100, height: 100))

        let area = MeasurementView(frame: view.frame, scale: 1, snapshot: try testSnapshot(), mode: .area)
        window.contentView = area
        area.mouseDown(with: try event(.leftMouseDown, start))
        area.mouseDragged(with: try event(.leftMouseDragged, end))
        #expect(!area.showsSnapIndicator)
        #expect(area.labelControls().contains { $0.target == .selection })
    }
}
