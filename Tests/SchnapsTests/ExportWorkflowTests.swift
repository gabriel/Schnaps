import AppKit
import MeasurementCore
import Testing
import UniformTypeIdentifiers
@testable import Schnaps

@MainActor
struct ExportWorkflowTests {
  private func withWorkspace(_ run: (UserDefaults, URL) throws -> Void) throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    defer {
      defaults.removePersistentDomain(forName: name)
      try? FileManager.default.removeItem(at: folder)
    }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defaults.set(folder.path, forKey: PreferenceKey.screenshotFolder)
    defaults.set(false, forKey: PreferenceKey.screenshotSound)
    try run(defaults, folder)
  }

  @Test(arguments: ["jpg", "png"], [true, false])
  func screenshotSaveCopyAndPreview(format: String, scaleTo1x: Bool) throws {
    try withWorkspace { defaults, _ in
      let board = NSPasteboard.withUniqueName()
      defer { board.releaseGlobally() }
      let preview = ImagePreview(pasteboard: board)
      let snapshot = try testSnapshot(scale: 2)
      let region = CGRect(x: 3, y: 20, width: 40, height: 30)
      defaults.set(format, forKey: PreferenceKey.screenshotFormat)
      defaults.set(scaleTo1x, forKey: PreferenceKey.screenshotScale)
      let type = format == "jpg" ? UTType.jpeg : .png
      let scale = scaleTo1x ? 1 : 2
      var files = Set<URL>()
      for (padding, toggle, amount) in [(0, false, 0), (0, true, 8), (5, false, 5),
                                         (5, true, 0), (101, false, 8), (101, true, 0)] {
        defaults.set(padding, forKey: PreferenceKey.screenshotPadding)
        let saved = try ScreenshotExport.export(snapshot: snapshot, region: region, copy: false,
                                                 togglePadding: toggle, defaults: defaults, pasteboard: board)
        let url = try #require(saved)
        #expect(url.pathExtension == format)
        #expect(files.insert(url).inserted)
        let data = try Data(contentsOf: url)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == type.identifier)
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == (40 + amount + min(3, amount)) * scale)
        #expect(image.height == (30 + 2 * amount) * scale)
        let copied = try ScreenshotExport.export(snapshot: snapshot, region: region, copy: true,
                                                  togglePadding: toggle, defaults: defaults, pasteboard: board)
        #expect(copied == nil)
        let encoded = try #require(board.data(forType: .init(type.identifier)))
        #expect(encoded == data)
        preview.paste()
        #expect(preview.image != nil)
        #expect(preview.error == nil)
      }
      let file = try #require(files.first)
      defaults.set(file.path, forKey: PreferenceKey.screenshotFolder)
      let changes = board.changeCount
      #expect(throws: (any Error).self) {
        try ScreenshotExport.export(snapshot: snapshot, region: region, copy: false,
                                    togglePadding: false, defaults: defaults, pasteboard: board)
      }
      #expect(board.changeCount == changes)
    }
  }

  @Test func liveFilePreviewRecoversFromDeletionAndInvalidReplacement() throws {
    try withWorkspace { _, folder in
      let file = folder.appendingPathComponent("test.png")
      let data = try ScreenshotExport.encoded(testSnapshot().image, format: "png")
      try data.write(to: file)
      let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
      try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: file.path)
      let preview = ImagePreview()
      defer { preview.setLive(false) }
      preview.openFile(file)
      #expect(preview.live)
      #expect(preview.image != nil)
      // A file sync or build can atomically replace an image while preserving its modification date.
      let replacement = try #require(testSnapshot().image.cropping(to: CGRect(x: 0, y: 0, width: 80, height: 40)))
      try ScreenshotExport.encoded(replacement, format: "png").write(to: file, options: .atomic)
      try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: file.path)
      preview.readFile()
      #expect(preview.image?.size == NSSize(width: 80, height: 40))
      try FileManager.default.removeItem(at: file)
      preview.readFile()
      #expect(preview.image == nil)
      #expect(preview.error != nil)
      try Data("invalid".utf8).write(to: file)
      preview.readFile()
      #expect(preview.image == nil)
      #expect(preview.error != nil)
      try data.write(to: file, options: .atomic)
      preview.readFile()
      #expect(preview.image != nil)
      #expect(preview.error == nil)
    }
  }

  @Test(arguments: ["aco", "json"])
  func paletteRoundTripAndOverflow(format: String) throws {
    try withWorkspace { defaults, folder in
      let tools = DesignTools(defaults: defaults)
      let url = folder.appendingPathComponent("colors." + format)
      tools.swatches = ["#FF0000", "#00FF00", "#000000"]
      try tools.writePalette(to: url, aco: format == "aco")
      tools.swatches = ["#FFFFFF", "#00FF00"]
      try tools.readPalette(from: url)
      let restored = DesignTools(defaults: defaults)
      #expect(restored.swatches == ["#FFFFFF", "#00FF00", "#FF0000", "#000000"])
      let full = (1...128).map { String(format: "#%06X", $0) }
      tools.swatches = full
      #expect(throws: (any Error).self) { try tools.readPalette(from: url) }
      #expect(tools.swatches == full)
      try Data("bad".utf8).write(to: url)
      #expect(throws: (any Error).self) { try tools.readPalette(from: url) }
      #expect(DesignTools(defaults: defaults).swatches == full)
    }
  }

  @Test func layoutRoundTripFromMissingDisplay() throws {
    try withWorkspace { defaults, folder in
      let tools = DesignTools(defaults: defaults)
      let url = folder.appendingPathComponent("layout.json")
      let markers = [DesignTool.frames, .ruler, .guides, .overlay, .screens].map {
        DesignMarker(tool: $0, display: UInt32.max, x: 100000, y: -10000,
                     locked: true, imageName: "local.png", attachedWindow: 123)
      }
      tools.markers = markers
      try tools.writeLayout(to: url)
      tools.markers = []
      try tools.readLayout(from: url)
      let restored = DesignTools(defaults: defaults)
      #expect(restored.markers == tools.markers)
      #expect(restored.markers.map(\.tool) == markers.map(\.tool))
      let main = try #require(NSScreen.main)
      let bounds = CGRect(origin: .zero, size: main.frame.size)
      for (before, after) in zip(markers, restored.markers) {
        #expect(before.id != after.id)
        #expect(after.locked && after.imageName == nil && after.attachedWindow == nil)
        #expect(after.display == DesignTools.displayID(main))
        #expect(bounds.intersects(after.rect))
      }
      let invalidLayouts = [
        Array(repeating: markers[0], count: 101),
        Array(repeating: markers[1], count: 3),
        [DesignMarker(tool: .crosshair, display: 1)],
        [DesignMarker(tool: .loupe, display: 1)],
      ]
      for contents in try invalidLayouts.map({ try JSONEncoder().encode($0) }) + [Data("bad".utf8)] {
        try contents.write(to: url)
        #expect(throws: (any Error).self) { try tools.readLayout(from: url) }
        #expect(tools.markers == restored.markers)
      }
    }
  }
}

