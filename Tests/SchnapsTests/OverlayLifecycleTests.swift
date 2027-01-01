import AppKit
import MeasurementCore
import Testing
@testable import Schnaps

extension OverlayStartupTests {
    @Test func pinsRestoreOnlyTheirVisibleExtentAfterDisplaySizeChanges() throws {
        _ = NSApplication.shared
        let controller = OverlayController(captureScreens: { [:] }, canCapture: { false })
        defer { controller.stop() }
        controller.toggle(mode: .findDimensions)
        let view = try #require(controller.windows.first?.measurementView)
        let width = view.bounds.width, height = view.bounds.height
        view.pinned = [CGRect(x: width - 20, y: height - 50, width: 80, height: 90)]
        view.pinnedDistances = [
            DimensionSpan(start: CGPoint(x: 10, y: 40), end: CGPoint(x: width + 50, y: 40)),
            DimensionSpan(start: CGPoint(x: 70, y: 8), end: CGPoint(x: 70, y: height + 40)),
            DimensionSpan(start: CGPoint(x: width + 10, y: 10), end: CGPoint(x: width + 20, y: 10)),
            DimensionSpan(start: CGPoint(x: width + 15, y: 30), end: CGPoint(x: width + 15, y: 90)),
        ]
        controller.toggle(mode: .area)
        controller.toggle(mode: .findDimensions)
        #expect(view.pinned == [CGRect(x: width - 20, y: height - 50, width: 20, height: 50)])
        #expect(view.pinnedDistances == [
            DimensionSpan(start: CGPoint(x: 10, y: 40), end: CGPoint(x: width, y: 40)),
            DimensionSpan(start: CGPoint(x: 70, y: 8), end: CGPoint(x: 70, y: height)),
        ])
    }

    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func repeatedFindDimensionsToAreaCopyKeepsRulersWithTheirTool(freeze: Bool) async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let previousFreeze = defaults.object(forKey: PreferenceKey.freezeScreen)
        defaults.set(freeze, forKey: PreferenceKey.freezeScreen)
        defer { defaults.set(previousFreeze, forKey: PreferenceKey.freezeScreen) }

        let screen = try #require(NSScreen.screens.first)
        let displayID = DesignTools.displayID(screen)
        let snapshot = try testSnapshot()
        let captures = AsyncStream<Void>.makeStream()
        var captured = captures.stream.makeAsyncIterator()
        let exports = AsyncStream<CGRect>.makeStream()
        var exported = exports.stream.makeAsyncIterator()
        var captureCount = 0
        let controller = OverlayController(captureScreens: {
            captureCount += 1
            captures.continuation.yield(())
            return [displayID: snapshot]
        }, canCapture: { true }, exportScreenshot: { _, region, copy, _ in
            #expect(copy)
            exports.continuation.yield(region)
        })
        defer { controller.stop() }

        let span = DimensionSpan(start: CGPoint(x: 80, y: 30), end: CGPoint(x: 80, y: 160))
        let region = CGRect(x: 30, y: 30, width: 80, height: 90)
        for iteration in 0..<16 {
            controller.toggle(mode: .findDimensions)
            _ = await captured.next()
            let dimensionsWindow = try #require(controller.windows.first { $0.displayID == displayID })
            let dimensions = dimensionsWindow.measurementView
            if iteration == 0 { dimensions.pinnedDistances = [span] }
            #expect(dimensions.pinnedDistances == [span])
            try drawArea(region, in: dimensionsWindow) // Unpinned selection must die with this tool.
            dimensionsWindow.displayIfNeeded()

            if iteration.isMultiple(of: 2) {
                try sendKey("s", code: 1, to: dimensionsWindow)
            } else {
                controller.toggle(mode: .area)
            }
            let areaWindow = try #require(controller.windows.first { $0.displayID == displayID })
            #expect(areaWindow === dimensionsWindow)
            #expect(areaWindow.measurementView.mode == .area)
            #expect(areaWindow.measurementView.labelControls().isEmpty)
            try drawArea(region, in: areaWindow)
            try sendKey("c", code: 8, to: areaWindow)
            try sendKey("c", code: 8, to: areaWindow)
            #expect(await exported.next() == region)
            if !freeze { _ = await captured.next() }
            #expect(captureCount == (iteration + 1) * (freeze ? 1 : 2))
            #expect(!controller.isActive)
            #expect(!areaWindow.isVisible && areaWindow.contentView == nil)
            #expect(areaWindow.measurementView.captureSnapshot == nil)
            #expect(areaWindow.measurementView.labelControls().isEmpty)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func outOfOrderExportCompletionsCannotAffectNewToolsOrCopies() async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let previousFreeze = defaults.object(forKey: PreferenceKey.freezeScreen)
        defaults.set(false, forKey: PreferenceKey.freezeScreen)
        defer { defaults.set(previousFreeze, forKey: PreferenceKey.freezeScreen) }
        struct CaptureFailure: Error {}
        let id = DesignTools.displayID(try #require(NSScreen.screens.first))
        let snapshot = try testSnapshot()
        let captures = AsyncStream<Int>.makeStream()
        var captured = captures.stream.makeAsyncIterator()
        let completions = AsyncStream<Int>.makeStream()
        var completed = completions.stream.makeAsyncIterator()
        var gates: [CheckedContinuation<Bool, Never>] = []
        var exportCount = 0
        let controller = OverlayController(captureScreens: {
            let index = gates.count
            let success = await withCheckedContinuation { continuation in
                gates.append(continuation)
                captures.continuation.yield(index)
            }
            completions.continuation.yield(index)
            guard success else { throw CaptureFailure() }
            return [id: snapshot]
        }, canCapture: { true }, exportScreenshot: { _, _, _, _ in exportCount += 1 })
        defer { controller.stop() }
        let region = CGRect(x: 30, y: 30, width: 80, height: 90)

        for iteration in 0..<8 {
            let initial = gates.count
            controller.toggle(mode: .area)
            #expect(await captured.next() == initial)
            gates[initial].resume(returning: true)
            #expect(await completed.next() == initial)
            let first = try #require(controller.windows.first { $0.displayID == id })
            try drawArea(region, in: first)
            try sendKey("c", code: 8, to: first)
            #expect(await captured.next() == initial + 1)
            #expect(first.measurementView.isPresentationSuppressed)

            let next: OverlayWindow
            let freshExport: Int
            if iteration.isMultiple(of: 2) {
                try sendKey("s", code: 1, to: first)
                #expect(!first.measurementView.isPresentationSuppressed)
                try sendKey("s", code: 1, to: first)
                next = first
                freshExport = initial + 2
            } else {
                try sendKey("\u{1b}", code: 53, to: first)
                #expect(first.contentView == nil)
                controller.toggle(mode: .area)
                #expect(await captured.next() == initial + 2)
                gates[initial + 2].resume(returning: true)
                #expect(await completed.next() == initial + 2)
                next = try #require(controller.windows.first { $0.displayID == id })
                freshExport = initial + 3
            }
            try drawArea(region, in: next)
            try sendKey("c", code: 8, to: next)
            #expect(await captured.next() == freshExport)

            // Alternate late successes and errors, during a new copy and after dismissal.
            if iteration.isMultiple(of: 3) {
                gates[initial + 1].resume(returning: true)
                #expect(await completed.next() == initial + 1)
                #expect(next.measurementView.isPresentationSuppressed)
                #expect(exportCount == iteration)
            }
            gates[freshExport].resume(returning: true)
            #expect(await completed.next() == freshExport)
            if !iteration.isMultiple(of: 3) {
                gates[initial + 1].resume(returning: false)
                #expect(await completed.next() == initial + 1)
            }
            #expect(exportCount == iteration + 1)
            #expect(!controller.isActive)
            #expect(!next.isVisible && next.contentView == nil)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func aLiveFrameInFlightCannotReplaceTheNewToolsSample() async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let previousFreeze = defaults.object(forKey: PreferenceKey.freezeScreen)
        defaults.set(false, forKey: PreferenceKey.freezeScreen)
        defer { defaults.set(previousFreeze, forKey: PreferenceKey.freezeScreen) }
        let id = DesignTools.displayID(try #require(NSScreen.screens.first))
        let initial = try testSnapshot()
        let outdated = try testSnapshot(scale: 2)
        let first = AsyncStream<Void>.makeStream()
        var startup = first.stream.makeAsyncIterator()
        let live = AsyncStream<Void>.makeStream()
        var sampling = live.stream.makeAsyncIterator()
        let returned = AsyncStream<Void>.makeStream()
        var sampled = returned.stream.makeAsyncIterator()
        var requestedInitial = false
        var inFlight: CheckedContinuation<Void, Never>?
        let controller = OverlayController(captureScreens: {
            if !requestedInitial {
                requestedInitial = true
                first.continuation.yield(())
                return [id: initial]
            }
            await withCheckedContinuation { continuation in
                inFlight = continuation
                live.continuation.yield(())
            }
            returned.continuation.yield(())
            return [id: outdated]
        }, canCapture: { true })
        defer { controller.stop() }
        controller.toggle(mode: .findDimensions)
        _ = await startup.next()
        let window = try #require(controller.windows.first { $0.displayID == id })
        let view = window.measurementView
        let move = try #require(NSEvent.mouseEvent(with: .mouseMoved,
            location: view.convert(CGPoint(x: 100, y: 100), to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 0, pressure: 0))
        view.mouseMoved(with: move)
        _ = await sampling.next()
        try sendKey("s", code: 1, to: window)
        inFlight?.resume()
        _ = await sampled.next()
        #expect(view.mode == .area)
        #expect(view.captureSnapshot?.scaleX == initial.scaleX)
        #expect(view.labelControls().isEmpty)
    }

    @Test(arguments: [true, false])
    func dimensionsStartsOnlyIfStillRequested(switchTools: Bool) async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var gate: CheckedContinuation<Void, Never>?
        let permission = ScreenRecordingPermission(defaults: defaults, preflight: { false },
            requestAccess: { await withCheckedContinuation { gate = $0 } })
        let overlay = OverlayController(canCapture: { false })
        defer { overlay.stop() }
        overlay.requestDimensions(using: permission)
        for _ in 0..<100 where gate == nil { try await Task.sleep(for: .milliseconds(5)) }
        let pending = try #require(gate)
        if switchTools { overlay.stop() }
        pending.resume()
        for _ in 0..<100 where permission.requesting { try await Task.sleep(for: .milliseconds(5)) }
        #expect(permission.granted)
        #expect(overlay.isActive == !switchTools)
    }

    @Test(.enabled(if: TestSession.screenCapture), .timeLimit(.minutes(1)))
    func liveSamplingSeesTheDesktopBehindMeasurementAndDesignCanvases() async throws {
        _ = NSApplication.shared
        try #require(CGPreflightScreenCaptureAccess())
        let screen = try #require(NSScreen.screens.first)
        let display = DesignTools.displayID(screen)
        let defaults = UserDefaults.standard
        let previousFreeze = defaults.object(forKey: PreferenceKey.freezeScreen)
        defaults.set(false, forKey: PreferenceKey.freezeScreen)
        defer { defaults.set(previousFreeze, forKey: PreferenceKey.freezeScreen) }

        let panel = NSPanel(contentRect: CGRect(x: screen.frame.minX + 40, y: screen.frame.maxY - 260,
            width: 240, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hasShadow = false
        panel.animationBehavior = .none
        // Switching away from a nonactivating design tool can reactivate another
        // app. Keep the fixture above regular windows but below the panels under test.
        panel.hidesOnDeactivate = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        panel.backgroundColor = .green
        panel.orderFrontRegardless()
        defer { panel.close() }
        // The horizontal run through this solid window must cross the vertical line at x = 150.
        let point = CGPoint(x: 90, y: 150)
        func rightEdge(_ snapshot: ScreenSnapshot?) -> CGFloat {
            snapshot?.dimensions(at: point, tolerance: 12)?.horizontal.end.x ?? 0
        }
        func greenChannel(_ frame: ScreenSnapshot, at sample: CGPoint? = nil) -> UInt8 {
            let x = Int((sample ?? point).x * frame.scaleX), y = Int((sample ?? point).y * frame.scaleY)
            return frame.pixels.bytes[(y * frame.pixels.width + x) * 4 + 1]
        }

        let cleanDesktop = try await ScreenSnapshot.capture()
        let reference = greenChannel(try #require(cleanDesktop[display]))
        // The toolbar stays interactive above the canvas. Its old position must not
        // appear in frozen pixels, live measurements or saved screenshots.
        let palette = ToolOverlayController()
        let frameKey = "NSWindow Frame SchnapsCompactToolPalette"
        let savedFrame = defaults.object(forKey: frameKey)
        let enabled = defaults.object(forKey: "showToolOverlay")
        palette.setEnabled(true)
        let toolbar = try #require(NSApp.windows.first { $0.delegate === palette })
        defer {
            palette.prepareToTerminate()
            toolbar.close()
            toolbar.setFrameAutosaveName("")
            defaults.set(savedFrame, forKey: frameKey)
            defaults.set(enabled, forKey: "showToolOverlay")
        }
        toolbar.setFrameOrigin(CGPoint(x: screen.frame.minX + 45, y: screen.frame.maxY - 171))
        toolbar.displayIfNeeded()
        let toolbarCapture = try await ScreenSnapshot.capture()
        #expect(rightEdge(toolbarCapture[display]) > 240)
        #expect(toolbar.isVisible)
        var exported: UInt8?
        let overlay = OverlayController(exportScreenshot: { frame, _, _, _ in exported = greenChannel(frame) })
        overlay.onActivationChanged = { palette.measurementChanged($0) }
        defer { overlay.stop() }
        overlay.toggle(mode: .findDimensions)
        let window = try #require(overlay.windows.first { $0.displayID == display })
        let view = window.measurementView
        view.initializePointer(at: screen.frame.desktopPoint(from: point))
        for _ in 0..<100 where view.captureSnapshot == nil { try await Task.sleep(for: .milliseconds(30)) }
        let first = try #require(view.captureSnapshot)
        #expect(rightEdge(first) > 240)
        view.pinnedDistances = [DimensionSpan(start: CGPoint(x: 150, y: 90), end: CGPoint(x: 150, y: 210))]
        window.displayIfNeeded()
        for _ in 0..<100 where view.captureSnapshot?.image === first.image {
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(view.captureSnapshot?.image !== first.image)
        #expect(rightEdge(view.captureSnapshot) > 240)
        let live = try #require(view.captureSnapshot)
        #expect(greenChannel(first) == reference)
        #expect(greenChannel(live) == reference)
        try drawArea(CGRect(x: 70, y: 90, width: 60, height: 80), in: window)
        try sendKey("c", code: 8, to: window)
        for _ in 0..<100 where overlay.isActive { try await Task.sleep(for: .milliseconds(30)) }
        #expect(exported == reference)
        try #require(!overlay.isActive)
        palette.setEnabled(false)

        let suite = UUID().uuidString
        let isolated = try #require(UserDefaults(suiteName: suite))
        defer { isolated.removePersistentDomain(forName: suite) }
        let tools = DesignTools(defaults: isolated)
        let controller = DesignToolsController(state: tools)
        defer { controller.stop() }
        tools.add(.guides, screen: screen)
        tools.update { $0.vertical = true; $0.x = 150 }
        let canvas = try #require(NSApp.windows.compactMap { $0.contentView as? DesignCanvas }
            .first { $0.state === tools && $0.display == screen })
        canvas.window?.displayIfNeeded()
        let visible = try await ScreenSnapshot.capture()
        #expect(rightEdge(visible[display]) < 160)
        controller.activate(.loupe)
        for _ in 0..<100 where canvas.snapshot?() == nil { try await Task.sleep(for: .milliseconds(30)) }
        #expect(rightEdge(canvas.snapshot?()) > 240)

        // The inspector's screenshot buttons are available while the popover overlaps the mark.
        tools.hide()
        palette.inspect()
        let inspector = try #require(palette.inspectorWindow)
        defer { palette.setEnabled(false) }
        let center = CGPoint(x: inspector.frame.midX, y: inspector.frame.midY)
        try #require(screen.frame.containsDesktopPoint(center))
        panel.setFrame(inspector.frame, display: true)
        panel.orderFrontRegardless()
        let markerCapture = try await ScreenSnapshot.capture()
        #expect(panel.isVisible && inspector.isVisible && toolbar.isVisible)
        let frame = try #require(markerCapture[display])
        #expect(greenChannel(frame, at: screen.frame.displayPoint(from: center)) == reference)
    }

    @Test(.enabled(if: TestSession.screenCapture), .timeLimit(.minutes(1)))
    func screenMarkerExportMatchesVisibleVisionPreview() async throws {
        _ = NSApplication.shared
        try #require(CGPreflightScreenCaptureAccess())
        let screen = try #require(NSScreen.screens.first)
        let display = DesignTools.displayID(screen)
        let panel = NSPanel(contentRect: CGRect(x: screen.frame.minX + 40, y: screen.frame.maxY - 270,
            width: 250, height: 230), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        panel.backgroundColor = .red
        panel.orderFrontRegardless()
        defer { panel.close() }
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = DesignTools(defaults: defaults)
        func rgb(_ frame: ScreenSnapshot) -> [UInt8] {
            let x = Int(100 * frame.scaleX), y = Int(140 * frame.scaleY)
            let index = (y * frame.pixels.width + x) * 4
            return Array(frame.pixels.bytes[index..<index+3])
        }
        var exported: [UInt8]?
        let controller = DesignToolsController(state: tools, export: { snapshot, _, _ in exported = rgb(snapshot) })
        defer { controller.stop() }
        tools.add(.screens, screen: screen)
        tools.update {
            $0.x = 60; $0.y = 60; $0.width = 200; $0.height = 180
            $0.safeAreas = false; $0.marks = false; $0.topInset = 0; $0.bottomInset = 0
        }
        tools.vision = .protanopia
        let canvas = try #require(NSApp.windows.compactMap { $0.contentView as? DesignCanvas }
            .first { $0.state === tools && $0.display == screen })
        for _ in 0..<100 where canvas.snapshot?() == nil { try await Task.sleep(for: .milliseconds(30)) }
        let original = rgb(try #require(canvas.snapshot?()))
        canvas.window?.displayIfNeeded()
        let frames = try await ScreenSnapshot.capture()
        let visible = rgb(try #require(frames[display]))
        try #require(visible != original)
        tools.capture?(true)
        for _ in 0..<100 where exported == nil { try await Task.sleep(for: .milliseconds(30)) }
        #expect(exported == visible)
    }

    @Test(.enabled(if: TestSession.screenCapture),
          .timeLimit(.minutes(1)))
    func windowServerCopyStressKeepsOldRulerPixelsOffTheDisplayAndOutOfTheExport() async throws {
        _ = NSApplication.shared
        try #require(CGPreflightScreenCaptureAccess())
        let defaults = UserDefaults.standard
        let previousFreeze = defaults.object(forKey: PreferenceKey.freezeScreen)
        defer { defaults.set(previousFreeze, forKey: PreferenceKey.freezeScreen) }

        let screen = try #require(NSScreen.screens.first)
        let displayID = DesignTools.displayID(screen)
        let sample = CGRect(x: 60, y: 70, width: 180, height: 145)
        let backdrop = NSPanel(contentRect: CGRect(x: screen.frame.minX + 40, y: screen.frame.maxY - 240,
            width: 220, height: 190), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        backdrop.isReleasedWhenClosed = false
        backdrop.level = .floating
        backdrop.backgroundColor = .green
        backdrop.hasShadow = false
        backdrop.orderFrontRegardless()
        defer { backdrop.close() }

        let captures = AsyncStream<Void>.makeStream()
        var captured = captures.stream.makeAsyncIterator()
        let exports = AsyncStream<Bool>.makeStream()
        var exported = exports.stream.makeAsyncIterator()
        func sceneIsClean(_ snapshot: ScreenSnapshot, region: CGRect) throws -> Bool {
            let image = try ScreenshotExport.image(snapshot: snapshot, region: region, togglePadding: false,
                                                    padding: 0, scaleTo1x: false)
            let pixels = try #require(PixelBuffer(image: image))
            let center = (pixels.height / 2 * pixels.width + pixels.width / 2) * 4
            let green = Int(pixels.bytes[center + 1])
            return green > Int(pixels.bytes[center]) + 100
                && green > Int(pixels.bytes[center + 2]) + 100
                && pixels.objectBounds(in: CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height),
                                       tolerance: 12) == nil
        }
        let controller = OverlayController(captureScreens: {
            defer { captures.continuation.yield(()) }
            return try await ScreenSnapshot.capture()
        }, exportScreenshot: { snapshot, region, copy, _ in
            try exports.continuation.yield(copy && sceneIsClean(snapshot, region: region))
        })
        defer { controller.stop() }

        for iteration in 0..<8 {
            let freeze = iteration.isMultiple(of: 2)
            defaults.set(freeze, forKey: PreferenceKey.freezeScreen)
            controller.toggle(mode: .findDimensions)
            _ = await captured.next()
            let old = try #require(controller.windows.first { $0.displayID == displayID })
            try #require(old.measurementView.captureSnapshot != nil)
            old.measurementView.pinnedDistances = [
                DimensionSpan(start: CGPoint(x: 150, y: 85), end: CGPoint(x: 150, y: 200))
            ]
            old.displayIfNeeded()
            if iteration == 0 {
                let visible = try await ScreenSnapshot.capture()
                let marked = try #require(visible[displayID])
                #expect(try !sceneIsClean(marked, region: sample))
            }

            controller.toggle(mode: .area)
            let area = try #require(controller.windows.first { $0.displayID == displayID })
            #expect(area === old)
            try #require(area.measurementView.captureSnapshot != nil)
            try drawArea(sample, in: area)
            area.displayIfNeeded()
            let areaID = area.windowNumber
            try sendKey("c", code: 8, to: area)
            #expect(await exported.next() == true)
            if !freeze { _ = await captured.next() }

            let onscreen = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
            let visibleIDs = try #require(onscreen).compactMap { $0[kCGWindowNumber as String] as? Int }
            #expect(!visibleIDs.contains(areaID))
            let desktop = try await ScreenSnapshot.capture()
            let dismissed = try #require(desktop[displayID])
            #expect(try sceneIsClean(dismissed, region: sample))
        }
    }

    private func drawArea(_ rect: CGRect, in window: OverlayWindow) throws {
        let view = window.measurementView
        for (type, point) in [(NSEvent.EventType.leftMouseDown, rect.origin),
                              (.leftMouseDragged, CGPoint(x: rect.maxX, y: rect.maxY)),
                              (.leftMouseUp, CGPoint(x: rect.maxX, y: rect.maxY))] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                modifierFlags: [.option], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            default: view.mouseUp(with: event)
            }
        }
    }

    private func sendKey(_ key: String, code: UInt16, to window: OverlayWindow) throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: key,
            charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
        window.measurementView.keyDown(with: event)
    }
}

extension OverlayStartupTests {
    @Test(.timeLimit(.minutes(1)))
    func captureAndSaveFailuresKeepSelectionForRetry() async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let previousFreeze = defaults.object(forKey: PreferenceKey.freezeScreen)
        defaults.set(false, forKey: PreferenceKey.freezeScreen)
        defer { defaults.set(previousFreeze, forKey: PreferenceKey.freezeScreen) }
        let screen = try #require(NSScreen.screens.first)
        let display = DesignTools.displayID(screen)
        let fixture = try testSnapshot()
        var writes = 0
        var attempts = 0
        let region = CGRect(x: 10, y: 30, width: 70, height: 80)
        let controller = OverlayController(captureScreens: {
            attempts += 1
            switch attempts {
            case 1: throw CocoaError(.fileReadNoPermission)
            case 2: return [:]
            default: return [display: fixture]
            }
        }, canCapture: { true }, exportScreenshot: { _, rect, copy, _ in
            #expect(rect == region && !copy)
            writes += 1
            if writes == 1 { throw CocoaError(.fileWriteOutOfSpace) }
        })
        defer { controller.stop() }
        controller.toggle(mode: .area)
        let window = try #require(controller.windows.first { $0.displayID == display })
        let view = window.measurementView
        try drawArea(region, in: window)
        for expected in 2...4 {
            try sendKey("p", code: 35, to: window)
            for _ in 0..<100 where attempts < expected { try await Task.sleep(for: .milliseconds(10)) }
            #expect(attempts == expected)
            if expected < 4 {
                #expect(controller.isActive && !view.isPresentationSuppressed)
                #expect(view.selection == region)
            }
        }
        #expect(writes == 2 && !controller.isActive)
    }

    @Test(.timeLimit(.minutes(1)))
    func liveFramesRecoverAfterTransientCaptureError() async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let previousFreeze = defaults.object(forKey: PreferenceKey.freezeScreen)
        defaults.set(false, forKey: PreferenceKey.freezeScreen)
        defer { defaults.set(previousFreeze, forKey: PreferenceKey.freezeScreen) }
        let id = DesignTools.displayID(try #require(NSScreen.screens.first))
        let first = try testSnapshot()
        let next = try testSnapshot(scale: 2)
        var attempts = 0
        let controller = OverlayController(captureScreens: {
            attempts += 1
            if attempts == 2 { throw CocoaError(.fileReadUnknown) }
            return [id: attempts == 1 ? first : next]
        }, canCapture: { true })
        defer { controller.stop() }
        controller.toggle(mode: .findDimensions)
        let window = try #require(controller.windows.first { $0.displayID == id })
        window.measurementView.initializePointer(at: CGPoint(x: window.frame.midX, y: window.frame.midY))
        for _ in 0..<200 where attempts < 3 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(attempts >= 3)
        #expect(window.measurementView.captureSnapshot?.scaleX == 2)
        #expect(controller.isActive)
    }
}

extension OverlayStartupTests {
    @Test func deniedExportKeepsSelectionUntilRetryAndDismissesItsMessage() async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let keys = [PreferenceKey.freezeScreen, PreferenceKey.animations]
        let previous = keys.map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in previous { defaults.set(value, forKey: key) } }
        defaults.set(false, forKey: PreferenceKey.freezeScreen)
        defaults.set(true, forKey: PreferenceKey.animations)
        let access = MockScreenAccess()
        var writes = 0
        let display = DesignTools.displayID(try #require(NSScreen.main))
        let frame = try testSnapshot()
        let controller = OverlayController(captureScreens: { [display: frame] }, canCapture: access.preflight,
            exportScreenshot: { _, _, _, _ in writes += 1 })
        defer { controller.stop() }
        controller.toggle(mode: .area)
        let window = try #require(controller.windows.first { $0.displayID == display })
        let view = window.measurementView
        let area = CGRect(x: 10, y: 30, width: 70, height: 80)
        try drawArea(area, in: window)
        for _ in 0..<100 where access.checks == 0 { try await Task.sleep(for: .milliseconds(10)) }
        let strip = CGRect(x: view.bounds.midX - 70, y: view.bounds.maxY - 46, width: 140, height: 22)
        @MainActor func pixels() throws -> Data {
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: strip))
            view.cacheDisplay(in: strip, to: bitmap)
            return try #require(bitmap.representation(using: .png, properties: [:]))
        }
        let blank = try pixels()
        try sendKey("p", code: 35, to: window)
        for _ in 0..<100 where access.checks < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(writes == 0 && controller.isActive && view.selection == area)
        #expect(try pixels() != blank)
        for _ in 0..<50 {
            try await Task.sleep(for: .milliseconds(100))
            if try pixels() == blank { break }
        }
        #expect(try pixels() == blank)
        access.allowed = true
        try sendKey("p", code: 35, to: window)
        for _ in 0..<100 where writes == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(writes == 1 && !controller.isActive)
    }
}

