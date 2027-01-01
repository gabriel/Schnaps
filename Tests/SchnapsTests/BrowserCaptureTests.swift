import AppKit
import Testing
import WebKit
@testable import Schnaps

extension OverlayStartupTests {
  @Test(.enabled(if: TestSession.visibleWindows), .timeLimit(.minutes(1)), arguments: [false, true])
  func fullPagePNGIncludesOverflowAndDoesNotSnapOrShiftTiles(rightToLeft: Bool) async throws {
    _ = NSApplication.shared
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    defer { try? FileManager.default.removeItem(at: url) }
    let model = BrowserPreview(dialogs: FileDialogs(choose: { _ in url }))
    let panel = NSPanel(contentRect: CGRect(x: 50, y: 50, width: 320, height: 200),
                        styleMask: .borderless, backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    let view = model.webView
    panel.contentView = view
    panel.orderFrontRegardless()
    defer { panel.close() }
    view.loadHTMLString("""
      <!doctype html><html dir="\(rightToLeft ? "rtl" : "ltr")" style="scroll-snap-type: y mandatory !important"><style>
      html {scroll-behavior:smooth} body {margin:0}
      section {width:550px;height:260px;scroll-snap-align:start}
      header {position:sticky;top:24px;height:20px;background:black}
      </style><body><section style="background:red"></section>
      <section style="background:lime"><header></header></section>
      <section style="background:linear-gradient(to right,blue 400px,red 400px);height:130px"></section>
      """, baseURL: nil)
    for _ in 0..<200 where !model.canExport { try await Task.sleep(for: .milliseconds(25)) }
    try #require(model.canExport)
    let left = rightToLeft ? -120 : 120
    _ = try await view.evaluateJavaScript("scrollTo({left:\(left),top:260,behavior:'instant'})")
    model.export(png: true)
    for _ in 0..<200 where model.busy { try await Task.sleep(for: .milliseconds(25)) }
    try #require(model.error == nil)
    let bitmap = try #require(NSBitmapImageRep(data: Data(contentsOf: url)))
    #expect(bitmap.pixelsHigh == 650)
    #expect(bitmap.pixelsWide == 550)
    let samples = [(100, 220, NSColor.red), (100, 259, .red), (100, 265, .black),
                   (100, 286, .green), (100, 519, .green), (100, 520, .blue),
                   (390, 649, .blue), (549, 649, .red)]
    for (x, y, color) in samples where x < bitmap.pixelsWide && y < bitmap.pixelsHigh {
      let actual = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
      let target = try #require(color.usingColorSpace(.sRGB))
      #expect(abs(actual.redComponent - target.redComponent) < 0.25
        && abs(actual.greenComponent - target.greenComponent) < 0.25
        && abs(actual.blueComponent - target.blueComponent) < 0.25, "Wrong pixel at \(x), \(y)")
    }
    let restored = try await view.evaluateJavaScript("""
      scrollX === \(left) && scrollY === 260 &&
      document.documentElement.getAttribute('style') === 'scroll-snap-type: y mandatory !important' &&
      !document.body.hasAttribute('style') && !document.querySelector('header').hasAttribute('style')
      """)
    #expect(restored as? Bool == true)
  }

