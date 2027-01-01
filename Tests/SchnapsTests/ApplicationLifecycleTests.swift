import AppKit
import Carbon
import MeasurementCore
import SwiftUI
import Testing
@testable import Schnaps

extension OverlayStartupTests {
    @Test(.enabled(if: TestSession.visibleWindows),
          .timeLimit(.minutes(1)))
    func launchMenusShortcutConflictsAndPermissionFallback() async throws {
        let app = NSApplication.shared
        let previousMenu = app.mainMenu
        let previousWindows = app.windows
        let defaults = UserDefaults.standard
        let keys = [PreferenceKey.showMenuBar, PreferenceKey.showAllMenuBarTools, PreferenceKey.language,
                    PreferenceKey.defaultTool, PreferenceKey.tolerance, PreferenceKey.selectedTolerance,
                    PreferenceKey.freezeScreen, "showToolOverlay", "designMarkers.v1", "updateChannel"]
        let previous = keys.map { ($0, defaults.object(forKey: $0)) }
        let shortcuts = ShortcutSettings.shared
        let previousErrors = shortcuts.registrationErrors
        defaults.set("en", forKey: PreferenceKey.language)
        defaults.set(false, forKey: PreferenceKey.showAllMenuBarTools)
        defaults.set(false, forKey: PreferenceKey.showMenuBar)
        defaults.set(false, forKey: PreferenceKey.freezeScreen)
        defaults.set(true, forKey: "showToolOverlay")
        let suite = UUID().uuidString
        let isolated = try #require(UserDefaults(suiteName: suite))
        defer { isolated.removePersistentDomain(forName: suite) }
        var opened = 0
        let permission = ScreenRecordingPermission(defaults: isolated, preflight: { false },
            requestAccess: { throw CocoaError(.userCancelled) }, open: { _ in opened += 1 })
        let overlay = OverlayController(canCapture: { false })
        var active = Set<UInt32>()
        var answer = NSApplication.ModalResponse.alertThirdButtonReturn
        let delegate = AppDelegate(recordingPermission: permission, overlay: overlay,
            presentAlert: { alert in
                #expect(alert.buttons.count == 3)
                return answer
            },
            registerShortcut: { _, id in
                guard id != ShortcutAction.area.rawValue else { return nil }
                active.insert(id)
                return { active.remove(id) }
            })
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        defer {
            overlay.stop()
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
            for window in app.windows where !previousWindows.contains(window) && window.isVisible {
                window.close()
            }
            app.mainMenu = previousMenu
            for (key, value) in previous { defaults.set(value, forKey: key) }
            shortcuts.registrationErrors = previousErrors
            #expect(active.isEmpty)
        }
        #expect(shortcuts.registrationErrors.count == 1)
        #expect(active.count == ShortcutAction.allCases.count - 1)
        shortcuts.onRecordingChanged?(true)
        delegate.handleHotKey(ShortcutAction.frames.rawValue, pressed: true)
        #expect(!DesignTools.shared.isActive)
        #expect(active.isEmpty)
        #expect(shortcuts.checkAvailability?(ShortcutAction.area.defaultBinding) == true)
        #expect(active.isEmpty)
        shortcuts.onChange?()
        shortcuts.onRecordingChanged?(false)
        #expect(active.count == ShortcutAction.allCases.count - 1)
        // Route synthetic Carbon events to this process only, bypassing the global keyboard.
        func sendFramesKey(_ kind: Int, signature: OSType = 0x5343484E) throws -> OSStatus {
            var ref: EventRef?
            let result = CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind),
                                     GetCurrentEventTime(), 0, &ref)
            try #require(result == noErr)
            let event = try #require(ref)
            defer { ReleaseEvent(event) }
            var id = EventHotKeyID(signature: signature, id: ShortcutAction.frames.rawValue)
            let set = SetEventParameter(event, EventParamName(kEventParamDirectObject),
                                        EventParamType(typeEventHotKeyID), MemoryLayout.size(ofValue: id), &id)
            try #require(set == noErr)
            return SendEventToEventTarget(event, GetApplicationEventTarget())
        }
        _ = try sendFramesKey(kEventHotKeyPressed, signature: 0)
        let release = try sendFramesKey(kEventHotKeyReleased)
        #expect(release == noErr)
        delegate.handleHotKey(UInt32.max, pressed: true)
        #expect(!DesignTools.shared.isActive)
        let press = try sendFramesKey(kEventHotKeyPressed)
        #expect(press == noErr)
        #expect(DesignTools.shared.editing && DesignTools.shared.selected?.tool == .frames)
        delegate.handleHotKey(ShortcutAction.edit.rawValue, pressed: true)
        #expect(!DesignTools.shared.editing)
        delegate.handleHotKey(ShortcutAction.hide.rawValue, pressed: true)
        #expect(!DesignTools.shared.isActive)
        delegate.handleHotKey(ShortcutAction.copyColor.rawValue, pressed: true)
        delegate.handleHotKey(FloatingToolEscapeShortcut.identifier, pressed: false)
        let status = try #require(delegate.statusItem)
        func run(_ name: String, in menu: NSMenu?) throws {
            let item = try #require(menu?.item(withTitle: name))
            let action = try #require(item.action)
            #expect(app.sendAction(action, to: item.target, from: item))
        }
        #expect(status.menu?.item(withTitle: "Tool Overlay")?.state == .on)
        let toolbar = try #require(app.windows.first { $0.title == "Schnaps Tools" && $0.isVisible })
        let stack = try #require(toolbar.contentView?.subviews.compactMap { $0 as? NSStackView }.first)
        let buttons = stack.arrangedSubviews.compactMap { $0 as? NSButton }
        func invoke(_ name: String) throws {
            let button = try #require(buttons.first { $0.toolTip == name })
            let sent = button.sendAction(button.action, to: button.target)
            #expect(sent)
        }
        #expect(!toolbar.canBecomeMain)
        let palette = try #require(toolbar.delegate as? ToolOverlayController)
        let template = try #require(ScreenTemplate.tablets.first)
        palette.presentTemplateMenu = { menu, point, button in
            #expect(point.x == button.bounds.minX)
            guard let submenu = menu.items.compactMap(\.submenu).first(where: {
                ($0.items.first?.representedObject as? ScreenTemplate)?.id == template.id
            }) else {
                Issue.record("Missing tablet menu")
                return
            }
            submenu.performActionForItem(at: 0)
        }
        try invoke("Screens")
        #expect(DesignTools.shared.selected?.tool == .screens)
        #expect(DesignTools.shared.selected?.width == template.width)
        let tabletID = try #require(DesignTools.shared.selectedID)
        toolbar.cancelOperation(nil)
        #expect(DesignTools.shared.markers.first { $0.id == tabletID }?.isVisible == false)
        try invoke("Measure Area")
        #expect(overlay.isActive)
        let hiddenCanvas = try #require(overlay.activeCanvas)
        #expect(hiddenCanvas.window?.level == .screenSaver && hiddenCanvas.menuBarInset == 0)
        hiddenCanvas.reportCaptureFailure()
        #expect(hiddenCanvas.subviews.contains { $0 is CanvasNoticeView })
        try invoke("Text Inspector")
        #expect(!overlay.isActive)
        try invoke("Find Dimensions")
        try invoke("Frames")
        #expect(DesignTools.shared.selected?.tool == .frames)
        try invoke("Tool Inspector")
        #expect(!DesignTools.shared.editing)
        try invoke("Hide Tool Overlay")
        #expect(status.menu?.item(withTitle: "Tool Overlay")?.state == .off)
        defaults.set(true, forKey: PreferenceKey.showAllMenuBarTools)
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        #expect(status.menu?.item(withTitle: "Rulers") != nil)
        let tolerance = try #require(status.menu?.item(withTitle: "Color Tolerance")?.submenu)
        try run("Highest", in: tolerance)
        delegate.menuNeedsUpdate(tolerance)
        #expect(tolerance.item(withTitle: "Highest")?.state == .on)
        #expect(tolerance.items.filter { $0.state == .on }.count == 1)
        try run("Find Dimensions", in: status.menu)
        #expect(!overlay.isActive)
        answer = .alertFirstButtonReturn
        try run("Find Dimensions", in: status.menu)
        // Opening Settings can change the Dock and the available screen frame
        // before the consent task gets its first turn on the main actor.
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: app)
        for _ in 0..<50 where !permission.hasRequested { try await Task.sleep(for: .milliseconds(10)) }
        #expect(permission.hasRequested && !overlay.isActive)
        try run("Find Dimensions", in: status.menu)
        #expect(opened == 1)
        answer = .alertSecondButtonReturn
        delegate.handleHotKey(ShortcutAction.dimensions.rawValue, pressed: true)
        #expect(overlay.isActive)
        #expect(delegate.applicationShouldHandleReopen(app, hasVisibleWindows: true))
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: app)
        #expect(!overlay.isActive)
        defaults.set(true, forKey: PreferenceKey.showMenuBar)
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        let menu = try #require(status.menu)
        let button = try #require(status.button)
        #expect(button.title.isEmpty && button.toolTip == nil)
        #expect(status.length == NSStatusItem.variableLength)
        try run("Measure Area", in: status.menu)
        #expect(overlay.isActive)
        let statusWidth = status.length
        #expect(button.title == "Measure Area")
        #expect(button.image === MenuBarIcon.image(for: .measureArea))
        #expect(statusWidth > 0 && statusWidth < 180)
        let canvas = try #require(overlay.activeCanvas)
        let canvasWindow = try #require(canvas.window)
        #expect(canvasWindow.level.rawValue < NSWindow.Level.mainMenu.rawValue)
        let display = try #require(canvasWindow.screen)
        #expect(canvas.menuBarInset == display.frame.maxY - display.visibleFrame.maxY)
        canvas.reportScreenshotError("A detailed\nexport error")
        #expect(button.title == "Screenshot failed")
        #expect(status.length == statusWidth)
        #expect(button.accessibilityLabel()?.contains("A detailed\nexport error") == true)
        delegate.menuNeedsUpdate(menu)
        let header = try #require(menu.items.first?.view as? NSHostingView<MeasurementStatusView>)
        #expect(header.rootView.mode == .area)
        #expect(header.rootView.notice?.detail == "A detailed\nexport error")
        #expect(header.frame.width > 0 && header.frame.height > 0)
        #expect(menu.item(withTitle: "Start Measuring") == nil)
        #expect(menu.item(withTitle: "Rulers") != nil)
        try run("Stop Measuring", in: menu)
        #expect(!overlay.isActive && button.title.isEmpty)
        delegate.menuNeedsUpdate(menu)
        #expect(menu.items.first?.view == nil)
        #expect(menu.item(withTitle: "Start Measuring") != nil)
        defaults.set(MeasurementMode.area.rawValue, forKey: PreferenceKey.defaultTool)
        delegate.startDefaultTool()
        #expect(overlay.isActive)
        delegate.handleHotKey(ShortcutAction.area.rawValue, pressed: true)
        #expect(!overlay.isActive)
        try run("Rulers", in: status.menu)
        #expect(DesignTools.shared.selected?.tool == .ruler)
        try run("Remove All Rulers & Guides", in: status.menu)
        #expect(DesignTools.shared.markers.allSatisfy { $0.tool != .ruler && $0.tool != .guides })
        let screens = try #require(status.menu?.item(withTitle: "Screens")?.submenu)
        let devices = try #require(screens.items.compactMap(\.submenu).first)
        let device = try #require(devices.items.first)
        try run(device.title, in: devices)
        #expect(DesignTools.shared.selected?.tool == .screens)
        let designMenu = try #require(status.menu?.item(withTitle: "Design Tools")?.submenu)
        try run("Remove All Markers", in: designMenu)
        #expect(!DesignTools.shared.hasVisibleMarkers)
        try run("Edit on Screen", in: designMenu)
        try run("Hide Design Tools", in: designMenu)
        #expect(!DesignTools.shared.editing)
        try run("Tool Overlay", in: status.menu)
        try run("Tool Inspector…", in: designMenu)
        toolbar.close()
        #expect(status.menu?.item(withTitle: "Tool Overlay")?.state == .off)
        try run("Text Inspector…", in: designMenu)
        let browser = BrowserPreview.shared
        let width = browser.width
        let grid = browser.grid
        defer { browser.width = width; browser.grid = grid }
        browser.width = 701
        browser.grid = true
        try run("Responsive Web Preview…", in: designMenu)
        try run("Image & Window Preview…", in: designMenu)
        ImagePreview.shared.moveToDisplay()
        let system = WindowSystem()
        let browserWindow = try #require(app.windows.first { $0.isVisible && $0.identifier == BrowserPreview.windowIdentifier })
        let browserID = UInt32(browserWindow.windowNumber)
        browserWindow.display()
        for _ in 0..<60 where system.onScreen()[browserID] == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(system.onScreen()[browserID]?.pid == ProcessInfo.processInfo.processIdentifier)
        if TestSession.screenCapture {
            try #require(CGPreflightScreenCaptureAccess())
            let approved = ScreenRecordingPermission(defaults: isolated)
            await approved.request()
            #expect(approved.granted)
            var available = try await system.shareable()
            for _ in 0..<10 where !available.contains(where: { $0.id == browserID }) {
                try await Task.sleep(for: .milliseconds(100))
                available = try await system.shareable()
            }
            #expect(available.contains { $0.id == browserID })
        }
        try run("About Schnaps", in: app.mainMenu?.items.first?.submenu)
        #expect(delegate.applicationShouldHandleReopen(app, hasVisibleWindows: false))
        #expect(delegate.applicationShouldTerminate(app) == .terminateNow)
    }
}