extension OverlayStartupTests {
    @Test func markerAndMeasurementSaveMatchingFilesFromTheSameFrame() async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let keys = [PreferenceKey.screenshotFolder, PreferenceKey.screenshotFormat, PreferenceKey.screenshotPadding,
                    PreferenceKey.screenshotScale, PreferenceKey.screenshotSound, PreferenceKey.freezeScreen]
        let saved = keys.map { ($0, defaults.object(forKey: $0)) }
        let name = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let suite = try #require(UserDefaults(suiteName: name))
        defer {
            for (key, value) in saved { defaults.set(value, forKey: key) }
            try? FileManager.default.removeItem(at: folder)
            suite.removePersistentDomain(forName: name)
        }
        defaults.set(folder.path, forKey: PreferenceKey.screenshotFolder)
        defaults.set("png", forKey: PreferenceKey.screenshotFormat)
        defaults.set(4, forKey: PreferenceKey.screenshotPadding)
        defaults.set(false, forKey: PreferenceKey.screenshotScale)
        defaults.set(false, forKey: PreferenceKey.screenshotSound)
        defaults.set(true, forKey: PreferenceKey.freezeScreen)
        let screen = try #require(NSScreen.main)
        let display = DesignTools.displayID(screen)
        let fixture = try testSnapshot()
        let region = CGRect(x: 10, y: 30, width: 70, height: 80)
        let overlay = OverlayController(captureScreens: { [display: fixture] }, canCapture: { true })
        defer { overlay.stop() }
        overlay.toggle(mode: .area)
        let window = try #require(overlay.windows.first { $0.displayID == display })
        try drawArea(region, in: window)
        try sendKey("p", code: 35, to: window)
        for _ in 0..<100 where overlay.isActive { try await Task.sleep(for: .milliseconds(10)) }
        try #require(!overlay.isActive)
        let access = ScreenRecordingPermission(defaults: suite, preflight: { true })
        let tools = DesignTools(defaults: suite, windowSystem: WindowSystem(permission: access))
        let marker = DesignMarker(tool: .frames, display: display, x: region.minX, y: region.minY,
                                  width: region.width, height: region.height)
        tools.markers = [marker]
        tools.selectMarker(marker.id)
        let design = DesignToolsController(state: tools, captureScreens: { [display: fixture] })
        defer { design.stop() }
        tools.capture?(false)
        func files() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "png" }
        }
        for _ in 0..<100 {
            if try files().count == 2 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let urls = try files()
        try #require(urls.count == 2)
        for url in urls {
            let image = try #require(NSBitmapImageRep(data: Data(contentsOf: url)))
            #expect(image.pixelsWide == 78 && image.pixelsHigh == 88)
            #expect(image.colorAt(x: 5, y: 5)?.usingColorSpace(.sRGB)?.redComponent == 1)
            #expect(image.colorAt(x: 60, y: 55)?.usingColorSpace(.sRGB)?.redComponent == 0)
        }
    }
}
