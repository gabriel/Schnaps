import AppKit
import MeasurementCore
import SwiftUI
import WebKit
import Testing
@testable import Schnaps

/// Exercise the controls of our own hosting view, without sending events to
/// the desktop or requiring Accessibility access to another process.
@MainActor
private struct Controls {
    let window: NSWindow

    static func hosting<Content: View>(_ content: Content, width: CGFloat = 600,
                                       _ test: (Controls) async throws -> Void) async throws {
        let host = ViewHost(content, width: width, height: 1500)
        defer { host.panel.close() }
        try await exercise(host.panel, test)
    }

    static func exercise(_ window: NSWindow, _ test: (Controls) async throws -> Void) async throws {
        // SwiftUI creates accessibility nodes lazily. This application-level
        // attribute has no NSAccessibilityProtocol equivalent.
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = NSApp.accessibilityAttributeValue(enhanced) as? Bool ?? false
        NSApp.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApp.accessibilitySetValue(previous, forAttribute: enhanced) }
        window.contentView?.layoutSubtreeIfNeeded()
        try await test(Controls(window: window))
    }

    // SwiftUI can expose both a swatch and its button under the same label.
    func elements(role: NSAccessibility.Role? = nil, name: String? = nil) -> [AnyObject] {
        var matches = [AnyObject]()
        func visit(_ node: AnyObject) {
            let kind = node.accessibilityRole?()
            if role == kind || (role == nil && (kind == .button || kind == .link || kind == .checkBox)) {
                if name == nil || node.accessibilityLabel?() == name || (node as? NSButton)?.title == name {
                    matches.append(node)
                }
            }
            if kind == .window || kind == .group || kind == .scrollArea || kind == .splitGroup
                || kind == .sheet || kind == .list || kind == .row {
                for child in node.accessibilityChildren?() ?? [] { visit(child as AnyObject) }
            }
        }
        window.contentView?.layoutSubtreeIfNeeded()
        visit(window)
        return matches
    }

    func element(_ name: String, role: NSAccessibility.Role? = nil, requireEnabled: Bool = false) async throws -> AnyObject {
        // SwiftUI can publish a model change before updating a button's
        // enabled state. Re-read the node rather than retrying an action.
        func match() -> AnyObject? {
            elements(role: role, name: name).first { !requireEnabled || $0.isAccessibilityEnabled?() != false }
        }
        for _ in 0..<100 {
            if let control = match() { return control }
            try await Task.sleep(for: .milliseconds(10))
        }
        return try #require(match(), "Missing or disabled control: \(name)")
    }

    func press(_ name: String) async throws {
        let control = try await element(name, requireEnabled: true)
        try #require(control.accessibilityPerformPress?() == true, "Could not press \(name)")
        await Task.yield()
    }
}

