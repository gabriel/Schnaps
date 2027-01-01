import AppKit
import MeasurementCore
import SwiftUI
import Testing
@testable import Schnaps

/// Render in an offscreen panel. Compare panes in the same run instead of
/// keeping reference images tied to a particular version of macOS.
@MainActor
final class ViewHost {
    let panel: NSPanel
    init<V: View>(_ view: V, width: CGFloat = 900, height: CGFloat = 1300) {
        _ = NSApplication.shared
        panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: width, height: height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: view)
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    func renderSplitView() async throws -> Data {
        // macOS 15 installs NavigationSplitView's columns on a later run-loop
        // turn. Synchronous layout alone can capture an empty hosting view.
        try await Task.sleep(for: .milliseconds(100))
        return try render()
    }

    func render() throws -> Data {
        let view = try #require(panel.contentView)
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
}

extension OverlayStartupTests {
    @Test func settingsPanesShowTheirControls() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = MockLoginService()
        service.status = .requiresApproval
        let permission = ScreenRecordingPermission(defaults: defaults, preflight: { false })
        let updater = MockUpdater()
        let updates = UpdateSettings(updater: updater, channels: UpdateChannelSettings(defaults: defaults),
                                     supportsUpdates: true)
        let savedErrors = ShortcutSettings.shared.registrationErrors
        defer { ShortcutSettings.shared.registrationErrors = savedErrors }
        ShortcutSettings.shared.registrationErrors = ["Shortcut already in use"]
        var outputs = Set<Data>()
        for pane in SettingsPane.allCases {
            let navigation = SettingsNavigation()
            navigation.pane = pane
            let view = SettingsView(navigation: navigation, updates: updates, loginItem: LoginItem(service: service),
                                    recordingPermission: permission).defaultAppStorage(defaults)
            let host = ViewHost(view)
            defer { host.panel.close() }
            if pane == .general {
                service.status = .enabled
                NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
            }
            let rendered = try await host.renderSplitView()
            outputs.insert(rendered)
        }
        #expect(outputs.count == SettingsPane.allCases.count)
        let navigation = SettingsNavigation()
        navigation.pane = .about
        updates.channel = .beta
        let beta = ViewHost(SettingsView(navigation: navigation, updates: updates))
        defer { beta.panel.close() }
        let betaImage = try await beta.renderSplitView()
        let disabled = UpdateSettings(updater: updater, channels: UpdateChannelSettings(defaults: defaults),
                                      supportsUpdates: false)
        let debug = ViewHost(SettingsView(navigation: navigation, updates: disabled))
        defer { debug.panel.close() }
        let debugImage = try await debug.renderSplitView()
        #expect(betaImage != debugImage)
    }

    @Test func inspectorRendersEveryToolAndWorkspace() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = DesignTools(defaults: defaults)
        let empty = ViewHost(ToolInspectorView(tools: tools), width: 460)
        defer { empty.panel.close() }
        var outputs = Set([try empty.render()])
        tools.swatches = ["#123456"]
        tools.availableWindows = [DesignWindow(id: 19, title: "Fixture")]
        tools.colorSample = InspectorColor(hex: "#FF0000")
        for tool in DesignTool.allCases {
            if tool == .loupe || tool == .crosshair {
                tools.selectTool(tool)
            } else {
                tools.add(tool)
                if tool == .overlay { tools.update { $0.attachedWindow = 19 } }
            }
            let host = ViewHost(ToolInspectorView(tools: tools), width: 460)
            defer { host.panel.close() }
            outputs.insert(try host.render())
            #expect(tools.tool == tool)
        }
        tools.error = "Sample error"
        let workspace = ViewHost(ToolInspectorView(tools: tools, pane: .workspace), width: 460)
        defer { workspace.panel.close() }
        outputs.insert(try workspace.render())
        #expect(outputs.count == DesignTool.allCases.count + 2)
    }

    @Test func textInspectorRendersAllPanesWithoutChangingInput() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["A", "é"], forKey: "characterPalette")
        defaults.set(["A": "Helvetica"], forKey: "characterPaletteFonts")
        let session = TextInspectorSession(defaults: defaults)
        session.input = "Aé👩🏽‍💻"
        session.query = "U+00E9"
        var outputs = Set<Data>()
        for pane in TextPane.allCases {
            let host = ViewHost(TextInspectorView(session: session, pane: pane))
            defer { host.panel.close() }
            outputs.insert(try await host.renderSplitView())
            #expect(session.input == "Aé👩🏽‍💻")
        }
        #expect(outputs.count == TextPane.allCases.count)
        session.input = ""
        session.removeCharacter("A")
        session.removeCharacter("é")
        for pane in [TextPane.palette, .characters] {
            let empty = ViewHost(TextInspectorView(session: session, pane: pane))
            defer { empty.panel.close() }
            let rendered = try await empty.renderSplitView()
            #expect(!outputs.contains(rendered))
        }
    }

    @Test func unicodeResultsRefreshWithoutReopeningThePane() async throws {
        let session = TextInspectorSession()
        let host = ViewHost(TextInspectorView(session: session, pane: .unicode))
        defer { host.panel.close() }
        func render(_ query: String) async throws -> Data {
            session.query = query
            try await session.waitForSearch()
            return try await host.renderSplitView()
        }
        let partial = try await render("U+260")
        #expect(session.matches.first?.code == "U+0260")
        let completed = try await render("U+2605")
        #expect(session.matches.first?.character == "★")
        #expect(partial != completed)
        let empty = try await render("fa-no-such-icon")
        #expect(!session.searching && session.matches.isEmpty)
        #expect(empty != completed)
    }
}

