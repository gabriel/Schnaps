import AppKit
import Testing
@testable import Schnaps

@MainActor
struct ImagePreviewTests {
  private enum CaptureError: Error { case failed }

  @Test func changingOrClearingWindowNeverDisplaysThePreviousSource() async {
    let image = NSImage(size: CGSize(width: 40, height: 40))
    let model = ImagePreview(captureWindow: { _ in image })
    defer { model.setLive(false) }
    model.windowID = 1
    model.previewWindow()
    await model.readWindow()
    #expect(model.image === image)
    model.windowID = 2
    #expect(model.image == nil)
    #expect(model.live)
    await model.readWindow()
    model.windowID = nil
    #expect(model.image == nil)
    #expect(!model.live)
  }

  @Test(arguments: [false, true])
  func switchingToClipboardIgnoresOldWindowResult(fails: Bool) async throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let started = AsyncStream<Void>.makeStream()
    var starts = started.stream.makeAsyncIterator()
    var gate: CheckedContinuation<NSImage, any Error>?
    let model = ImagePreview(pasteboard: pasteboard, captureWindow: { _ in
      try await withCheckedThrowingContinuation { continuation in
        gate = continuation
        started.continuation.yield(())
      }
    })
    defer { model.setLive(false) }
    model.windowID = 1
    model.previewWindow()
    let request = Task { await model.readWindow() }
    await starts.next()
    model.paste()
    let clipboardImage = model.image
    let clipboardError = model.error
    if fails { gate?.resume(throwing: CaptureError.failed) }
    else { gate?.resume(returning: NSImage(size: CGSize(width: 20, height: 20))) }
    await request.value
    #expect(model.source == .clipboard)
    #expect(model.image === clipboardImage)
    #expect(model.error == clipboardError)
    #expect(model.live)
  }

  @Test(arguments: [false, true])
  func changingWindowIgnoresOldWindowResult(fails: Bool) async {
    let started = AsyncStream<Void>.makeStream()
    var starts = started.stream.makeAsyncIterator()
    var gate: CheckedContinuation<NSImage, any Error>?
    let currentImage = NSImage(size: CGSize(width: 40, height: 40))
    let model = ImagePreview(captureWindow: { id in
      if id == 2 { return currentImage }
      return try await withCheckedThrowingContinuation { continuation in
        gate = continuation
        started.continuation.yield(())
      }
    })
    defer { model.setLive(false) }
    model.windowID = 1
    model.previewWindow()
    let oldRequest = Task { await model.readWindow() }
    await starts.next()
    model.windowID = 2
    await model.readWindow()
    if fails { gate?.resume(throwing: CaptureError.failed) }
    else { gate?.resume(returning: NSImage(size: CGSize(width: 20, height: 20))) }
    await oldRequest.value
    #expect(model.image === currentImage)
    #expect(model.error == nil)
    #expect(model.live)
  }

  @Test(arguments: [false, true])
  func stoppingLiveIgnoresPendingResult(fails: Bool) async {
    let started = AsyncStream<Void>.makeStream()
    var starts = started.stream.makeAsyncIterator()
    var gate: CheckedContinuation<NSImage, any Error>?
    let model = ImagePreview(captureWindow: { _ in
      try await withCheckedThrowingContinuation { continuation in
        gate = continuation
        started.continuation.yield(())
      }
    })
    model.windowID = 1
    model.previewWindow()
    let request = Task { await model.readWindow() }
    await starts.next()
    model.setLive(false)
    if fails { gate?.resume(throwing: CaptureError.failed) }
    else { gate?.resume(returning: NSImage(size: CGSize(width: 20, height: 20))) }
    await request.value
    #expect(model.image == nil)
    #expect(model.error == nil)
    #expect(!model.live)
  }

  @Test func currentCaptureFailureStopsLivePreview() async {
    let model = ImagePreview(captureWindow: { _ in throw CaptureError.failed })
    model.windowID = 1
    model.previewWindow()
    await model.readWindow()
    #expect(model.error != nil)
    #expect(!model.live)
  }

  @Test func clipboardRefreshDecodesOnlyChangesAndClearsMissingImages() throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let bitmap = try #require(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 8, bitsPerPixel: 32))
    let data = try #require(bitmap.representation(using: .png, properties: [:]))
    pasteboard.setData(data, forType: .png)
    let model = ImagePreview(pasteboard: pasteboard)
    model.paste()
    let first = try #require(model.image)
    model.refreshClipboard()
    #expect(model.image === first)
    #expect(model.error == nil)
    pasteboard.clearContents()
    pasteboard.setString("Text only", forType: .string)
    model.refreshClipboard()
    #expect(model.image == nil)
    #expect(model.error == "The clipboard does not contain an image.")
    pasteboard.clearContents()
    pasteboard.setData(data, forType: .png)
    model.refreshClipboard()
    #expect(model.image != nil)
    #expect(model.error == nil)
  }
}