extension OverlayStartupTests {
    @Test func rulerInspectorActionsPersistAcrossSessions() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = DesignTools(defaults: defaults)
        tools.show = { [weak tools] in tools?.add($0) }
        try await Controls.hosting(ToolInspectorView(tools: tools)) { ui in
            try await ui.press("Add Marker")
            let first = try #require(tools.selected)
            _ = try await ui.element("Rotate 90°")
            // Form switches expose their labels as separate text nodes.
            // Toggle the second switch (Lock position) and verify the model.
            let switches = ui.elements(role: .checkBox)
            try #require(switches.count >= 2)
            _ = switches[1].accessibilityPerformPress?()
            #expect(tools.selected?.locked == true)
            _ = switches[1].accessibilityPerformPress?()
            #expect(tools.selected?.locked == false)
            try await ui.press("Rotate 90°")
            #expect(tools.selected?.angle == 90)
            try await ui.press("Duplicate")
            #expect(tools.markers.count == 2)
            #expect(tools.selected?.id != first.id)
            #expect(tools.selected?.x == first.x + 20)
            try await ui.press("Remove")
            #expect(tools.selected?.id == first.id)
        }
        let reopened = DesignTools(defaults: defaults)
        #expect(reopened.markers == tools.markers)
        #expect(!reopened.visible)
    }

    @Test func crosshairInspectorResetsOriginAndResumesTracking() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = DesignTools(defaults: defaults)
        tools.selectTool(.crosshair)
        tools.show = { [weak tools] tool in
            #expect(tool == .crosshair)
            tools?.crosshair.toggle()
        }
        try await Controls.hosting(ToolInspectorView(tools: tools)) { ui in
            _ = try await ui.element("Reset Origin")
            let trigger = try #require(ui.elements(role: .checkBox).first)
            _ = trigger.accessibilityPerformPress?()
            #expect(tools.crosshair)
            tools.relativeOrigin = CGPoint(x: 20, y: 50)
            tools.frozenCrosshair = CGPoint(x: 51, y: 52)
            try await ui.press("Reset Origin")
            #expect(tools.relativeOrigin == nil && tools.frozenCrosshair != nil)
            try await ui.press("Follow Pointer")
            #expect(tools.frozenCrosshair == nil)
        }
    }

    @Test func textInspectorConversionActions() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let board = NSPasteboard.withUniqueName()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: file)
        }
        let session = TextInspectorSession(defaults: defaults, dialogs: FileDialogs(choose: { _ in file }),
                                           pasteboard: board)
        try Data("A & <B>".utf8).write(to: file)
        try await Controls.hosting(TextInspectorView(session: session), width: 900) { ui in
            try await ui.press("Repair UTF-8")
            #expect(session.error != nil)
            try await ui.press("Open File…")
            #expect(session.input == "A & <B>" && session.error == nil)
            try await ui.press("Encode")
            #expect(session.output == "A &amp; &lt;B&gt;")
            try await ui.press("Use Result")
            #expect(session.output.isEmpty)
            try await ui.press("Decode")
            #expect(session.output == "A & <B>")
            try await ui.press("Copy Result")
            #expect(board.string(forType: .string) == session.output)
        }
    }
}