  @Test(.enabled(if: TestSession.visibleWindows),
        .timeLimit(.minutes(1)))
  func fullPageExportsRestoreScrolledPreview() async throws {
    _ = NSApplication.shared
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    var destination: URL?
    var names = [String]()
    let model = BrowserPreview(dialogs: FileDialogs(choose: { panel in
      names.append(panel.nameFieldStringValue)
      return destination
    }))
    let panel = NSPanel(contentRect: CGRect(x: 50, y: 50, width: 320, height: 200),
                        styleMask: .borderless, backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.contentView = model.webView
    panel.orderFrontRegardless()
    defer { panel.close() }
    model.webView.loadHTMLString("""
      <!doctype html><style>
      html {scroll-behavior:smooth} body {margin:0} div {height:200px}
      header {position:fixed;top:0;width:100%;height:20px;background:black}
      output {position:fixed;left:50%;top:60px;transform:translate(-50%,-50%);
              width:80px;height:20px;margin-left:4px;background:black}
      footer {position:fixed;right:12px;bottom:0;width:32px;height:24px;background:black}
      </style><header></header><output></output><footer></footer>
      <div style="background:red"></div><div style="background:lime"></div>
      <div style="background:blue;height:130px"></div>
      """, baseURL: nil)
    for _ in 0..<200 where !model.canExport {
      try await Task.sleep(for: .milliseconds(25))
    }
    try #require(model.canExport)
    let view = model.webView
    // macOS can reserve a scrollbar gutter inside the 320 pt viewport. Both
    // exports should match the rendered color bands, excluding that gutter.
    #expect(view.bounds.width == 320)
    let bandWidth = try await view.evaluateJavaScript("document.querySelector('div').offsetWidth")
    let contentWidth = try #require(bandWidth as? Int)
    #expect(contentWidth > 0 && contentWidth <= 320)
    _ = try await view.evaluateJavaScript("scrollTo({top:100,behavior:'instant'})")
    func export(png: Bool, to url: URL?) async throws {
      destination = url
      model.export(png: png)
      #expect(model.busy && !model.canExport)
      for _ in 0..<200 where model.busy { try await Task.sleep(for: .milliseconds(25)) }
      try #require(model.canExport)
    }
    let pngURL = folder.appendingPathComponent("page.png")
    try await export(png: true, to: pngURL)
    let png = try Data(contentsOf: pngURL)
    let bitmap = try #require(NSBitmapImageRep(data: png))
    #expect(bitmap.pixelsWide == contentWidth)
    #expect(bitmap.pixelsHigh == 530)
    // Compare color bands with room for display profile conversion.
    for (y, expected) in [(10, NSColor.black), (100, .red), (210, .green), (405, .blue), (529, .blue)] {
      let color = try #require(bitmap.colorAt(x: 100, y: y)?.usingColorSpace(.sRGB))
      let target = try #require(expected.usingColorSpace(.sRGB))
      #expect(abs(color.redComponent - target.redComponent) < 0.25)
      #expect(abs(color.greenComponent - target.greenComponent) < 0.25)
      #expect(abs(color.blueComponent - target.blueComponent) < 0.25)
    }
    // The translated badge stays centered once. The footer appears only at the page bottom.
    for (x, y, expected) in [(contentWidth / 2 + 32, 65, CGFloat(0)),
                             (contentWidth / 2 - 60, 55, 1),
                             (contentWidth - 24, 190, 1), (contentWidth - 24, 526, 0)] {
      let color = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
      #expect(abs(color.redComponent - expected) < 0.25
        && color.greenComponent < 0.25 && color.blueComponent < 0.25, "Wrong fixed element at \(x), \(y)")
    }
    let restored = try await view.evaluateJavaScript(
      "scrollY === 100 && !document.querySelector('header[style],output[style],footer[style]')")
    #expect(restored as? Bool == true)
    let pdfURL = folder.appendingPathComponent("page.pdf")
    try await export(png: false, to: pdfURL)
    let pdf = try Data(contentsOf: pdfURL)
    let provider = try #require(CGDataProvider(data: pdf as CFData))
    let document = try #require(CGPDFDocument(provider))
    let page = try #require(document.page(at: 1))
    #expect(page.getBoxRect(.mediaBox).size == CGSize(width: contentWidth, height: 530))
    try await export(png: false, to: nil)
    #expect(names == ["Schnaps Page.png", "Schnaps Page.pdf", "Schnaps Page.pdf"])
    #expect(model.error == nil)
    try await export(png: false, to: folder)
    #expect(model.error != nil)
    try await export(png: false, to: pdfURL)
    #expect(model.error == nil)
    _ = try await view.evaluateJavaScript("document.body.style.height='33000px'")
    try await export(png: true, to: pngURL)
    #expect(model.error?.contains("too large") == true)
    let afterFailure = try await view.evaluateJavaScript("scrollY === 100 && !document.querySelector('header').hasAttribute('style')")
    #expect(afterFailure as? Bool == true)
    let original = try Data(contentsOf: pngURL)
    #expect(original == png)
  }
}