extension ExportWorkflowTests {
  @Test func dialogCancellationConfirmationAndFileSelection() throws {
    try withWorkspace { defaults, folder in
      let board = NSPasteboard.withUniqueName()
      defer { board.releaseGlobally() }
      var chosen: URL?
      var confirm = false
      var suggested = [String]()
      let dialogs = FileDialogs(choose: { panel in
        if !(panel is NSOpenPanel) { suggested.append(panel.nameFieldStringValue) }
        return chosen
      }, confirm: { _ in confirm ? .alertSecondButtonReturn : .alertFirstButtonReturn })
      let tools = DesignTools(defaults: defaults, imageFolder: folder, dialogs: dialogs, pasteboard: board)
      tools.swatches = ["#010203"]
      tools.clearPalette()
      tools.importPalette()
      tools.exportPalette(aco: true)
      tools.exportLayout()
      tools.importLayout()
      #expect(tools.swatches == ["#010203"])
      #expect(suggested == ["Schnaps Colors.aco", "Schnaps Layout.json"])
      let file = folder.appendingPathComponent("palette.json")
      chosen = file
      tools.exportPalette(aco: false)
      confirm = true
      tools.clearPalette()
      #expect(tools.swatches.isEmpty)
      tools.importPalette()
      #expect(tools.swatches == ["#010203"])
      try Data("[\"#FA00ZZ\"]".utf8).write(to: file)
      tools.importPalette()
      #expect(tools.error != nil && tools.swatches == ["#010203"])
      tools.error = nil
      chosen = folder.appendingPathComponent("layout.json")
      tools.add(.overlay)
      tools.exportLayout()
      tools.removeAllMarkers()
      tools.importLayout()
      #expect(tools.selected?.tool == .overlay)
      tools.chooseImage(clipboard: true)
      #expect(tools.error != nil && tools.selected?.imageName == nil)
      let png = try ScreenshotExport.encoded(testSnapshot().image, format: "png")
      let imageURL = folder.appendingPathComponent("image.png")
      try png.write(to: imageURL)
      chosen = imageURL
      tools.chooseImage()
      let first = try #require(tools.selected?.imageName)
      board.setData(png, forType: .png)
      tools.chooseImage(clipboard: true)
      #expect(tools.selected?.imageName != first)
      let preview = ImagePreview(pasteboard: board, dialogs: dialogs)
      defer { preview.setLive(false) }
      preview.chooseFile()
      #expect(preview.source == .file && preview.image != nil)
      tools.copyColor()
      #expect(board.data(forType: .png) != nil)
      tools.colorSample = InspectorColor(hex: "#FF0000")
      tools.saveColor()
      tools.copyColor()
      #expect(board.string(forType: .string) == "#FF0000")
      #expect(tools.swatches.last == "#FF0000")
    }
  }
}