extension OverlayStartupTests {
    @Test(.enabled(if: TestSession.visibleWindows))
    func inspectorLinksOpenAndReusePreviews() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = DesignTools(defaults: defaults)
        tools.add(.overlay)
        let editing = DesignTools.shared.editing
        defer { DesignTools.shared.editing = editing }
        try await Controls.hosting(ToolInspectorView(tools: tools, pane: .workspace)) { ui in
            try await ui.press("Image & Window Preview")
            let image = try #require(NSApp.windows.first { $0.isVisible && $0.delegate === ImagePreview.shared })
            defer { image.close() }
            try await ui.press("Responsive Web Preview")
            let browser = try #require(NSApp.windows.first {
                $0.isVisible && $0.identifier == BrowserPreview.windowIdentifier
            })
            defer { browser.close() }
            #expect(browser.isVisible)
            browser.close()
            try await Controls.hosting(ToolInspectorView(tools: tools)) { inspector in
                try await inspector.press("Open Responsive Preview…")
                #expect(browser.isVisible)
            }
        }
    }

    @Test func workspaceActionsRecoverAfterInvalidLayout() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let layout = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: layout)
        }
        let tools = DesignTools(defaults: defaults, dialogs: FileDialogs(choose: { _ in layout }))
        tools.add(.ruler)
        tools.add(.guides)
        tools.add(.screens)
        try await Controls.hosting(ToolInspectorView(tools: tools, pane: .workspace)) { ui in
            try await ui.press("Save Layout…")
            let data = try Data(contentsOf: layout)
            try await ui.press("Remove All Rulers & Guides")
            #expect(tools.markers.map(\.tool) == [.screens])
            try Data("[\"#0056FF\"]".utf8).write(to: layout)
            try await ui.press("Load Layout…")
            #expect(tools.error != nil && tools.markers.count == 1)
            try data.write(to: layout)
            try await ui.press("Load Layout…")
            #expect(tools.error == nil)
            #expect(tools.markers.map(\.tool) == [.ruler, .guides, .screens])
            try await ui.press("Hide All")
            #expect(!tools.visible && !tools.editing)
            try await ui.press("Remove All Markers")
            #expect(DesignTools(defaults: defaults).markers.isEmpty)
        }
    }

    @Test(.enabled(if: TestSession.visibleWindows))
    func displayPreviewCapturesOnlyWhenPixelsAreNeeded() async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let permission = ScreenRecordingPermission(defaults: defaults, preflight: { true })
        let tools = DesignTools(defaults: defaults, windowSystem: WindowSystem(permission: permission))
        let display = DesignTools.displayID(try #require(NSScreen.main))
        let frame = try testSnapshot()
        var captures = 0
        let controller = DesignToolsController(state: tools, captureScreens: {
            captures += 1
            return [display: frame]
        })
        defer { controller.stop() }
        controller.activate(.screens)
        tools.editing = false
        try await Task.sleep(for: .milliseconds(100))
        #expect(captures == 0)
        tools.retinaPreview = true
        for _ in 0..<100 where captures == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(captures > 0)
        let canvas = try #require(NSApp.windows.compactMap { $0.contentView as? DesignCanvas }
            .first { $0.state === tools && DesignTools.displayID($0.display) == display })
        #expect(canvas.snapshot?() != nil)
        // Disabling the last pixel consumer must restore a transparent screen marker.
        tools.retinaPreview = false
        #expect(tools.hasVisibleMarkers)
        #expect(canvas.snapshot?() == nil)
        let stopped = captures
        try await Task.sleep(for: .milliseconds(300))
        #expect(captures == stopped)
        controller.activate(.loupe)
        for _ in 0..<100 where canvas.snapshot?() == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(canvas.snapshot?() != nil)
        controller.activate(.loupe)
        #expect(tools.hasVisibleMarkers && canvas.snapshot?() == nil)
        tools.hide()
    }

    @Test func screenInspectorGeometryAndGrid() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = DesignTools(defaults: defaults)
        let screen = try #require(NSScreen.main)
        tools.add(.screens, screen: screen)
        tools.update { $0.width = 600 }
        try await Controls.hosting(ToolInspectorView(tools: tools)) { ui in
            try await ui.press("Apply Template")
            let phone = ScreenTemplate.standardPhone
            #expect(tools.selected?.width == phone.width)
            try await ui.press("Portrait / Landscape")
            #expect(tools.selected?.height == phone.width)
            try await ui.press("Center on Display")
            #expect(tools.selected?.rect.midX == screen.frame.width / 2)
            #expect(tools.selected?.rect.midY == screen.frame.height / 2)
            let grid = ui.elements(role: .incrementor)
            try #require(grid.count == 2)
            // Use the control's action. AppKit's simulated stepper tracking can
            // stop SwiftPM's main run loop after the test has already returned.
            for element in grid {
                let stepper = try #require((element as? NSCell)?.controlView as? NSStepper ?? element as? NSStepper)
                stepper.doubleValue += stepper.increment
                let sent = stepper.sendAction(stepper.action, to: stepper.target)
                #expect(sent)
            }
            let opacity = try await ui.element("Opacity", role: .slider)
            _ = opacity.accessibilityPerformIncrement?()
            #expect((tools.selected?.opacity ?? 0) > 0.6)
            #expect(tools.selected?.columns == 2 && tools.selected?.rows == 2)
            let laptop = try #require(ScreenTemplate.otherDevices.first)
            tools.add(.screens, screen: screen, screenTemplate: laptop)
            await Task.yield()
            try await ui.press("Apply Template")
            #expect(tools.selected?.rect.size == CGSize(width: laptop.width, height: laptop.height))
            #expect(tools.selected?.topInset == laptop.top)
        }
    }

    @Test func mockupInspectorImageBreakpointsAndWindowErrors() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let image = directory.appendingPathComponent("test.png")
        try NSBitmapImageRep(cgImage: testSnapshot().image).representation(using: .png, properties: [:])?.write(to: image)
        let permission = ScreenRecordingPermission(defaults: defaults, preflight: { false })
        let tools = DesignTools(defaults: defaults, imageFolder: directory,
                                windowSystem: WindowSystem(permission: permission), dialogs: FileDialogs(choose: { _ in image }))
        tools.add(.overlay)
        var captures: [Bool] = []
        tools.capture = { captures.append($0) }
        try await Controls.hosting(ToolInspectorView(tools: tools)) { ui in
            try await ui.press("Refresh Windows")
            #expect(tools.error != nil && tools.availableWindows.isEmpty)
            try await ui.press("Dismiss")
            #expect(tools.error == nil)
            try await ui.press("Choose Image…")
            let marker = try #require(DesignTools(defaults: defaults, imageFolder: directory).markers.first)
            #expect(marker.imageName != nil && marker.width == 200 && marker.height == 200)
            try await ui.press("Apply Breakpoint")
            #expect(tools.selected?.width == 960)
            try await ui.press("Next Breakpoint")
            #expect(tools.selected?.width == 1024)
            tools.update { $0.width = 320 }
            try await ui.press("Next Breakpoint")
            #expect(tools.selected?.width == 375)
            tools.update { $0.width = 500 }
            try await ui.press("Next Breakpoint")
            #expect(tools.selected?.width == 768)
            try await ui.press("Remove Image")
            #expect(tools.selected?.imageName == nil)
            try await ui.press("Copy Screenshot")
            try await ui.press("Save Screenshot")
            #expect(captures == [true, false])
        }
        tools.attachImage(NSImage(cgImage: try testSnapshot().image, size: CGSize(width: 400, height: 400)))
        #expect(tools.selected?.rect.size == CGSize(width: 200, height: 200))
    }

    @Test func loupeInspectorUsesPrivateClipboardAndPalette() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let board = NSPasteboard.withUniqueName()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: url)
        }
        var choice: URL? = url
        let dialogs = FileDialogs(choose: { _ in choice }, confirm: { _ in .alertSecondButtonReturn })
        let tools = DesignTools(defaults: defaults, dialogs: dialogs, pasteboard: board)
        tools.selectTool(.loupe)
        tools.colorSample = InspectorColor(hex: "#B83254")
        try await Controls.hosting(ToolInspectorView(tools: tools)) { ui in
            try await ui.press("Set Contrast Reference")
            #expect(tools.contrast == "1.00:1")
            try await ui.press("Copy Color")
            #expect(board.string(forType: .string) == "#B83254")
            try await ui.press("Save Swatch")
            #expect(tools.swatches == ["#B83254"])
            try Data("invalid".utf8).write(to: url)
            try await ui.press("Import Palette…")
            let error = try #require(tools.error)
            choice = nil
            try await ui.press("Import Palette…")
            #expect(tools.error == error && tools.swatches == ["#B83254"])
            choice = url
            try Data("[\"#0056ff\",\"#B83254\"]".utf8).write(to: url)
            try await ui.press("Import Palette…")
            #expect(tools.error == nil)
            #expect(DesignTools(defaults: defaults).swatches == ["#B83254", "#0056FF"])
            try await ui.press("#0056FF")
            #expect(board.string(forType: .string) == "#0056FF")
            try await ui.press("Clear…")
            #expect(DesignTools(defaults: defaults).swatches.isEmpty)
        }
    }

    @Test func textInspectorCharacterActions() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = TextInspectorSession(defaults: defaults)
        session.query = "U+2605"
        try await session.waitForSearch()
        try await Controls.hosting(TextInspectorView(session: session, pane: .unicode), width: 900) { ui in
            try await ui.press("BLACK STAR")
            #expect(session.input == "★")
        }
        try await Controls.hosting(TextInspectorView(session: session, pane: .palette), width: 900) { ui in
            try await ui.press("Save Input to Palette")
            #expect(TextInspectorSession(defaults: defaults).favorites == ["★"])
            try await ui.press("★")
            #expect(session.input == "★★")
            try await ui.press("Remove")
            #expect(TextInspectorSession(defaults: defaults).favorites.isEmpty)
        }
        session.input = "éﬁ"
        try await Controls.hosting(TextInspectorView(session: session, pane: .characters), width: 900) { ui in
            try await ui.press("Decompose NFD")
            #expect(session.input.unicodeScalars.count == 3)
            try await ui.press("Compose NFC")
            #expect(session.input.unicodeScalars.count == 2)
            try await ui.press("Compatibility NFKC")
            #expect(session.input == "éfi")
        }
    }
}