extension OverlayStartupTests {
  @Test func navigationFailuresRecoveryAndProcessTermination() throws {
    _ = NSApplication.shared
    var requests = [URLRequest]()
    let model = BrowserPreview(navigate: { _, request in requests.append(request) })
    let view = model.webView
    for invalid in ["", "https://", "file:///etc", "https://user:pass@example.invalid"] {
      model.address = invalid
      model.load()
      #expect(model.error != nil && requests.isEmpty)
    }
    model.address = "  example.invalid/a path  "
    model.load()
    model.load()
    #expect(requests.count == 1)
    #expect(requests.first?.url?.absoluteString == "https://example.invalid/a%20path")
    #expect(model.busy && !model.canExport && model.error == nil)
    model.webView(view, didFailProvisionalNavigation: nil, withError: URLError(.notConnectedToInternet))
    #expect(!model.busy && model.error != nil && !model.canExport)
    model.load()
    model.webView(view, didFail: nil, withError: URLError(.timedOut))
    #expect(!model.busy && model.error != nil && !model.canExport)
    model.load()
    model.webViewWebContentProcessDidTerminate(view)
    #expect(!model.busy && !model.canExport && model.error != nil)
    model.load()
    model.webView(view, didFailProvisionalNavigation: nil, withError: URLError(.cancelled))
    #expect(!model.busy && !model.canExport && model.error == nil)
  }
}

extension OverlayStartupTests {
  @Test(.enabled(if: TestSession.visibleWindows), .timeLimit(.minutes(1)))
  func exportInterruptedByResizeOrReloadNeverOffersAStaleFile() async throws {
    _ = NSApplication.shared
    let sample = try testSnapshot()
    var writes = 0
    var attempts = 0
    let model = BrowserPreview(dialogs: FileDialogs(choose: { _ in writes += 1; return nil }),
      snapshot: { view, _ in
        attempts += 1
        if attempts == 1 { return NSImage(size: .zero) }
        if attempts == 2 {
          view.window?.setContentSize(NSSize(width: 380, height: 220))
          return NSImage(cgImage: sample.image, size: .zero)
        }
        // A same-URL reload can start at any tile, including the final one.
        let delegate = view.navigationDelegate as? BrowserPreview
        delegate?.webView(view, didStartProvisionalNavigation: nil)
        return NSImage(cgImage: sample.image, size: .zero)
      })
    let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 320, height: 200),
                        styleMask: .borderless, backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    defer { panel.close() }
    panel.contentView = model.webView
    panel.orderFrontRegardless()
    model.webView.loadHTMLString("<!doctype html><body style='margin:0'>One tile</body>", baseURL: nil)
    for _ in 0..<200 where !model.canExport { try await Task.sleep(for: .milliseconds(25)) }
    for attempt in 1...4 {
      try #require(model.canExport)
      model.export(png: true)
      for _ in 0..<200 where model.exporting { try await Task.sleep(for: .milliseconds(25)) }
      #expect(!model.exporting && writes == 0)
      #expect(attempts == attempt)
      if attempt <= 2 {
        #expect(model.error != nil && model.canExport)
      } else {
        #expect(model.busy && !model.canExport && model.error == nil)
        model.webView(model.webView, didFinish: nil)
        #expect(model.canExport)
        if attempt == 3 {
          _ = try await model.webView.evaluateJavaScript("document.body.style.height='600px'")
        }
      }
    }
  }
}