@MainActor
private final class MockScreenshotPasteboard: ScreenshotPasteboard {
    var acceptsImage = false
    var acceptsData = false
    var encodedWrites = 0
    func clearContents() -> Int { 0 }
    func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool {
        acceptsImage && objects.first is NSImage
    }
    func setData(_ data: Data?, forType type: NSPasteboard.PasteboardType) -> Bool {
        encodedWrites += 1
        return acceptsData && type == .png && data?.isEmpty == false
    }
}

extension ExportWorkflowTests {
    @Test func rejectedClipboardWritesDoNotReportSuccessOrPlayASound() throws {
        try withWorkspace { defaults, _ in
            let board = MockScreenshotPasteboard()
            let frame = try testSnapshot()
            var sounds = [ScreenshotSound]()
            defaults.set(true, forKey: PreferenceKey.screenshotSound)
            defaults.set("Glass", forKey: PreferenceKey.screenshotCopySound)
            @MainActor func export(copy: Bool) throws {
                _ = try ScreenshotExport.export(snapshot: frame, region: CGRect(x: 10, y: 20, width: 30, height: 40),
                    copy: copy, togglePadding: false, defaults: defaults, pasteboard: board,
                    playSound: { sounds.append($0) })
            }
            for acceptsImage in [false, true] {
                board.acceptsImage = acceptsImage
                #expect(throws: ScreenshotExport.ExportError.clipboard) { try export(copy: true) }
                #expect(sounds.isEmpty)
            }
            #expect(board.encodedWrites == 1)
            board.acceptsData = true
            try export(copy: true)
            try export(copy: false)
            #expect(sounds == [.glass, .purr])
            #expect(board.encodedWrites == 2)
        }
    }
}

extension ExportWorkflowTests {
    @Test func copyUsesLatestColorFormatAndFullPaletteSurvivesRestart() throws {
        try withWorkspace { defaults, _ in
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let tools = DesignTools(defaults: defaults, pasteboard: board)
            tools.colorSample = InspectorColor(hex: "FF0000")
            tools.colorFormat = "RGB"
            tools.referenceFormat = "Hex"
            tools.contrastSample = tools.colorSample
            tools.copyColor()
            #expect(board.string(forType: .string) == "rgb(255, 0, 0)")
            #expect(tools.referenceColor == "#FF0000" && tools.contrast == "1.00:1")
            tools.colorSample = nil
            #expect(tools.colorValue == "—" && tools.referenceColor == "—" && tools.contrast == "—")
            let complete = (0..<128).map { String(format: "#%06X", $0) }
            tools.swatches = complete
            tools.copyColorValue(complete[7])
            #expect(board.string(forType: .string) == "#000007")
            tools.colorSample = InspectorColor(hex: complete[0])
            tools.saveColor()
            #expect(tools.error == nil)
            tools.colorSample = InspectorColor(hex: "FFFFFF")
            tools.saveColor()
            #expect(tools.error?.contains("128") == true)
            let restored = DesignTools(defaults: defaults)
            #expect(restored.swatches == complete)
        }
    }
}