extension OverlayStartupTests {
    @Test func recorderRejectsConflictsIgnoresRepeatAndAcceptsAFreeKey() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ShortcutSettings(defaults: defaults)
        var closed = 0
        let sheet = ShortcutRecordingSheet(action: .area, settings: settings, close: { closed += 1 })
        let host = ViewHost(sheet, width: 380, height: 240)
        defer { host.panel.close() }
        func capture(in view: NSView) -> ShortcutKeyCapture.KeyView? {
            if let field = view as? ShortcutKeyCapture.KeyView { return field }
            for subview in view.subviews {
                if let field = capture(in: subview) { return field }
            }
            return nil
        }
        let root = try #require(host.panel.contentView)
        let field = try #require(capture(in: root))
        let old = settings.binding(for: .area)
        func press(_ code: UInt16, _ text: String, repeating: Bool = false) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: 0, windowNumber: host.panel.windowNumber, context: nil, characters: text,
                charactersIgnoringModifiers: text, isARepeat: repeating, keyCode: code))
        }
        field.keyDown(with: try press(2, "d", repeating: true))
        field.keyDown(with: try press(13, "w"))
        #expect(closed == 0)
        #expect(settings.binding(for: .area) == old)
        host.panel.makeFirstResponder(field)
        let accepted = field.performKeyEquivalent(with: try press(2, "d"))
        #expect(accepted)
        #expect(closed == 1)
        #expect(ShortcutSettings(defaults: defaults).binding(for: .area).label == "⌘D")
        field.keyDown(with: try press(53, ""))
        #expect(closed == 2)
        let shifted = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [.control, .option, .shift], timestamp: 0, windowNumber: host.panel.windowNumber,
            context: nil, characters: "(", charactersIgnoringModifiers: "(", isARepeat: false, keyCode: 25))
        field.keyDown(with: shifted)
        let saved = ShortcutSettings(defaults: defaults).binding(for: .area)
        let baseKey = try #require(shifted.characters(byApplyingModifiers: []))
        #expect(saved.label == "⌃⌥⇧" + baseKey.uppercased())
        #expect(saved.keyCode == 25)
    }
}

extension OverlayStartupTests {
    @Test func paddingRestoresOnceAndSliderRejectsNonFiniteValues() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func setting(_ key: String) -> Binding<Int> {
            Binding(get: { defaults.integer(forKey: key) }, set: { defaults.set($0, forKey: key) })
        }
        let saved = setting(PreferenceKey.screenshotPadding)
        let manual = setting(PreferenceKey.manualScreenshotPadding)
        let field = SettingsView.paddingAmount(value: saved, manual: manual)
        field.wrappedValue = 27
        let automatic = SettingsView.automaticPadding(value: saved, manual: manual)
        automatic.wrappedValue = true
        // SwiftUI commits the focused field again as the toggle disables it.
        field.wrappedValue = 27
        #expect(automatic.wrappedValue && field.wrappedValue == 27)
        automatic.wrappedValue = true
        #expect(automatic.wrappedValue && saved.wrappedValue == 101)
        let reopened = SettingsView.automaticPadding(value: setting(PreferenceKey.screenshotPadding),
                                                     manual: setting(PreferenceKey.manualScreenshotPadding))
        reopened.wrappedValue = false
        #expect(saved.wrappedValue == 27)
        var opacity = 0.0
        let continuous = SliderValueInput(title: "Opacity", value: Binding(
            get: { opacity }, set: { opacity = $0 }), range: 0...1)
        continuous.boundedValue.wrappedValue = 0.125
        #expect(opacity == 0.125)
        let slider = SliderValueInput(title: "Padding", value: Binding(
            get: { Double(saved.wrappedValue) }, set: { saved.wrappedValue = Int($0) }), range: 0...100, step: 1)
        for (input, expected) in [(Double.nan, 27), (.infinity, 27), (4.6, 5), (-1, 0), (101, 100)] {
            slider.boundedValue.wrappedValue = input
            #expect(saved.wrappedValue == expected)
        }
    }
}

