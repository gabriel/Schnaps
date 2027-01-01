import AppKit
import Testing
@testable import Schnaps

extension OverlayStartupTests {
    @Test(.enabled(if: TestSession.visibleWindows), .timeLimit(.minutes(1)))
    func displayChangeReleasesMissingPointerPinsAndKeepsKeyboardFocus() async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let permission = ScreenRecordingPermission(defaults: defaults, preflight: { true })
        let tools = DesignTools(defaults: defaults, windowSystem: WindowSystem(permission: permission))
        let controller = DesignToolsController(state: tools, sampleScreens: { [:] })
        defer { controller.stop() }
        controller.activate(.loupe)
        controller.activate(.crosshair)
        let prior = try #require(NSApp.windows.first { ($0.contentView as? DesignCanvas)?.state === tools && $0.isKeyWindow })
        let screen = try #require(prior.screen)
        let retained = screen.frame.desktopPoint(from: CGPoint(x: 30, y: 0))
        let missing = CGPoint(x: NSScreen.screens.map(\.frame.maxX).max()! + 150, y: screen.frame.midY)
        tools.frozenLoupe = missing
        tools.frozenCrosshair = retained
        tools.relativeOrigin = missing
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        for _ in 0..<100 where prior.isVisible { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!prior.isVisible)
        #expect(tools.loupe && tools.frozenLoupe == nil)
        #expect(tools.crosshair && tools.frozenCrosshair == retained)
        #expect(tools.relativeOrigin == nil)
        #expect(NSApp.windows.contains { ($0.contentView as? DesignCanvas)?.state === tools && $0.isKeyWindow })
        tools.frozenCrosshair = missing
        tools.frozenLoupe = retained
        tools.relativeOrigin = retained
        tools.rehomeMissingDisplays()
        #expect(tools.frozenCrosshair == nil && tools.frozenLoupe == retained && tools.relativeOrigin == retained)
    }

    @Test(.enabled(if: TestSession.visibleWindows), .timeLimit(.minutes(1)))
    func markerScreenshotsCoverRotatedRulersAndFullGuideLines() async throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let display = DesignTools.displayID(screen)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let permission = ScreenRecordingPermission(defaults: defaults, preflight: { true })
        let tools = DesignTools(defaults: defaults, windowSystem: WindowSystem(permission: permission))
        let frame = try testSnapshot()
        var regions = [CGRect]()
        let controller = DesignToolsController(state: tools, captureScreens: { [display: frame] },
            export: { _, region, _ in regions.append(region) })
        defer { controller.stop() }

        func capture() async throws -> CGRect {
            let count = regions.count
            tools.capture?(true)
            for _ in 0..<100 where regions.count == count { try await Task.sleep(for: .milliseconds(5)) }
            try #require(regions.count == count + 1)
            return regions[count]
        }
        tools.add(.ruler, screen: screen)
        tools.update {
            $0.x = 150; $0.y = 100; $0.width = 100; $0.angle = 180
            $0.calipers = true; $0.square = true; $0.height = 85
        }
        let ruler = try await capture()
        #expect(ruler.contains(CGPoint(x: 50, y: 169)))
        #expect(ruler.contains(CGPoint(x: 90, y: 15)))
        tools.add(.guides, screen: screen)
        tools.update { $0.x = 85; $0.y = 110 }
        let horizontal = try await capture()
        #expect(horizontal.contains(CGPoint(x: 0, y: 110)))
        #expect(horizontal.contains(CGPoint(x: 199, y: 110)))
        tools.update { $0.vertical = true }
        let vertical = try await capture()
        #expect(vertical.contains(CGPoint(x: 85, y: 0)))
        #expect(vertical.contains(CGPoint(x: 85, y: 199)))
    }

    @Test func refreshWindowsDiscardsLateResponsesAndRevokedAccess() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var allowed = true
        var attempts = 0
        var first: CheckedContinuation<[DesignWindow], Never>?
        let permission = ScreenRecordingPermission(defaults: defaults, preflight: { allowed })
        let system = WindowSystem(permission: permission, shareable: {
            attempts += 1
            switch attempts {
            case 1: return await withCheckedContinuation { first = $0 }
            case 3: throw CocoaError(.fileReadNoPermission)
            default: return [DesignWindow(id: 2, title: "Z"), DesignWindow(id: 3, title: "A")]
            }
        })
        let tools = DesignTools(defaults: defaults, windowSystem: system)
        tools.refreshWindows()
        let slow = tools.windowRefresh
        for _ in 0..<100 where first == nil { try await Task.sleep(for: .milliseconds(5)) }
        let pending = try #require(first)
        tools.refreshWindows()
        await tools.windowRefresh?.value
        pending.resume(returning: [DesignWindow(id: 1, title: "Old")])
        await slow?.value
        #expect(tools.availableWindows.map(\.id) == [3, 2])
        tools.refreshWindows()
        await tools.windowRefresh?.value
        #expect(tools.availableWindows.isEmpty && tools.error != nil)
        tools.refreshWindows()
        await tools.windowRefresh?.value
        #expect(tools.availableWindows.count == 2 && tools.error == nil)
        allowed = false
        tools.refreshWindows()
        #expect(attempts == 4)
        #expect(tools.availableWindows.isEmpty)
        #expect(tools.error?.contains("Screen Recording") == true)
    }

    @Test func hidingToolsDuringConsentDoesNotReopenLoupe() async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var allowed = false
        var gate: CheckedContinuation<Void, Never>?
        let permission = ScreenRecordingPermission(defaults: defaults, preflight: { allowed },
            requestAccess: {
                await withCheckedContinuation { gate = $0 }
                allowed = true
            })
        let tools = DesignTools(defaults: defaults, windowSystem: WindowSystem(permission: permission))
        let controller = DesignToolsController(state: tools, sampleScreens: { [:] },
            presentAlert: { _ in .alertFirstButtonReturn })
        defer { controller.stop() }
        controller.activate(.loupe)
        for _ in 0..<100 where gate == nil { try await Task.sleep(for: .milliseconds(5)) }
        let pending = try #require(gate)
        tools.hide()
        pending.resume()
        for _ in 0..<100 where permission.requesting { try await Task.sleep(for: .milliseconds(5)) }
        #expect(permission.granted)
        #expect(!tools.isActive && !tools.loupe)
    }

    @Test func attachedWindowResizeRequiresUniqueAccessibleMatch() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rect = CGRect(x: 100, y: 20, width: 600, height: 400)
        var allowed = false
        var prompts = 0
        var changes = [CGSize]()
        var candidates: [WindowSystem.ResizableWindow]?
        let system = WindowSystem(onScreen: { [12: .init(pid: 42, bounds: rect)] },
            trusted: { allowed }, openAccessibility: { prompts += 1 },
            resizable: { pid in pid == 42 ? candidates : nil })
        let tools = DesignTools(defaults: defaults, windowSystem: system)
        let marker = DesignMarker(tool: .overlay, display: 1, attachedWindow: 12)
        tools.markers = [marker]
        tools.selectMarker(marker.id)
        for width in [Double.nan, .infinity, 239, 16001] { tools.resizeAttachedWindow(width: width) }
        #expect(prompts == 0)
        tools.resizeAttachedWindow(width: 800)
        #expect(prompts == 1 && tools.error?.contains("Accessibility") == true)
        allowed = true
        tools.resizeAttachedWindow(width: 800)
        #expect(tools.error?.contains("does not expose") == true)
        let match = WindowSystem.ResizableWindow(bounds: rect.offsetBy(dx: 1, dy: 1)) {
            changes.append($0)
            return true
        }
        let unrelated = WindowSystem.ResizableWindow(bounds: rect.offsetBy(dx: 2, dy: 0)) { _ in
            Issue.record("Wrong window resized")
            return true
        }
        for windows in [[match, match], [unrelated], []] {
            candidates = windows
            tools.resizeAttachedWindow(width: 800)
            #expect(tools.error?.contains("unambiguously") == true)
        }
        #expect(changes.isEmpty)
        candidates = [.init(bounds: rect, resize: { _ in false })]
        tools.resizeAttachedWindow(width: 800)
        #expect(tools.error?.contains("cannot be resized") == true)
        candidates = [unrelated, match]
        tools.applyBreakpoint(800)
        #expect(changes == [CGSize(width: 800, height: 400)])
        #expect(tools.error == nil)
    }

    @Test(.enabled(if: TestSession.visibleWindows),
          .timeLimit(.minutes(1)))
    func designControllerHandlesDeniedCaptureMissingScreenAndRecovery() async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let display = DesignTools.displayID(try #require(NSScreen.main))
        let bounds = CGDisplayBounds(display)
        let rect = CGRect(x: 25, y: 30, width: 90, height: 110)
        var allowed = false
        var alerts = 0
        let fixture = try testSnapshot()
        @MainActor final class Source { var ready = false }
        let source = Source()
        var copies = [Bool]()
        var opened = 0
        let permission = ScreenRecordingPermission(defaults: defaults, preflight: { allowed },
            requestAccess: { allowed = true }, open: { _ in opened += 1 })
        let system = WindowSystem(permission: permission, onScreen: {
            [55: .init(pid: 23, bounds: rect.offsetBy(dx: bounds.minX, dy: bounds.minY))]
        })
        let tools = DesignTools(defaults: defaults, windowSystem: system)
        let capture: ScreenSnapshot.Capture = { source.ready ? [display: fixture] : [:] }
        let controller = DesignToolsController(state: tools, captureScreens: capture, sampleScreens: capture,
            export: { snapshot, region, copy in
                #expect(region == rect)
                let filtered = snapshot.pixels.bytes != fixture.pixels.bytes
                #expect(filtered)
                copies.append(copy)
            }, presentAlert: { _ in
                alerts += 1
                return alerts == 1 ? .alertSecondButtonReturn : .alertFirstButtonReturn
            })
        defer { controller.stop() }
        controller.activate(.loupe)
        #expect(!tools.loupe && alerts == 1)
        controller.activate(.screens)
        tools.capture?(true)
        #expect(tools.error?.contains("Screen Recording") == true)
        tools.error = nil
        tools.update { $0.attachedWindow = 55 }
        controller.activate(.loupe)
        for _ in 0..<50 where !tools.loupe { try await Task.sleep(for: .milliseconds(10)) }
        #expect(tools.loupe && permission.granted)
        controller.followWindows()
        #expect(tools.selected?.rect == rect)
        tools.capture?(false)
        for _ in 0..<50 where tools.error == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(tools.error != nil && copies.isEmpty)
        source.ready = true
        tools.vision = .blur
        tools.capture?(true)
        // The export should retain the effect chosen at the time of the click.
        tools.vision = .normal
        for _ in 0..<50 where copies.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(copies == [true] && tools.error == nil)
        tools.show?(.crosshair)
        #expect(tools.crosshair)
        tools.dismiss?()
        #expect(!tools.crosshair && tools.loupe)
        tools.hide()
        #expect(!tools.isActive)
        allowed = false
        controller.activate(.loupe)
        #expect(opened == 1 && !tools.loupe)
    }
}

