import AppKit
import MeasurementCore
import Testing

@testable import Schnaps

@Test func savedScreenTemplatesDistinguishMatchingSizesAndRecoverOldLayouts() throws {
  let tv = try #require(ScreenTemplate.presets.first { $0.name == "TV · 1080p" })
  var marker = DesignMarker(tool: .screens, display: 42)
  marker.applyScreenTemplate(tv)
  marker.width -= 20
  let data = try JSONEncoder().encode(marker)
  let restored = try JSONDecoder().decode(DesignMarker.self, from: data)
  #expect(restored.screenTemplate.id == tv.id)

  // A pre-existing portrait template rotated to landscape has no stored device ID.
  let tablet = try #require(ScreenTemplate.tablets.first)
  var legacy = DesignMarker(tool: .screens, display: 42)
  legacy.width = tablet.height
  legacy.height = tablet.width
  legacy.topInset = tablet.top
  legacy.bottomInset = tablet.bottom
  let decoded = try JSONDecoder().decode(DesignMarker.self, from: JSONEncoder().encode(legacy))
  #expect(decoded.screenTemplateID == nil)
  #expect(decoded.screenTemplate.id == tablet.id)
}

@Test func screenTemplateAppliesSizeAndInsetsWithoutMovingMarker() throws {
  let tablet = try #require(ScreenTemplate.tablets.first)
  var marker = DesignMarker(tool: .screens, display: 42)
  marker.applyScreenTemplate(.standardPhone)
  let position = marker.rect.origin
  marker.aspectRatio = 1
  marker.leftInset = 40
  marker.rightInset = 60
  marker.keyboardHeight = 300
  marker.applyScreenTemplate(tablet)
  #expect(marker.rect == CGRect(origin: position, size: CGSize(width: tablet.width, height: tablet.height)))
  #expect(marker.topInset == tablet.top)
  #expect(marker.bottomInset == tablet.bottom)
  #expect(marker.leftInset == 0 && marker.rightInset == 0 && marker.keyboardHeight == 0)
  #expect(marker.aspectRatio == 0)
}

@Test @MainActor func designMarkersValidateAndPersistWithoutSharingTestDefaults() throws {
  let name = "Schnaps.DesignTools.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let tools = DesignTools(defaults: defaults)
  let display = NSScreen.main.map { DesignTools.displayID($0) } ?? 0
  var first = DesignMarker(tool: .ruler, display: display)
  first.width = 200
  var second = DesignMarker(tool: .ruler, display: display)
  second.width = 100
  tools.markers = [first, second]
  tools.selectedID = first.id
  tools.synchronizeLength = true
  tools.synchronizeAngle = true
  tools.update {
    $0.width = 300
    $0.angle = 90
  }
  #expect(tools.markers.allSatisfy { $0.width == 300 && $0.angle == 90 })
  tools.update {
    $0.width = -.infinity
    $0.x = .nan
    $0.columns = 100000
    $0.opacity = 2
  }
  let validated = try #require(tools.selected)
  #expect(
    validated.width == 320 && validated.x == 100 && validated.columns == 64
      && validated.opacity == 1)
  let restored = DesignTools(defaults: defaults)
  #expect(restored.markers == tools.markers)
  #expect(!restored.visible && !restored.editing && !restored.loupe)
  tools.remove()
  #expect(tools.markers.count == 1)
}

@Test @MainActor func designImageExportHasBoundedRasterSize() throws {
  #expect(throws: TextCodecError.self) {
    try BrowserPreview.rasterSize(width: .infinity, height: 100)
  }
  #expect(throws: TextCodecError.self) {
    try BrowserPreview.rasterSize(width: 16000, height: 16000)
  }
  #expect(throws: TextCodecError.self) { try BrowserPreview.rasterSize(width: 100, height: 0) }
  let size = try BrowserPreview.rasterSize(width: 375, height: 2030)
  #expect(size.0 == 375 && size.1 == 2030)
}