extension OverlayStartupTests {
    @Test func retinaPickerPreservesRoundingWhenSwitchingToPixels() {
        var unit = "pt"
        var rounded = true
        let picker = SettingsView.retinaBinding(
            unit: Binding(get: { unit }, set: { unit = $0 }),
            rounded: Binding(get: { rounded }, set: { rounded = $0 }))
        #expect(picker.wrappedValue == "rounded")
        picker.wrappedValue = "pt"
        #expect(unit == "pt" && !rounded)
        picker.wrappedValue = "px"
        #expect(picker.wrappedValue == "px" && !rounded)
        picker.wrappedValue = "rounded"
        #expect(unit == "pt" && rounded)
    }

    @Test func screenshotFolderPickerAllowsOnlyOneDirectory() {
        let folder = FileManager.default.temporaryDirectory
        let dialogs = FileDialogs(choose: { panel in
            guard let open = panel as? NSOpenPanel else {
                Issue.record("Expected an open panel")
                return nil
            }
            #expect(open.canChooseDirectories && open.canCreateDirectories)
            #expect(!open.canChooseFiles && !open.allowsMultipleSelection)
            return folder
        })
        let result = dialogs.screenshotFolder(current: folder.path)
        #expect(result == folder)
    }
}

extension OverlayStartupTests {
    @Test func settingsResyncActiveToleranceAfterStoredValuesChange() async throws {
        let defaults = UserDefaults.standard
        let keys = [PreferenceKey.selectedTolerance, PreferenceKey.tolerance, UpdateChannelSettings.preferenceKey]
            + TolerancePreset.allCases.map { MeasurementPreferences.toleranceKey($0) }
        let previous = keys.map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in previous { defaults.set(value, forKey: key) } }
        let navigation = SettingsNavigation()
        navigation.pane = .tolerance
        let updates = UpdateSettings(updater: MockUpdater(), channels: UpdateChannelSettings(),
                                     supportsUpdates: false)
        let host = ViewHost(SettingsView(navigation: navigation, updates: updates,
            loginItem: LoginItem(service: MockLoginService())))
        defer { host.panel.close() }
        _ = try await host.renderSplitView()
        for (index, preset) in TolerancePreset.allCases.enumerated() {
            let key = MeasurementPreferences.toleranceKey(preset)
            defaults.set(preset.rawValue, forKey: PreferenceKey.selectedTolerance)
            defaults.set(55 + index, forKey: key)
            for _ in 0..<50 where defaults.integer(forKey: PreferenceKey.tolerance) != 55 + index {
                try await Task.sleep(for: .milliseconds(10))
                host.panel.contentView?.layoutSubtreeIfNeeded()
            }
            #expect(defaults.integer(forKey: PreferenceKey.tolerance) == 55 + index)
        }
    }
}

extension OverlayStartupTests {
    @Test func packagedIconsFontAndAboutPane() async throws {
        _ = NSApplication.shared
        // SwiftPM's test host has no app resources. Use the same files as build-app.swift.
        let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Assets")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bundle")
        let resources = directory.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for path in ["Compiled/Schnaps-Mark.icns", "Compiled/Schnaps-Mark-Dark.icns", "Fonts/FontAwesome.otf"] {
            let source = assets.appendingPathComponent(path)
            try FileManager.default.copyItem(at: source, to: resources.appendingPathComponent(source.lastPathComponent))
        }
        let bundle = try #require(Bundle(url: directory))
        let font = try #require(bundle.url(forResource: "FontAwesome", withExtension: "otf"))
        let installed = AppFonts.install(in: bundle)
        defer { if installed { CTFontManagerUnregisterFontsForURL(font as CFURL, .process, nil) } }
        #expect(NSFont(name: "FontAwesome", size: 14) != nil)
        let oldIcon = NSApp.applicationIconImage
        defer { NSApp.applicationIconImage = oldIcon }
        let light = try #require(AppBranding.icon(dark: false, in: bundle))
        let dark = try #require(AppBranding.icon(dark: true, in: bundle))
        #expect(light.tiffRepresentation != dark.tiffRepresentation)
        AppBranding.updateDockIcon(in: bundle)
        #expect(NSApp.applicationIconImage != nil)

        let navigation = SettingsNavigation()
        navigation.pane = .about
        let updates = UpdateSettings(updater: MockUpdater(), channels: UpdateChannelSettings(), supportsUpdates: false)
        func render(_ bundle: Bundle) async throws -> Data {
            let host = ViewHost(SettingsView(navigation: navigation, updates: updates,
                                             loginItem: LoginItem(service: MockLoginService()), bundle: bundle))
            defer { host.panel.close() }
            return try await host.renderSplitView()
        }
        let withIcon = try await render(bundle)
        let withoutIcon = try await render(.main)
        #expect(withIcon != withoutIcon)
    }
}
