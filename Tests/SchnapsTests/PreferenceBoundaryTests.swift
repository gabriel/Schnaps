import AppKit
import MeasurementCore
import Testing
@testable import Schnaps

extension OverlayStartupTests {
    @Test func savedPaletteColorsAreOpaqueAndRespectChannels() throws {
        let color = try #require(InspectorColor(hex: "2189A3"))
        let sample = try #require(NSColor(schnapsHex: color.hex + "FF"))
        #expect(sample.schnapsHex == "2189A3FF")
        #expect(sample.alphaComponent == 1)
        #expect(NSColor(schnapsHex: "+1234567") == nil)
        #expect(NSColor(schnapsHex: "##000000FF") == nil)
    }

    @Test func appearanceResetLeavesOtherPreferencesIntact() {
        let defaults = UserDefaults.standard
        let keys = [PreferenceKey.language, PreferenceKey.appearance, PreferenceKey.animations,
                    PreferenceKey.autoContrast, PreferenceKey.overlayColor, PreferenceKey.alternativeColor,
                    PreferenceKey.guideColor]
        let previous = keys.map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in previous { defaults.set(value, forKey: key) } }
        for (language, title) in [("zh-Hans","文件"),("es","Archivo"),("fr","Fichier"),
                                  ("it","File"),("ja","ファイル"),("ru","Файл"),("unknown","File")] {
            defaults.set(language, forKey: PreferenceKey.language)
            #expect(L("File") == title)
            #expect(L("Missing key") == "Missing key")
        }
        defaults.set("dark", forKey: PreferenceKey.appearance)
        #expect(MeasurementPreferences.appearance?.name == .darkAqua)
        defaults.set("light", forKey: PreferenceKey.appearance)
        #expect(MeasurementPreferences.appearance?.name == .aqua)
        defaults.set("BAD", forKey: PreferenceKey.guideColor)
        #expect(MeasurementPreferences.color(PreferenceKey.guideColor) == NSColor.controlAccentColor)
        MeasurementPreferences.resetAppearance()
        #expect(MeasurementPreferences.appearance == nil)
        #expect(defaults.string(forKey: PreferenceKey.language) == "unknown")
        #expect(MeasurementPreferences.color(PreferenceKey.guideColor).schnapsHex == "0A84FFFF")
    }

    @Test func soundFallbackAndIndependentCopySavePreferences() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("invalid", forKey: PreferenceKey.screenshotCopySound)
        #expect(ScreenshotSound.selected(in: defaults) == .pop)
        #expect(ScreenshotSound.selected(forCopy: false, in: defaults) == .purr)
        defaults.set("Glass", forKey: PreferenceKey.screenshotCopySound)
        defaults.set("Tink", forKey: PreferenceKey.screenshotSaveSound)
        #expect(ScreenshotSound.selected(in: defaults) == .glass)
        #expect(ScreenshotSound.selected(forCopy: false, in: defaults) == .tink)
    }

    @Test func markerLayoutLimitsAndBreakpointWraparound() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let tools = DesignTools(defaults: defaults)
        let screen = try #require(NSScreen.main)
        tools.add(.overlay, screen: screen)
        tools.applyBreakpoint(BrowserPreview.nextBreakpoint(after: 960))
        #expect(tools.selected?.width == 1024)
        tools.applyBreakpoint(BrowserPreview.nextBreakpoint(after: 1440))
        #expect(tools.selected?.width == 320)
        tools.update { $0.aspectRatio = 2; $0.height = 105 }
        #expect(tools.selected?.width == 210)
        tools.centerSelectedMarker()
        #expect(tools.selected?.rect.midX == screen.frame.width / 2)
        #expect(tools.selected?.rect.midY == screen.frame.height / 2)
        tools.selectedMarkerIsShown = false
        #expect(!tools.visible && !tools.editing)
        tools.markers = (0..<100).map { _ in DesignMarker(tool: .frames, display: 1) }
        tools.add(.guides)
        #expect(tools.error != nil && tools.markers.count == 100)
    }
}

extension OverlayStartupTests {
    @Test func unknownPreferencesUseDefaults() {
        let d = UserDefaults.standard
        let keys = [PreferenceKey.unit, PreferenceKey.clipboardFormat, PreferenceKey.toleranceScrollSensitivity,
                    PreferenceKey.aspectStyle]
        let saved = keys.map { ($0, d.object(forKey: $0)) }
        defer { for (key, value) in saved { d.set(value, forKey: key) } }
        for key in keys { d.set("unrecognized", forKey: key) }
        #expect(MeasurementPreferences.presentation.unit == .points)
        #expect(MeasurementPreferences.presentation.clipboardFormat == .widthHeight)
        #expect(MeasurementPreferences.toleranceScrollSensitivity == .defaultValue)
        #expect(MeasurementPreferences.color("missing-\(UUID())").schnapsHex == "FF375FFF")
    }

    @Test func captionsStayInsideFullyOccupiedDisplays() {
        let bounds = CGRect(x: 0, y: 0, width: 72, height: 42)
        let size = CGSize(width: 110, height: 44)
        let span = DimensionSpan(start: CGPoint(x: 0, y: 21), end: CGPoint(x: 72, y: 21))
        let area = AreaMeasurementLabel.frame(for: bounds, size: size, in: bounds, avoiding: [bounds])
        let line = DimensionLabelPlacement.frame(for: span, size: size, in: bounds, avoiding: [bounds])
        #expect(area == bounds.insetBy(dx: 8, dy: 8))
        #expect(line == area)
        let control = OverlayControlPlacement.frame(size: size, around: bounds, in: bounds, avoiding: [bounds])
        #expect(control == bounds)
        let preferred = CGRect(x: 0, y: 10, width: 38, height: 22)
        let ruler = RulerCaptionPlacement.rect(preferred: preferred, origin: span.start,
            angle: 0, bounds: bounds, length: span.length)
        #expect(bounds.contains(ruler))
        #expect(ruler.minY == 0 || ruler.maxY == bounds.maxY)
    }
}
