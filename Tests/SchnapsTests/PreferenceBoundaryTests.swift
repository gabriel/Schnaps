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