@Test @MainActor func visionPreviewKeepsExtentAndMakesGrayChannelsEqual() throws {
  let context = try #require(
    CGContext(
      data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
  context.setFillColor(NSColor.red.cgColor)
  context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
  let image = try #require(context.makeImage())
  for mode in VisionSimulation.allCases {
    let result = VisionRenderer.apply(image, mode: mode)
    #expect(result.width == 8 && result.height == 8)
    if mode == .grayscale {
      let pixels = try #require(PixelBuffer(image: result))
      #expect(abs(Int(pixels.bytes[0]) - Int(pixels.bytes[1])) <= 2)
      #expect(abs(Int(pixels.bytes[1]) - Int(pixels.bytes[2])) <= 2)
    }
  }
}

@Test @MainActor func loupeDoesNotRestoreHiddenMarkerWorkspace() {
  let name = "Schnaps.Visibility.Tests." + UUID().uuidString
  let defaults = UserDefaults(suiteName: name)!
  defer { defaults.removePersistentDomain(forName: name) }
  let tools = DesignTools(defaults: defaults)
  tools.loupe = true
  #expect(tools.isActive && !tools.visible)
  tools.crosshair = true
  tools.loupe = false
  #expect(tools.isActive && !tools.visible)
  tools.hide()
  #expect(!tools.isActive && !tools.visible)
}

@Test @MainActor func bulkRemovalClearsHiddenAndLockedMarkersAndPersists() throws {
  let name = "Schnaps.RemoveAll.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let tools = DesignTools(defaults: defaults)
  let display = NSScreen.main.map { DesignTools.displayID($0) } ?? 0
  var ruler = DesignMarker(tool: .ruler, display: display)
  ruler.locked = true
  var guide = DesignMarker(tool: .guides, display: display)
  guide.isVisible = false
  let frame = DesignMarker(tool: .frames, display: display)
  tools.markers = [ruler, guide, frame]
  tools.selectedID = ruler.id
  tools.visible = true
  tools.editing = true
  tools.removeAllMarkers(rulersAndGuidesOnly: true)
  #expect(tools.markers == [frame])
  #expect(tools.selectedID == frame.id)
  #expect(tools.visible && tools.editing)
  #expect(DesignTools(defaults: defaults).markers == [frame])
  tools.removeAllMarkers()
  #expect(tools.markers.isEmpty && tools.selectedID == nil)
  #expect(!tools.visible && !tools.editing)
  #expect(!tools.dismissLastTool())
  #expect(DesignTools(defaults: defaults).markers.isEmpty)
}

@Test @MainActor func inspectorRestoresDismissedMarkersAndFollowsSelectionAfterRestart() throws {
  let name = "Schnaps.MarkerRestore.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let tools = DesignTools(defaults: defaults)
  let screen = try #require(NSScreen.main)
  tools.add(.ruler, screen: screen)
  tools.add(.frames, screen: screen)
  let frame = try #require(tools.selected)
  #expect(tools.dismissLastTool())
  #expect(tools.dismissLastTool())
  #expect(!tools.visible)

  let reopened = DesignTools(defaults: defaults)
  reopened.selectMarker(frame.id)
  #expect(reopened.tool == .frames)
  #expect(!reopened.selectedMarkerIsShown)
  reopened.selectedMarkerIsShown = true
  #expect(reopened.hasVisibleMarkers)
  #expect(reopened.markers.filter(\.isVisible) == [frame])
  reopened.selectTool(.ruler)
  #expect(reopened.selected?.tool == .ruler)
  reopened.selectedMarkerIsShown = true
  #expect(reopened.dismissLastTool())
  #expect(reopened.markers.filter(\.isVisible) == [frame])
  reopened.selectTool(.screens)
  #expect(reopened.selected == nil)

  let again = DesignTools(defaults: defaults)
  again.selectMarker(frame.id)
  #expect(!again.selectedMarkerIsShown)
  again.selectedMarkerIsShown = true
  #expect(again.hasVisibleMarkers)
  #expect(again.selected == frame)
}

@Test(arguments: [0.0, 2.0]) @MainActor
func orientationSwapsBothDimensionsAndKeepsTheLockAcrossRestarts(ratio: Double) throws {
  let name = "Schnaps.Orientation.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let tools = DesignTools(defaults: defaults)
  let screen = try #require(NSScreen.main)
  tools.add(.frames, screen: screen)
  tools.update { $0.width = 400; $0.height = 200; $0.aspectRatio = ratio }
  let original = try #require(tools.selected)
  tools.swapOrientation()
  #expect(tools.selected?.rect.size == CGSize(width: 200, height: 400))
  #expect(tools.selected?.aspectRatio == (ratio == 0 ? 0 : 0.5))
  let reopened = DesignTools(defaults: defaults)
  reopened.selectMarker(original.id)
  reopened.swapOrientation()
  #expect(reopened.selected == original)
}

@Test @MainActor func responsivePreviewBoundsCustomWidthsAndRejectsEmptyPages() {
  let preview = BrowserPreview()
  #expect(!preview.canExport)
  preview.address = "   "
  preview.load()
  #expect(preview.error != nil && !preview.busy)
  for (input, expected) in [(100.0, 240.0), (601, 601), (5000, 3840), (.nan, 960)] {
    preview.width = input
    #expect(preview.width == expected)
  }
}
