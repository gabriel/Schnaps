import AppKit
import MeasurementCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

@MainActor
final class BrowserPreview: NSObject, ObservableObject, WKNavigationDelegate {
  static let shared = BrowserPreview()
  static let windowIdentifier = NSUserInterfaceItemIdentifier("SchnapsBrowserPreview")
  let webView: WKWebView
  @Published var address = ""
  static let breakpoints = [320.0, 375, 393, 768, 960, 1024, 1280, 1440]
  static func nextBreakpoint(after value: Double) -> Double {
    breakpoints.first(where: { $0 > value }) ?? breakpoints[0]
  }
  @Published private var viewportWidth = 960.0
  var width: Double {
    get { viewportWidth }
    set { viewportWidth = newValue.isFinite ? min(3840, max(240, newValue)) : 960 }
  }
  @Published private(set) var pageLoaded = false
  var canExport: Bool { pageLoaded && !busy }
  @Published var grid = false
  @Published var columns = 12
  @Published private var loading = false
  @Published private(set) var exporting = false
  var busy: Bool { loading || exporting }
  // A reload can replace the document while keeping the same URL.
  private var documentID = UUID()
  @Published var error: String?
  private var window: NSWindow?
  private let dialogs: FileDialogs
  private let navigate: (WKWebView, URLRequest) -> Void
  private let snapshot: @MainActor (WKWebView, WKSnapshotConfiguration) async throws -> NSImage
  init(dialogs: FileDialogs = FileDialogs(),
       snapshot: @escaping @MainActor (WKWebView, WKSnapshotConfiguration) async throws -> NSImage = {
         try await $0.takeSnapshot(configuration: $1)
       },
       navigate: @escaping (WKWebView, URLRequest) -> Void = { view, request in view.load(request) }) {
    self.dialogs = dialogs
    self.snapshot = snapshot
    self.navigate = navigate
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    webView = WKWebView(frame: .zero, configuration: config)
    super.init()
    webView.navigationDelegate = self
  }
  func show() {
    // Keep the marks, but let clicks and keyboard focus reach this native window.
    DesignTools.shared.editing = false
    if window == nil {
      let window = AppWindow(
        contentRect: CGRect(x: 0, y: 0, width: 1060, height: 760),
        styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
        defer: false)
      window.identifier = Self.windowIdentifier
      window.title = "Responsive Preview"
      window.isReleasedWhenClosed = false
      window.contentView = NSHostingView(rootView: BrowserPreviewView(model: self))
      window.center()
      self.window = window
    }
    window?.makeKeyAndOrderFront(nil)
  }
  func load() {
    guard !busy else { return }
    let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: text.contains("://") ? text : "https://" + text),
      ["https", "http"].contains(url.scheme?.lowercased()), url.host?.isEmpty == false,
      url.user == nil, url.password == nil
    else {
      error = "Enter an http or https website address."
      return
    }
    address = url.absoluteString
    loading = true
    error = nil
    pageLoaded = false
    navigate(webView, URLRequest(url: url))
  }
  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    documentID = UUID()
    loading = true
    pageLoaded = false
  }
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    loading = false
    error = nil
    pageLoaded = webView.url != nil
    address = webView.url?.absoluteString ?? address
  }
  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    navigationFailed(error)
  }
  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) {
    navigationFailed(error)
  }
  private func navigationFailed(_ failure: Error) {
    loading = false
    pageLoaded = false
    error = (failure as? URLError)?.code == .cancelled ? nil : failure.localizedDescription
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    documentID = UUID()
    loading = false
    pageLoaded = false
    error = "The web page stopped responding. Open it again to retry."
  }

  func export(png: Bool) {
    guard canExport else { return }
    let document = documentID
    exporting = true
    error = nil
    Task {
      defer { exporting = false }
      guard documentID == document else { return }
      do {
        let data = try await capturePage(png: png)
        guard documentID == document else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = png ? [.png] : [.pdf]
        panel.nameFieldStringValue = "Schnaps Page." + (png ? "png" : "pdf")
        if let url = dialogs.choose(panel) {
          try data.write(to: url, options: .atomic)
        }
      } catch {
        if documentID == document { self.error = error.localizedDescription }
      }
    }
  }
  private func capturePage(png: Bool) async throws -> Data {
    if png { return try await capturePNG() }
    return try await withCheckedThrowingContinuation { continuation in
      webView.createPDF(configuration: WKPDFConfiguration()) { continuation.resume(with: $0) }
    }
  }
  static func rasterSize(width: Double, height: Double) throws -> (Int, Int) {
    guard width.isFinite, height.isFinite, width > 0, height > 0, width <= 16000, height <= 32000,
      ceil(width) * ceil(height) <= 32_000_000
    else {
      throw TextCodecError.invalid(
        "This page is too large for PNG. Save it as a PDF instead (PNG limit: 32 megapixels).")
    }
    return (Int(ceil(width)), Int(ceil(height)))
  }
  private func captureScript(_ body: String, arguments: [String: Any] = [:]) async throws
    -> [String: Double]
  {
    try await withCheckedThrowingContinuation { continuation in
      webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .defaultClient) {
        result in
        switch result {
        case .success(let value):
          continuation.resume(
            returning: (value as? [String: NSNumber])?.mapValues(\.doubleValue) ?? [:])
        case .failure(let error): continuation.resume(throwing: error)
        }
      }
    }
  }
  private func capturePNG() async throws -> Data {
    let document = documentID
    let originalURL = webView.url
    let setup = #"""
      const x=scrollX,y=scrollY;
      const pageHeight=Math.max(document.documentElement.scrollHeight,document.body?.scrollHeight||0);
      const records=[];
      for (const element of document.querySelectorAll('*')) {
        const style=getComputedStyle(element),position=style.position;
        if(position==='fixed'||position==='sticky') {
          const rect=element.getBoundingClientRect(),bottom=parseFloat(style.bottom);
          records.push({element,style:element.getAttribute('style'),position,rect,bottom,
            bottomAnchored:position==='fixed'&&Number.isFinite(bottom)&&rect.top>innerHeight/2&&Math.abs(rect.bottom+bottom-innerHeight)<3});
        }
      }
      globalThis.schnapsCapture={x,y,changes:records.map(item=>[item.element,item.style])};
      for(const item of records) {
        const element=item.element;
        element.style.setProperty('position',item.position==='fixed'?'absolute':'relative','important');
        if(item.position==='fixed') {
          const parent=element.offsetParent,parentRect=parent?.getBoundingClientRect();
          const baseX=parentRect?parentRect.left+scrollX+(parent.clientLeft||0):0;
          const baseY=parentRect?parentRect.top+scrollY+(parent.clientTop||0):0;
          const top=item.bottomAnchored?pageHeight-item.rect.height-item.bottom:item.rect.top;
          for(const [property,value] of Object.entries({top:(top-baseY)+'px',left:(item.rect.left-baseX)+'px',right:'auto',bottom:'auto',width:item.rect.width+'px',height:item.rect.height+'px','box-sizing':'border-box'})) {
            element.style.setProperty(property,value,'important');
          }
        }
      }
      return {width:document.documentElement.clientWidth,height:Math.max(document.documentElement.scrollHeight,document.body?.scrollHeight||0),viewport:innerHeight};
      """#
    let restore = #"""
      const saved=globalThis.schnapsCapture;
      if(saved) {
        for(const [element,style] of saved.changes) {
          if(style===null) {
            // Synchronize WebKit's pending CSSOM mutations before removing the attribute.
            element.getAttribute('style');
            element.removeAttribute('style');
          } else element.setAttribute('style',style);
        }
        scrollTo({left:saved.x,top:saved.y,behavior:"instant"});delete globalThis.schnapsCapture;
      }
      return {};
      """#
    do {
      let geometry = try await captureScript(setup)
      let (width, height) = try Self.rasterSize(
        width: geometry["width"] ?? 0, height: geometry["height"] ?? 0)
      guard let viewport = geometry["viewport"], viewport.isFinite, viewport > 0,
        let context = CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
          space: CGColorSpace(name: CGColorSpace.sRGB)!,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { throw ScreenshotExport.ExportError.encoding }
      context.setFillColor(NSColor.white.cgColor)
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
      var y = 0.0
      while y < Double(height) {
        guard documentID == document, webView.url == originalURL else {
          throw TextCodecError.invalid(
            "The page changed during capture. Try again after it finishes loading.")
        }
        // Animation frames can pause when the preview is covered. Scroll synchronously
        // and let takeSnapshot wait for the screen update, even on smooth-scrolling pages.
        let position = try await captureScript(
          "scrollTo({left:0,top:y,behavior:'instant'});return {y:scrollY};",
          arguments: ["y": y])
        let offset = max(0, y - (position["y"] ?? y))
        let part = min(viewport - offset, Double(height) - y)
        guard part >= 1 else { throw ScreenshotExport.ExportError.encoding }
        let config = WKSnapshotConfiguration()
        config.rect = CGRect(x: 0, y: offset, width: Double(width), height: part)
        config.snapshotWidth = NSNumber(value: width)
        config.afterScreenUpdates = true
        let image = try await snapshot(webView, config)
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
          throw ScreenshotExport.ExportError.encoding
        }
        context.draw(
          cg, in: CGRect(x: 0, y: Double(height) - y - part, width: Double(width), height: part))
        y += part
      }
      guard let image = context.makeImage(),
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
      else { throw ScreenshotExport.ExportError.encoding }
      _ = try? await captureScript(restore)
      return data
    } catch {
      _ = try? await captureScript(restore)
      throw error
    }
  }

}

private struct BrowserContent: NSViewRepresentable {
  let webView: WKWebView
  func makeNSView(context: Context) -> WKWebView { webView }
  func updateNSView(_ nsView: WKWebView, context: Context) {}
}
private struct BrowserPreviewView: View {
  @ObservedObject var model: BrowserPreview
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        TextField("Website address", text: $model.address).onSubmit(model.load)
        Button("Open", action: model.load).disabled(model.busy)
        if model.busy { ProgressView().controlSize(.small) }
      }.padding(10)
      HStack {
        TextField("Viewport width", value: $model.width, format: .number).frame(width: 150)
        Picker("Breakpoint", selection: $model.width) {
          if !BrowserPreview.breakpoints.contains(model.width) {
            Text("Custom").tag(model.width)
          }
          ForEach(BrowserPreview.breakpoints, id: \.self) {
            Text("\(Int($0)) pt").tag($0)
          }
        }.frame(width: 180)
        Toggle("Grid", isOn: $model.grid)
        Spacer()
        Button("Full-page PNG") { model.export(png: true) }.disabled(!model.canExport)
        Button("Full-page PDF") { model.export(png: false) }.disabled(!model.canExport)
      }.padding([.horizontal, .bottom], 10)
      Divider()
      GeometryReader { geometry in
        ScrollView(.horizontal) {
          BrowserContent(webView: model.webView).frame(
            width: model.width,
            height: geometry.size.height
          )
          .overlay {
            if model.grid {
              Canvas { context, size in
                let width = size.width / 12
                for index in 0..<12 {
                  let rect = CGRect(
                    x: Double(index) * width + 4, y: 0, width: width - 8, height: size.height)
                  context.fill(Path(rect), with: .color(.blue.opacity(0.10)))
                }
              }.allowsHitTesting(false)
            }
          }
        }
      }
    }
    .alert(
      "Responsive Preview",
      isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
    ) {
      Button("OK") { model.error = nil }
    } message: {
      Text(model.error ?? "")
    }
  }
}