extension OverlayStartupTests {
    @Test func settingsActionsUseConfiguredSoundsFolderAndPadding() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.register(defaults: MeasurementPreferences.defaults)
        defaults.set("Tink", forKey: PreferenceKey.screenshotCopySound)
        defaults.set("Glass", forKey: PreferenceKey.screenshotSaveSound)
        let folder = FileManager.default.temporaryDirectory
        defaults.set(folder.appendingPathComponent(suite).path, forKey: PreferenceKey.screenshotFolder)
        let navigation = SettingsNavigation()
        navigation.pane = .screenshots
        var sounds = [ScreenshotSound]()
        let updates = UpdateSettings(updater: MockUpdater(), channels: UpdateChannelSettings(defaults: defaults),
                                     supportsUpdates: false)
        let view = SettingsView(navigation: navigation, updates: updates,
            loginItem: LoginItem(service: MockLoginService()), dialogs: FileDialogs(choose: { _ in folder }),
            previewSound: { sounds.append($0) })
        try await Controls.hosting(view.defaultAppStorage(defaults), width: 900) { ui in
            try await ui.press(L("Preview copy sound"))
            try await ui.press(L("Preview save sound"))
            #expect(sounds == [.tink, .glass])
            try await ui.press(suite)
            #expect(defaults.string(forKey: PreferenceKey.screenshotFolder) == folder.path)
            let slider = try await ui.element(L("Padding"), role: .slider)
            _ = slider.accessibilityPerformIncrement?()
            let padding = defaults.integer(forKey: PreferenceKey.screenshotPadding)
            #expect(padding > 0 && padding < 100)
            try await ui.press(L("Auto"))
            #expect(defaults.integer(forKey: PreferenceKey.screenshotPadding) == 101)
            #expect(defaults.integer(forKey: PreferenceKey.manualScreenshotPadding) == padding)
        }
    }

    @Test func settingsActionsResetAppearanceAndTolerance() async throws {
        let defaults = UserDefaults.standard
        let keys = Array(MeasurementPreferences.defaults.keys)
            + [PreferenceKey.selectedTolerance, UpdateChannelSettings.preferenceKey]
        let previous = keys.map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in previous { defaults.set(value, forKey: key) } }
        defaults.set(false, forKey: PreferenceKey.animations)
        defaults.set(19, forKey: PreferenceKey.toleranceMedium)
        let updates = UpdateSettings(updater: MockUpdater(), channels: UpdateChannelSettings(),
                                     supportsUpdates: false)
        for pane in [SettingsPane.appearance, .tolerance] {
            let navigation = SettingsNavigation()
            navigation.pane = pane
            let view = SettingsView(navigation: navigation, updates: updates,
                                    loginItem: LoginItem(service: MockLoginService()))
            try await Controls.hosting(view, width: 900) { ui in
                if pane == .tolerance {
                    let slider = try await ui.element(L(TolerancePreset.medium.title), role: .slider)
                    _ = slider.accessibilityPerformIncrement?()
                    #expect(defaults.integer(forKey: PreferenceKey.toleranceMedium) > 19)
                }
                try await ui.press(L("Restore Defaults"))
            }
        }
        #expect(defaults.object(forKey: PreferenceKey.animations) as? Bool != false)
        #expect(MeasurementPreferences.threshold(.medium) == TolerancePreset.medium.defaultThreshold)
        #expect(MeasurementPreferences.selectedTolerance == .low)
    }

    @Test(.enabled(if: TestSession.visibleWindows))
    func shortcutEditorActionsRestoreAndClear() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ShortcutSettings(defaults: defaults)
        var transitions = [Bool]()
        settings.onRecordingChanged = { transitions.append($0) }
        try await Controls.hosting(ShortcutEditor(settings: settings), width: 700) { ui in
            ui.window.orderFront(nil)
            try await ui.press("Change Measure Area shortcut")
            for _ in 0..<100 where ui.window.attachedSheet == nil { try await Task.sleep(for: .milliseconds(10)) }
            let sheet = try #require(ui.window.attachedSheet)
            for _ in 0..<100 where !(sheet.firstResponder is ShortcutKeyCapture.KeyView) {
                try await Task.sleep(for: .milliseconds(10))
            }
            let field = try #require(sheet.firstResponder as? ShortcutKeyCapture.KeyView)
            let reserved = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: .command, timestamp: 0, windowNumber: sheet.windowNumber, context: nil,
                characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13))
            let recorder = Controls(window: sheet)
            let initialLabels = recorder.elements(role: .staticText).count
            field.keyDown(with: reserved)
            #expect(settings.binding(for: .area) == ShortcutAction.area.defaultBinding)
            for _ in 0..<100 where recorder.elements(role: .staticText).count == initialLabels {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(recorder.elements(role: .staticText).count > initialLabels)
            try await recorder.press("Clear Shortcut")
            for _ in 0..<100 where transitions.last != false { try await Task.sleep(for: .milliseconds(10)) }
            #expect(transitions == [true, false])
            #expect(!ShortcutSettings(defaults: defaults).binding(for: .area).enabled)
            try await ui.press("Restore Default Shortcuts")
            #expect(ShortcutSettings(defaults: defaults).binding(for: .area) == ShortcutAction.area.defaultBinding)
        }
    }
}