extension OverlayStartupTests {
    @Test func accessibilityAttributesRejectMissingAndMalformedGeometry() throws {
        // The reference supplies identity only. Neither callback talks to another process.
        let app = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        var origin = CGPoint(x: -125, y: 32)
        var dimensions = CGSize(width: 320, height: 200)
        let point = try #require(AXValueCreate(.cgPoint, &origin))
        let size = try #require(AXValueCreate(.cgSize, &dimensions))
        var invalid = CGSize(width: -320, height: 200)
        let negative = try #require(AXValueCreate(.cgSize, &invalid))
        var values: [String: CFTypeRef] = [:]
        var proposed = CGSize.zero
        var writable = false
        func windows() -> [WindowSystem.ResizableWindow]? {
            WindowSystem.accessibilityWindows(for: app, read: { _, key in values[key as String] },
                writeSize: { _, value in
                    let decoded = AXValueGetValue(value, .cgSize, &proposed)
                    return decoded && writable
                })
        }
        #expect(windows() == nil)
        values[kAXWindowsAttribute] = [app] as CFArray
        #expect(windows()?.isEmpty == true)
        values[kAXPositionAttribute] = point
        for bad in [NSNumber(value: 1) as CFTypeRef, point, negative] {
            values[kAXSizeAttribute] = bad
            #expect(windows()?.isEmpty == true)
        }
        values[kAXSizeAttribute] = size
        let target = try #require(windows()?.first)
        #expect(target.bounds == CGRect(origin: origin, size: dimensions))
        let next = CGSize(width: 480, height: 240)
        #expect(!target.resize(next))
        writable = true
        #expect(target.resize(next))
        #expect(proposed == next)
    }
}
