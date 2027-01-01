import AppKit
import SwiftUI
import MeasurementCore
import SettingsUI

enum MeasurementMode: String, CaseIterable {
    case area = "Measure Area"
    case findDimensions = "Find Dimensions"
}

enum PreferenceKey {
    static let unit = "measurementUnit"
    static let tolerance = "edgeTolerance"
    static let toleranceScrollSensitivity = "toleranceScrollSensitivity"
    static let defaultTool = "defaultTool"
    static let showInDock = "showInDock"
    static let language = "appLanguage"
    static let roundPoints = "roundPoints"
    static let showMenuBar = "showMenuBar"
    static let showAllMenuBarTools = "showAllMenuBarTools"
    static let clipboardFormat = "clipboardFormat"
    static let showUnits = "showMeasurementUnits"
    static let showIndicators = "showDimensionIndicators"
    static let showCursor = "showMeasurementCursor"
    static let aspectStyle = "aspectRatioStyle"
    static let aspectDistance = "aspectInDistanceTool"
    static let aspectArea = "aspectInAreaTool"
    static let snapGuides = "snapToGuides"
    static let snapObjects = "snapToSelectedObjects"
    static let snapDrawnAreas = "snapDrawnAreas"
    static let freezeScreen = "freezeScreen"
    static let screenshotFormat = "screenshotFormat"
    static let screenshotScale = "screenshotScaleTo1x"
    static let screenshotSound = "screenshotSound"
    static let screenshotCopySound = "screenshotCopySound"
    static let screenshotSaveSound = "screenshotSaveSound"
    static let manualScreenshotPadding = "manualScreenshotPadding"
    static let screenshotPadding = "screenshotPadding"
    static let screenshotFolder = "screenshotFolder"
    static let appearance = "appAppearance"
    static let animations = "interfaceAnimations"
    static let overlayColor = "overlayColor"
    static let alternativeColor = "alternativeColor"
    static let guideColor = "guideColor"
    static let autoContrast = "automaticContrast"
    static let selectedTolerance = "selectedTolerancePreset"
    static let toleranceZero = "toleranceZero"
    static let toleranceLowest = "toleranceLowest"
    static let toleranceLow = "toleranceLow"
    static let toleranceMedium = "toleranceMedium"
    static let toleranceHigh = "toleranceHigh"
    static let toleranceHighest = "toleranceHighest"

}

enum SettingsPane: String, CaseIterable, Identifiable {
    case general = "General"
    case screenshots = "Screenshots"
    case tolerance = "Tolerance"
    case appearance = "Appearance"
    case shortcuts = "Shortcuts"
    case permissions = "Permissions"
    case about = "About Schnaps"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .screenshots: "camera"
        case .tolerance: "dial.low"
        case .appearance: "paintpalette"
        case .shortcuts: "keyboard"
        case .permissions: "hand.raised"
        case .about: "info.circle"
        }
    }
}

@MainActor
final class SettingsNavigation: ObservableObject {
    @Published var pane: SettingsPane? = .general
}

struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var navigation: SettingsNavigation
    @ObservedObject var updates: UpdateSettings
    @StateObject private var loginItem: LoginItem
    private let bundle: Bundle
    private let dialogs: FileDialogs
    private let previewSound: (ScreenshotSound) -> Void

    init(navigation: SettingsNavigation, updates: UpdateSettings,
         loginItem: @autoclosure @escaping () -> LoginItem = LoginItem(),
         recordingPermission: ScreenRecordingPermission = .shared,
         bundle: Bundle = .main, dialogs: FileDialogs = FileDialogs(),
         previewSound: @escaping (ScreenshotSound) -> Void = { $0.play() }) {
        self.bundle = bundle
        self.dialogs = dialogs
        self.previewSound = previewSound
        self.navigation = navigation
        self.updates = updates
        self.recordingPermission = recordingPermission
        _loginItem = StateObject(wrappedValue: loginItem())
    }

    @State private var settingsError: String?
    @AppStorage(PreferenceKey.unit) private var unit = MeasurementUnit.points.rawValue
    @AppStorage(PreferenceKey.tolerance) private var tolerance = MeasurementPreferences.defaultTolerance.rawValue
    @AppStorage(PreferenceKey.toleranceScrollSensitivity)
    private var toleranceScrollSensitivity = ToleranceScrollSensitivity.defaultValue
    @AppStorage(PreferenceKey.defaultTool) private var defaultTool = MeasurementMode.findDimensions.rawValue
    @AppStorage(PreferenceKey.showInDock) private var showInDock = false
    @AppStorage(PreferenceKey.language) private var language: String = "system"
    @AppStorage(PreferenceKey.roundPoints) private var roundedPoints: Bool = true
    @AppStorage(PreferenceKey.showMenuBar) private var showMenuBar: Bool = true
    @AppStorage(PreferenceKey.showAllMenuBarTools) private var showAllMenuBarTools = false
    @AppStorage(PreferenceKey.clipboardFormat) private var clipboardFormat: String = ClipboardFormat.widthHeight.rawValue
    @AppStorage(PreferenceKey.showUnits) private var showUnits: Bool = true
    @AppStorage(PreferenceKey.showIndicators) private var showIndicators: Bool = false
    @AppStorage(PreferenceKey.showCursor) private var showCursor: Bool = true
    @AppStorage(PreferenceKey.aspectStyle) private var aspectStyle: String = AspectRatioStyle.commonOnly.rawValue
    @AppStorage(PreferenceKey.aspectDistance) private var aspectDistance: Bool = false
    @AppStorage(PreferenceKey.aspectArea) private var aspectArea: Bool = true
    @AppStorage(PreferenceKey.snapGuides) private var snapGuides: Bool = true
    @AppStorage(PreferenceKey.snapObjects) private var snapObjects: Bool = true
    @AppStorage(PreferenceKey.freezeScreen) private var freezeScreen: Bool = true
    @AppStorage(PreferenceKey.screenshotFormat) private var screenshotFormat: String = "png"
    @AppStorage(PreferenceKey.screenshotScale) private var screenshotScale: Bool = false
    @AppStorage(PreferenceKey.screenshotSound) private var screenshotSound: Bool = true
    @AppStorage(PreferenceKey.screenshotCopySound) private var screenshotCopySound = ScreenshotSound.pop.rawValue
    @AppStorage(PreferenceKey.screenshotSaveSound) private var screenshotSaveSound = ScreenshotSound.purr.rawValue
    @AppStorage(PreferenceKey.manualScreenshotPadding) private var manualScreenshotPadding = 0
    @AppStorage(PreferenceKey.screenshotPadding) private var screenshotPadding: Int = 0
    @AppStorage(PreferenceKey.screenshotFolder) private var screenshotFolder: String = NSHomeDirectory()+"/Desktop"
    @AppStorage(PreferenceKey.appearance) private var appearance: String = "system"
    @AppStorage(PreferenceKey.animations) private var animations: Bool = true
    @AppStorage(PreferenceKey.overlayColor) private var overlayColor: String = "FF375FFF"
    @AppStorage(PreferenceKey.alternativeColor) private var alternativeColor: String = "252525FF"
    @AppStorage(PreferenceKey.guideColor) private var guideColor: String = "0A84FFFF"
    @AppStorage(PreferenceKey.autoContrast) private var autoContrast: Bool = true
    @AppStorage(PreferenceKey.selectedTolerance)
    private var selectedTolerance = MeasurementPreferences.defaultTolerance.rawValue
    @AppStorage(PreferenceKey.toleranceZero) private var zero = TolerancePreset.zero.defaultThreshold
    @AppStorage(PreferenceKey.toleranceLowest) private var lowest = TolerancePreset.lowest.defaultThreshold
    @AppStorage(PreferenceKey.toleranceLow) private var low = TolerancePreset.low.defaultThreshold
    @AppStorage(PreferenceKey.toleranceMedium) private var medium = TolerancePreset.medium.defaultThreshold
    @AppStorage(PreferenceKey.toleranceHigh) private var high = TolerancePreset.high.defaultThreshold
    @AppStorage(PreferenceKey.toleranceHighest) private var highest = TolerancePreset.highest.defaultThreshold
    @ObservedObject private var recordingPermission: ScreenRecordingPermission

    var body: some View {
        SettingsSplitView(selection: $navigation.pane) {
            ForEach(SettingsPane.allCases) { pane in
                let title = L(pane == .about ? "About" : pane.rawValue)
                SettingsSidebarRow(LocalizedStringKey(title), systemImage: pane.symbol, value: pane)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .help(title)
            }
        } detail: {
            SettingsForm {
                switch navigation.pane ?? .general {
                case .general: general
                case .screenshots: screenshots
                case .tolerance: toleranceSettings
                case .appearance: appearanceSettings
                case .shortcuts: shortcuts
                case .permissions: permissions
                case .about: about
                }
            }
            .navigationTitle(L((navigation.pane ?? .general).rawValue))
        }
        .id(language)
        .frame(minWidth: 720, minHeight: 480)
        .environment(\.locale, Locale(identifier: language == "system" ? Locale.current.identifier : language))
        .alert(L("Settings"), isPresented: Binding(get: { settingsError != nil || loginItem.error != nil }, set: { if !$0 { settingsError=nil; loginItem.error=nil } })) {
            Button(L("Done"), role: .cancel) { settingsError=nil; loginItem.error=nil }
        } message: { Text(settingsError ?? loginItem.error ?? "") }
        .onChange(of: selectedTolerance) { _, _ in syncTolerance() }
        .onChange(of: zero) { _, _ in syncTolerance() }
        .onChange(of: lowest) { _, _ in syncTolerance() }
        .onChange(of: low) { _, _ in syncTolerance() }
        .onChange(of: medium) { _, _ in syncTolerance() }
        .onChange(of: high) { _, _ in syncTolerance() }
        .onChange(of: highest) { _, _ in syncTolerance() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
            recordingPermission.refresh()
        }
    }

    private var general: some View {
        Group {
            Section {
                SettingsPicker(
                    LocalizedStringKey(L("Default tool")),
                    subtitle: LocalizedStringKey(L("Move the pointer to measure distances between edges. Drag around an object to find its bounds.")),
                    selection: $defaultTool
                ) {
                    ForEach(MeasurementMode.allCases, id: \.rawValue) { Text(L($0.rawValue)).tag($0.rawValue) }
                }
                SettingsPicker(LocalizedStringKey(L("Language")), selection: $language) {
                    Text(L("System Default")).tag("system")
                    Text(L("English")).tag("en"); Text(L("简体中文")).tag("zh-Hans")
                    Text(L("Español")).tag("es"); Text(L("Français")).tag("fr")
                    Text(L("Italiano")).tag("it"); Text(L("日本語")).tag("ja"); Text(L("Русский")).tag("ru")
                }
                SettingsToggle(LocalizedStringKey(L("Start at login")), isOn: Binding(get: { loginItem.enabled || loginItem.needsApproval }, set: { loginItem.setEnabled($0) }))
                SettingsToggle(LocalizedStringKey(L("Show in menu bar")), isOn: $showMenuBar)
                SettingsToggle(LocalizedStringKey(L("Show all tools in menu bar menu")), isOn: $showAllMenuBarTools)
                SettingsToggle(LocalizedStringKey(L("Always show in dock")), isOn: $showInDock)
            } header: { Text(L("General")) } footer: {
                if loginItem.needsApproval {
                    Text(L("Approve Schnaps in System Settings → Login Items."))
                }
            }
            Section(L("Measurement")) {
                SettingsPicker(LocalizedStringKey(L("Retina measurements")), selection: Self.retinaBinding(unit: $unit, rounded: $roundedPoints)) {
                    Text(L("Points")).tag("pt")
                    Text(L("Points (rounded)")).tag("rounded")
                    Text(L("Display pixels")).tag("px")
                }
                SettingsPicker(LocalizedStringKey(L("Clipboard format")), selection: $clipboardFormat) {
                    ForEach(ClipboardFormat.allCases, id: \.rawValue) { Text(L($0.title)).tag($0.rawValue) }
                }
                SettingsToggle(LocalizedStringKey(L("Display units")), isOn: $showUnits)
                SettingsToggle(LocalizedStringKey(L("Display width/height indicators")), isOn: $showIndicators)
                SettingsToggle(LocalizedStringKey(L("Show cursor")), isOn: $showCursor)
                SettingsToggle(
                    LocalizedStringKey(L("Freeze screen")),
                    subtitle: LocalizedStringKey(L("Keep a still screen while measuring.")),
                    isOn: $freezeScreen
                )
            }
            Section(L("Aspect ratio")) {
                SettingsPicker(LocalizedStringKey(L("Aspect ratio")), selection: $aspectStyle) {
                    ForEach(AspectRatioStyle.allCases, id: \.rawValue) { Text(L($0.title)).tag($0.rawValue) }
                }
                SettingsToggle(LocalizedStringKey(L("Show in Find Dimensions")), isOn: $aspectDistance)
                SettingsToggle(LocalizedStringKey(L("Show in Measure Area")), isOn: $aspectArea)
            }
            Section(L("Distance tool")) {
                SettingsToggle(LocalizedStringKey(L("Snap to guides")), isOn: $snapGuides)
                SettingsToggle(LocalizedStringKey(L("Snap to selected objects")), isOn: $snapObjects)
            }
        }
    }

    private var screenshots: some View {
        Group {
            Section {
                LabeledContent(L("Export folder")) {
                    Button {
                        if let url = dialogs.screenshotFolder(current: screenshotFolder) {
                            screenshotFolder = url.path
                        }
                    } label: {
                        Label(URL(fileURLWithPath: screenshotFolder).lastPathComponent, systemImage: "folder")
                    }.help(screenshotFolder)
                }
                SettingsPicker(LocalizedStringKey(L("File format")), selection: $screenshotFormat) {
                    Text(L("PNG")).tag("png"); Text(L("JPEG")).tag("jpg")
                }
                SettingsToggle(LocalizedStringKey(L("Scale Retina screenshots to 1x")), isOn: $screenshotScale)
                SettingsToggle(LocalizedStringKey(L("Play sounds")), isOn: $screenshotSound)
                HStack {
                    SettingsPicker(LocalizedStringKey(L("Copy sound")), selection: $screenshotCopySound) {
                        ForEach(ScreenshotSound.allCases, id: \.rawValue) { sound in
                            Text(sound.rawValue).tag(sound.rawValue)
                        }
                    }
                    Button {
                        previewSound(ScreenshotSound(rawValue: screenshotCopySound) ?? .pop)
                    } label: {
                        Image(systemName: "speaker.wave.2")
                    }
                    .accessibilityLabel(L("Preview copy sound"))
                    .help(L("Preview copy sound"))
                }
                .disabled(!screenshotSound)
                HStack {
                    SettingsPicker(LocalizedStringKey(L("Save sound")), selection: $screenshotSaveSound) {
                        ForEach(ScreenshotSound.allCases, id: \.rawValue) { sound in
                            Text(sound.rawValue).tag(sound.rawValue)
                        }
                    }
                    Button {
                        previewSound(ScreenshotSound(rawValue: screenshotSaveSound) ?? .purr)
                    } label: {
                        Image(systemName: "speaker.wave.2")
                    }
                    .accessibilityLabel(L("Preview save sound"))
                    .help(L("Preview save sound"))
                }
                .disabled(!screenshotSound)
                LabeledContent(L("Padding")) {
                    HStack(spacing: 12) {
                        SliderValueInput(title: L("Padding"),
                            value: Self.paddingAmount(value: $screenshotPadding, manual: $manualScreenshotPadding),
                            range: 0...100, step: 1, unit: "pt")
                            .disabled(screenshotPadding > 100)
                        Toggle(L("Auto"), isOn: Self.automaticPadding(
                            value: $screenshotPadding, manual: $manualScreenshotPadding))
                            .toggleStyle(.checkbox)
                    }.frame(maxWidth: 340)
                }
                .accessibilityElement(children: .contain)
            } header: { Text(L("Export")) } footer: {
                Text(L("Hold Option to toggle padding when capturing."))
            }
        }
    }

    private var toleranceSettings: some View {
        Group {
            Section {
                toleranceRow(.zero, value: $zero)
                toleranceRow(.lowest, value: $lowest)
                toleranceRow(.low, value: $low)
                toleranceRow(.medium, value: $medium)
                toleranceRow(.high, value: $high)
                toleranceRow(.highest, value: $highest)
            } footer: {
                Text(L("Higher tolerance ignores subtle color differences and shadows."))
            }
            Section {
                SettingsPicker(LocalizedStringKey(L("Default tolerance")), selection: $selectedTolerance) {
                    ForEach(TolerancePreset.allCases, id: \.rawValue) { Text(L($0.title)).tag($0.rawValue) }
                }
                SettingsPicker(LocalizedStringKey(L("Scroll sensitivity")), selection: $toleranceScrollSensitivity) {
                    ForEach(ToleranceScrollSensitivity.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) }
                }
            } footer: {
                Button(L("Restore Defaults")) { MeasurementPreferences.resetTolerance() }
                    .buttonStyle(.bordered).controlSize(.regular).font(.body)
            }
        }
    }

    private var appearanceSettings: some View {
        Group {
            Section(L("Interface")) {
                SettingsPicker(LocalizedStringKey(L("Appearance")), selection: $appearance) {
                    Text(L("System Appearance")).tag("system")
                    Text(L("Light")).tag("light"); Text(L("Dark")).tag("dark")
                }
                SettingsToggle(LocalizedStringKey(L("Animations")), isOn: $animations)
            }
            Section {
                ColorPicker(L("Overlay color"), selection: colorBinding($overlayColor), supportsOpacity: false)
                ColorPicker(L("Alternative color"), selection: colorBinding($alternativeColor), supportsOpacity: false)
                SettingsToggle(LocalizedStringKey(L("Auto contrast")), isOn: $autoContrast)
                ColorPicker(L("Guides color"), selection: colorBinding($guideColor), supportsOpacity: false)
            } header: { Text(L("Measurement colors")) } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Press X while measuring to switch colors."))
                    Button(L("Restore Defaults")) { MeasurementPreferences.resetAppearance() }
                        .buttonStyle(.bordered).controlSize(.regular).font(.body)
                }
            }
        }
    }

    static func paddingAmount(value: Binding<Int>, manual: Binding<Int>) -> Binding<Double> {
        Binding(get: { Double(value.wrappedValue > 100 ? manual.wrappedValue : value.wrappedValue) },
                set: { amount in
                    // The field can commit again when clicking Auto takes focus away.
                    guard value.wrappedValue <= 100 else { return }
                    value.wrappedValue = Int(amount)
                })
    }

    static func automaticPadding(value: Binding<Int>, manual: Binding<Int>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue > 100 }, set: { automatic in
            guard automatic != (value.wrappedValue > 100) else { return }
            if automatic {
                manual.wrappedValue = min(100, max(0, value.wrappedValue))
                value.wrappedValue = 101
            } else {
                value.wrappedValue = min(100, max(0, manual.wrappedValue))
            }
        })
    }

    static func retinaBinding(unit: Binding<String>, rounded: Binding<Bool>) -> Binding<String> {
        Binding(get: { unit.wrappedValue == "px" ? "px" : rounded.wrappedValue ? "rounded" : "pt" },
                set: { selection in
                    unit.wrappedValue = selection == "px" ? "px" : "pt"
                    if selection != "px" { rounded.wrappedValue = selection == "rounded" }
                })
    }
    private func colorBinding(_ value: Binding<String>) -> Binding<Color> {
        Binding(get: { Color(nsColor: NSColor(schnapsHex: value.wrappedValue) ?? .controlAccentColor) },
                set: { value.wrappedValue=NSColor($0).schnapsHex })
    }
    private func toleranceRow(_ preset: TolerancePreset, value: Binding<Int>) -> some View {
        let title = L(preset.title)
        return LabeledContent(title) {
            SliderValueInput(title: title,
                value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0) }),
                range: 0...100, step: 1)
        }
        .accessibilityElement(children: .contain)
    }
    private func syncTolerance() {
        MeasurementPreferences.selectTolerance(
            TolerancePreset(rawValue: selectedTolerance) ?? MeasurementPreferences.defaultTolerance)
    }
    private var shortcuts: some View {
        Group {
            ShortcutEditor()
            Section("While Editing Design Tools") {
                shortcut("Move / move by ten points", "Arrows / ⇧Arrows")
                shortcut("Rotate ruler 1° / 5° / 0.1°", "⌥Arrows / ⇧⌥Arrows / ⌃⌥Arrows")
                shortcut("Next horizontal guide / vertical guide / frame", "H / V / F")
                shortcut("Set / reset crosshair origin", "O / R")
                shortcut("Delete selected marker", "Delete")
                shortcut("Close selected tool", "⌃W")
                shortcut("Dismiss most recent tool", "Escape (repeat to clear)")
            }
            Section("While Using Loupe") {
                shortcut("Pin / resume following pointer", "Space")
                shortcut("Pin and move by one / ten pixels", "Arrows / ⇧Arrows")
                shortcut("Copy color / save swatch", "C / ⇧C")
            }
            Section(L("Screenshots")) {
                shortcut("Copy screenshot", "C")
                shortcut("Save screenshot", "P")
                shortcut("Toggle screenshot padding", "⌥C / ⌥P")
            }
            Section(L("While Measuring")) {
                shortcut("Switch colors", "X")
                shortcut("Copy dimensions", "Return / ⌘C")
                shortcut("Copy CSS", "⇧Return / ⇧⌘C")
                shortcut("Pin measurement", "Space")
                shortcut("Pin horizontal / vertical distance", "H / V")
                shortcut("Add horizontal / vertical guide", "⇧H / ⇧V")
                shortcut("Move selection", "Arrow keys")
                shortcut("Resize selection", "⌥Arrow keys")
                shortcut("Move or resize by ten units", "Add Shift")
                shortcut("Change tolerance", "T / ⇧T")
                shortcut("Adjust tolerance in Find Dimensions", "Scroll up / down")
                shortcut("Toggle area snapping in Find Dimensions", "A")
                shortcut("Switch units in Measure Area", "U")
                shortcut("Switch measurement tool", "S")
                shortcut("Refresh snapshot", "R")
                shortcut("Clear measurements", "⌘K")
                shortcut("Close overlay", "Escape")
            }
        }
    }

    private var permissions: some View {
        Section(L("Screen Recording")) {
            SettingsRow(
                LocalizedStringKey(L("Access")),
                subtitle: LocalizedStringKey(L(recordingPermission.granted ? "Allowed" : "Not allowed"))
            ) {
                Button(L(recordingPermission.buttonTitle)) {
                    if recordingPermission.granted || recordingPermission.hasRequested {
                        recordingPermission.openSettings()
                    } else {
                        Task { await recordingPermission.request() }
                    }
                }
                .disabled(recordingPermission.requesting)
            }
        }
    }

    private var about: some View {
        Group {
            Section {
                LabeledContent(L("Version"), value: appVersion)
                LabeledContent(L("Created by")) {
                    Link("Gabriel Handford", destination: URL(string: "https://github.com/gabriel")!)
                }
            } header: {
                HStack(spacing: 12) {
                    if let icon = AppBranding.icon(dark: colorScheme == .dark, in: bundle) {
                        Image(nsImage: icon).resizable().scaledToFit().frame(width: 48, height: 48)
                            .accessibilityHidden(true)
                    }
                    Text(L("Schnaps")).font(.title2).foregroundStyle(.primary)
                }
            } footer: {
                HStack(spacing: 16) {
                    Link("Website", destination: URL(string: "https://getschnaps.com")!)
                    Link("Source Code", destination: URL(string: "https://github.com/rel-me/Schnaps")!)
                }
            }
            Section {
                SettingsPicker("Channel", selection: $updates.channel) {
                    ForEach(UpdateChannel.allCases, id: \.rawValue) { Text($0.title).tag($0) }
                }
                .disabled(!updates.canCheckForUpdates)
                SettingsToggle("Automatically check for updates", isOn: $updates.automaticallyChecksForUpdates)
                    .disabled(!updates.supportsUpdates)
                SettingsToggle("Automatically download and install updates", isOn: $updates.automaticallyDownloadsUpdates)
                    .disabled(!updates.allowsAutomaticUpdates)
            } header: {
                Text(L("Updates"))
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if !updates.supportsUpdates {
                        Text("Updates are available in the installed release app. Rebuild this development app to update it.")
                    } else if updates.channel == .beta {
                        Text("Early builds. Stable resumes with the next newer stable release.")
                    }
                    Button("Check for Updates…", action: updates.checkForUpdates)
                        .disabled(!updates.canCheckForUpdates)
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .font(.body)
                }
            }
        }
    }

    private var appVersion: String {
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) (\(build))"
    }

    private func shortcut(_ title: String, _ keys: String) -> some View {
        LabeledContent(L(title)) { Text(keys).foregroundStyle(.secondary) }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(L(title)))
            .accessibilityValue(Text(keys))
    }
}