extension OverlayStartupTests {
  @Test(.enabled(if: TestSession.screenCapture),
        .timeLimit(.minutes(1)))
  func windowServerPreviewTracksWindowContentAndClosure() async throws {
    _ = NSApplication.shared
    try #require(CGPreflightScreenCaptureAccess())
    let preview = ImagePreview()
    defer { preview.setLive(false) }
    let panel = NSPanel(contentRect: CGRect(x: 60, y: 60, width: 160, height: 100),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.hasShadow = false
    panel.backgroundColor = .green
    panel.orderFrontRegardless()
    defer { if panel.isVisible { panel.close() } }
    preview.windowID = UInt32(panel.windowNumber)
    preview.previewWindow()
    for green in [true, false] {
      panel.backgroundColor = green ? .green : .red
      panel.display()
      var matched = false
      for _ in 0..<10 {
        try await Task.sleep(for: .milliseconds(100))
        await preview.readWindow()
        if let image = preview.image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
           let pixel = NSBitmapImageRep(cgImage: image).colorAt(x: image.width / 2, y: image.height / 2)?
             .usingColorSpace(.sRGB) {
          let difference = pixel.greenComponent - pixel.redComponent
          if green ? difference > 0.5 : difference < -0.5 {
            matched = true
            break
          }
        }
      }
      #expect(matched)
      #expect(preview.error == nil)
      #expect(preview.live)
    }
    panel.close()
    for _ in 0..<10 where preview.live {
      try await Task.sleep(for: .milliseconds(100))
      await preview.readWindow()
    }
    #expect(preview.image == nil)
    #expect(preview.error != nil)
    #expect(!preview.live)
  }
}

extension OverlayStartupTests {
  @Test(.enabled(if: TestSession.visibleWindows),
        .timeLimit(.minutes(1)))
  func visiblePreviewPollsOnlyTheChosenSourceAndStopsWhenClosed() async throws {
    _ = NSApplication.shared
    let snapshot = try testSnapshot()
    let data = try ScreenshotExport.encoded(snapshot.image, format: "png")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    try data.write(to: file)
    let board = NSPasteboard.withUniqueName()
    let image = NSImage(cgImage: snapshot.image, size: CGSize(width: 100, height: 100))
    let model = ImagePreview(pasteboard: board, captureWindow: { _ in image })
    defer {
      model.setLive(false)
      board.releaseGlobally()
      try? FileManager.default.removeItem(at: file)
    }
    model.show()
    let window = try #require(NSApp.windows.first { $0.isVisible && $0.delegate === model })
    defer { if window.isVisible { window.close() } }
    model.openFile(file)
    #expect(model.image != nil)
    try FileManager.default.removeItem(at: file)
    for _ in 0..<60 where model.image != nil { try await Task.sleep(for: .milliseconds(25)) }
    #expect(model.error != nil && model.image == nil)
    model.paste()
    board.clearContents()
    board.setData(data, forType: .png)
    for _ in 0..<60 where model.image == nil { try await Task.sleep(for: .milliseconds(25)) }
    #expect(model.image != nil && model.error == nil)
    model.windowID = 20
    model.previewWindow()
    for _ in 0..<60 where model.image !== image { try await Task.sleep(for: .milliseconds(25)) }
    #expect(model.image === image)
    model.moveToDisplay()
    window.close()
    #expect(!model.live && model.image == nil)
  }
}

extension OverlayStartupTests {
  @Test func previewStopsWhenPermissionIsRevokedBetweenFrames() async throws {
    let access = MockScreenAccess()
    access.allowed = true
    let permission = ScreenRecordingPermission(preflight: access.preflight, requestAccess: {
      Issue.record("A live preview must not prompt for screen access")
    })
    let sample = try testSnapshot()
    let preview = ImagePreview(captureWindow: { id in
      if access.allowed { return NSImage(cgImage: sample.image, size: .zero) }
      return try await ImagePreview.captureWindow(id, permission: permission)
    })
    defer { preview.setLive(false) }
    preview.windowID = 19
    preview.previewWindow()
    await preview.readWindow()
    #expect(preview.image != nil && preview.live)
    access.allowed = false
    await preview.readWindow()
    #expect(!permission.granted && !preview.live && preview.image == nil)
    #expect(preview.error?.contains("Screen Recording") == true)
    access.allowed = true
    preview.previewWindow()
    await preview.readWindow()
    #expect(preview.image != nil && preview.error == nil)
  }
}