extension OverlayStartupTests {
    @Test func imagePreviewActionsUseMockWindowAndLiveSources() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let board = NSPasteboard.withUniqueName()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".png")
        defer {
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: file)
        }
        let fixture = NSBitmapImageRep(cgImage: try testSnapshot().image)
        try fixture.representation(using: .png, properties: [:])?.write(to: file)
        var allowed = true
        let permission = ScreenRecordingPermission(defaults: defaults, preflight: { allowed })
        let tools = DesignTools(defaults: defaults, windowSystem: WindowSystem(permission: permission,
            shareable: { [DesignWindow(id: 15, title: "Test window")] }))
        let model = ImagePreview(pasteboard: board, dialogs: FileDialogs(choose: { _ in file }),
            captureWindow: { _ in NSImage(size: NSSize(width: 99, height: 101)) })
        defer { model.setLive(false) }
        try await Controls.hosting(ImagePreviewView(model: model, tools: tools), width: 900) { ui in
            try await ui.press("Open File…")
            #expect(model.source == .file && model.image != nil && model.live)
            let first = try #require(model.image)
            model.readFile()
            #expect(model.image === first)
            try await ui.press("Live")
            #expect(!model.live)
            try await ui.press("Paste Image")
            #expect(model.image == nil && model.error != nil)
            try await ui.press("Refresh Windows")
            await tools.windowRefresh?.value
            #expect(tools.availableWindows.map(\.id) == [15])
            model.windowID = 15
            try await ui.press("Preview Window")
            try #require(model.source == .window && model.live)
            await model.readWindow()
            #expect(model.image?.size.width == 99 && model.error == nil)
            try await ui.press("Move")
            allowed = false
            try await ui.press("Refresh Windows")
            await tools.windowRefresh?.value
            #expect(model.windowListError?.contains("Screen Recording") == true)
            #expect(model.windowID == nil && !model.live && model.image == nil)
            allowed = true
            try await ui.press("Refresh Windows")
            await tools.windowRefresh?.value
            #expect(model.windowListError == nil && tools.availableWindows.map(\.id) == [15])
        }
    }

    @Test(.enabled(if: TestSession.visibleWindows), .timeLimit(.minutes(1)))
    func browserPreviewActionsValidateAndExportLocalPage() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = BrowserPreview(dialogs: FileDialogs(choose: { panel in
            directory.appendingPathComponent(panel.nameFieldStringValue)
        }), navigate: { view, _ in
            view.loadHTMLString("<body style='background:green'>Preview</body>", baseURL: nil)
        })
        model.show()
        let window = try #require(NSApp.windows.first { $0.isVisible && $0.identifier == BrowserPreview.windowIdentifier })
        defer { window.close() }
        try await Controls.exercise(window) { ui in
            model.address = "https://"
            try await ui.press("Open")
            #expect(model.error != nil && !model.canExport)
            for _ in 0..<100 where window.attachedSheet == nil { try await Task.sleep(for: .milliseconds(10)) }
            let alert = try #require(window.attachedSheet)
            let ok = try #require(alert.defaultButtonCell)
            ok.performClick(nil)
            for _ in 0..<100 where window.attachedSheet != nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(model.error == nil)
            model.address = "https://example.invalid"
            try await ui.press("Open")
            for _ in 0..<200 where !model.canExport { try await Task.sleep(for: .milliseconds(25)) }
            try #require(model.canExport)
            for format in ["PNG", "PDF"] {
                try await ui.press("Full-page " + format)
                for _ in 0..<200 where model.busy { try await Task.sleep(for: .milliseconds(25)) }
                try #require(model.canExport && model.error == nil)
                let file = directory.appendingPathComponent("Schnaps Page." + format.lowercased())
                let data = try Data(contentsOf: file)
                #expect(data.starts(with: format == "PNG" ? [0x89, 0x50, 0x4E, 0x47] : [0x25, 0x50, 0x44, 0x46]))
            }
        }
    }
}
