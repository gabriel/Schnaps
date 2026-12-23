import AppKit
import Testing
import WebKit
@testable import Schnaps

extension OverlayStartupTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["SCHNAPS_TEST_WINDOW_SERVER"] == "1"),
        .timeLimit(.minutes(1)))
  func fullPageExportsRestoreScrolledPreview() async throws {
    _ = NSApplication.shared
    let model = BrowserPreview()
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
      </style><header></header>
      <div style="background:red"></div><div style="background:lime"></div>
      <div style="background:blue;height:130px"></div>
      """, baseURL: nil)
    for _ in 0..<200 where !model.canExport {
      try await Task.sleep(for: .milliseconds(25))
    }
    try #require(model.canExport)
    let view = model.webView
    _ = try await view.evaluateJavaScript("scrollTo({top:100,behavior:'instant'})")
    let png = try await model.capturePage(png: true)
    let bitmap = try #require(NSBitmapImageRep(data: png))
    #expect(bitmap.pixelsWide == 320)
    #expect(bitmap.pixelsHigh == 530)
    // Compare color bands with room for display profile conversion.
    for (y, expected) in [(10, NSColor.black), (100, .red), (210, .green), (405, .blue), (529, .blue)] {
      let color = try #require(bitmap.colorAt(x: 100, y: y)?.usingColorSpace(.sRGB))
      let target = try #require(expected.usingColorSpace(.sRGB))
      #expect(abs(color.redComponent - target.redComponent) < 0.25)
      #expect(abs(color.greenComponent - target.greenComponent) < 0.25)
      #expect(abs(color.blueComponent - target.blueComponent) < 0.25)
    }
    let restored = try await view.evaluateJavaScript(
      "scrollY === 100 && !document.querySelector('header').hasAttribute('style')")
    #expect(restored as? Bool == true)
    let pdf = try await model.capturePage(png: false)
    let provider = try #require(CGDataProvider(data: pdf as CFData))
    let document = try #require(CGPDFDocument(provider))
    let page = try #require(document.page(at: 1))
    #expect(page.getBoxRect(.mediaBox).size == CGSize(width: 320, height: 530))
  }
}
