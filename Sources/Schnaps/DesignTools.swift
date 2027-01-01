import AppKit
import Combine
import MeasurementCore
import SwiftUI
import UniformTypeIdentifiers

enum DesignTool: String, CaseIterable, Identifiable, Codable {
  case ruler = "Rulers"
  case guides = "Guides"
  case frames = "Frames"
  case overlay = "Design Overlay"
  case screens = "Screens"
  case loupe = "Loupe"
  case crosshair = "Crosshair"
  var id: String { rawValue }
  var symbol: String {
    switch self {
    case .ruler: "ruler"
    case .guides: "line.3.horizontal"
    case .frames: "rectangle.dashed"
    case .overlay: "square.3.layers.3d"
    case .screens: "display"
    case .loupe: "plus.magnifyingglass"
    case .crosshair: "scope"
    }
  }
}

struct DesignMarker: Identifiable, Codable, Equatable {
  var id = UUID()
  var tool: DesignTool
  var display: UInt32
  var x = 100.0, y = 100.0, width = 320.0, height = 240.0
  var angle = 0.0, scale = 1.0
  var vertical = false, locked = false
  var isVisible = true
  var columns = 1, rows = 1
  var spacing = 0.0, margin = 16.0, gutter = 16.0
  var opacity = 0.6, imageName: String?
  var marks = true, calipers = false, square = false, safeAreas = false
  var color = "0A84FFFF"
  var attachedWindow: UInt32?
  var topInset = 0.0, bottomInset = 0.0, leftInset = 0.0, rightInset = 0.0, keyboardHeight = 0.0
  private(set) var screenTemplateID: String?
  var aspectRatio = 0.0
  var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
  var end: CGPoint {
    DesignGeometry.endpoint(origin: CGPoint(x: x, y: y), length: width, degrees: angle)
  }
  var screenTemplate: ScreenTemplate {
    if let saved = ScreenTemplate.presets.first(where: { $0.id == screenTemplateID }) { return saved }
    // Older layouts only stored the geometry. Several templates share a size.
    let matches = ScreenTemplate.presets.filter {
      ($0.width == width && $0.height == height) || ($0.width == height && $0.height == width)
    }
    return matches.first { $0.top == topInset && $0.bottom == bottomInset } ?? matches.first ?? .standardPhone
  }
  mutating func applyScreenTemplate(_ template: ScreenTemplate) {
    screenTemplateID = template.id
    aspectRatio = 0
    width = template.width
    height = template.height
    topInset = template.top
    bottomInset = template.bottom
    leftInset = 0
    rightInset = 0
    keyboardHeight = 0
  }
  mutating func validate() {
    x = x.isFinite ? min(100000, max(-100000, x)) : 100
    y = y.isFinite ? min(100000, max(-100000, y)) : 100
    width = width.isFinite ? min(16000, max(1, width)) : 320
    height = height.isFinite ? min(16000, max(1, height)) : 240
    angle = angle.isFinite ? angle.truncatingRemainder(dividingBy: 360) : 0
    scale = scale.isFinite ? min(1000, max(0.01, scale)) : 1
    spacing = spacing.isFinite ? min(1000, max(0, spacing)) : 0
    margin = margin.isFinite ? min(1000, max(0, margin)) : 0
    gutter = gutter.isFinite ? min(1000, max(0, gutter)) : 0
    opacity = opacity.isFinite ? min(1, max(0, opacity)) : 0.6
    columns = min(64, max(1, columns))
    rows = min(64, max(1, rows))
    for key in [
      \Self.topInset, \Self.bottomInset, \Self.leftInset, \Self.rightInset, \Self.keyboardHeight,
    ] {
      self[keyPath: key] = self[keyPath: key].isFinite ? min(16000, max(0, self[keyPath: key])) : 0
    }
    aspectRatio = aspectRatio.isFinite ? min(100, max(0, aspectRatio)) : 0
  }
}

enum VisionSimulation: String, CaseIterable, Identifiable {
  case normal = "Normal"
  case protanopia = "Protanopia"
  case deuteranopia = "Deuteranopia"
  case tritanopia = "Tritanopia"
  case grayscale = "Grayscale"
  case blur = "Blurred vision"
  var id: Self { self }
}

@MainActor
final class DesignTools: ObservableObject {
  static let shared = DesignTools()
  @Published var markers: [DesignMarker] = [] {
    didSet {
      presentationOrder.removeAll { entry in
        if case .marker(let id) = entry { return !markers.contains { $0.id == id } }
        return false
      }
      for marker in markers where marker.isVisible {
        if !oldValue.contains(where: { $0.id == marker.id && $0.isVisible }) {
          recordPresentation(.marker(marker.id))
        }
      }
      persist()
      redraw?()
    }
  }
  @Published var selectedID: UUID?
  fileprivate var pendingLoupe: Task<Void, Never>?
  @Published var tool: DesignTool = .ruler {
    didSet { if tool != .loupe { pendingLoupe?.cancel() } }
  }
  @Published var visible = false {
    didSet {
      if visible && !oldValue {
        for marker in markers where marker.isVisible { recordPresentation(.marker(marker.id)) }
      }
      redraw?()
    }
  }
  @Published var editing = false { didSet { redraw?() } }
  @Published var linked = false
  @Published var synchronizeLength = false
  @Published var synchronizeAngle = false
  @Published var crosshair = false {
    didSet {
      if crosshair && !oldValue { recordPresentation(.crosshair) }
      if !crosshair { frozenCrosshair = nil }
      redraw?()
    }
  }
  @Published var frozenCrosshair: CGPoint? { didSet { redraw?() } }
  @Published var relativeOrigin: CGPoint? { didSet { redraw?() } }
  @Published var lineWidth = 0.5 { didSet { redraw?() } }
  @Published var loupe = false {
    didSet {
      if loupe && !oldValue { recordPresentation(.loupe) }
      if !loupe { frozenLoupe = nil }
      redraw?()
    }
  }
  @Published var zoom = 8.0 { didSet { redraw?() } }
  @Published var pixelGrid = true
  @Published var colorFormat = "Hex"
  @Published var referenceFormat = "RGB"
  @Published var colorSample: InspectorColor?
  @Published var contrastSample: InspectorColor?
  var colorValue: String { colorSample?.formatted(colorFormat) ?? "—" }
  var referenceColor: String { colorSample?.formatted(referenceFormat) ?? "—" }
  var contrast: String {
    guard let colorSample, let contrastSample else { return "—" }
    return String(format: "%.2f:1", colorSample.contrast(with: contrastSample))
  }
  @Published var frozenLoupe: CGPoint? {
    didSet { if frozenLoupe != oldValue { redraw?() } }
  }
  @Published var vision: VisionSimulation = .normal { didSet { redraw?() } }
  @Published var retinaPreview = false { didSet { redraw?() } }
  @Published var swatches: [String] = [] {
    didSet { defaults.set(swatches, forKey: "designSwatches") }
  }
  @Published var error: String?
  var windowRefresh: Task<Void, Never>?
  let windowSystem: WindowSystem
  private let dialogs: FileDialogs
  private let pasteboard: NSPasteboard
  @Published var availableWindows: [DesignWindow] = []
  var hasVisibleMarkers: Bool { visible && markers.contains(where: \.isVisible) }
  var isActive: Bool { hasVisibleMarkers || loupe || crosshair }
  private enum Presentation: Equatable { case marker(UUID), loupe, crosshair }
  private var presentationOrder: [Presentation] = []
  private func recordPresentation(_ entry: Presentation) {
    presentationOrder.removeAll { $0 == entry }
    presentationOrder.append(entry)
  }
  /// Dismiss appearances, not saved geometry or arbitrary edits. Restoring a marker
  /// from the inspector makes it the newest appearance again.
  @discardableResult func dismissLastTool() -> Bool {
    let last = presentationOrder.last { entry in
      switch entry {
      case .marker(let id): visible && markers.contains { $0.id == id && $0.isVisible }
      case .loupe: loupe
      case .crosshair: crosshair
      }
    }
    guard let last else { return false }
    presentationOrder.removeAll { $0 == last }
    switch last {
    case .marker(let id):
      if let index = markers.firstIndex(where: { $0.id == id }) { markers[index].isVisible = false }
      if selectedID == id { selectMarker(markers.last(where: \.isVisible)?.id) }
      if !markers.contains(where: \.isVisible) { visible = false }
    case .loupe: loupe = false
    case .crosshair: crosshair = false
    }
    if !isActive { editing = false }
    return true
  }
  var redraw: (() -> Void)?
  var show: ((DesignTool) -> Void)?
  var dismiss: (() -> Void)?
  var capture: ((Bool) -> Void)?
  private let key = "designMarkers.v1"
  private let defaults: UserDefaults
  let imageFolder: URL
  init(defaults: UserDefaults = .standard, imageFolder: URL = DesignTools.defaultImageFolder,
       windowSystem: WindowSystem = WindowSystem(),
       dialogs: FileDialogs = FileDialogs(), pasteboard: NSPasteboard = .general) {
    self.dialogs = dialogs
    self.pasteboard = pasteboard
    self.windowSystem = windowSystem
    self.imageFolder = imageFolder
    self.defaults = defaults
    if let data = defaults.data(forKey: key),
      let items = try? JSONDecoder().decode([DesignMarker].self, from: data)
    {
      markers = Array(items.prefix(100)).map {
        var m = $0
        m.validate()
        m.attachedWindow = nil
        return m
      }
    }
    swatches = Array((defaults.stringArray(forKey: "designSwatches") ?? []).prefix(128))
    rehomeMissingDisplays()
  }
  func rehomeMissingDisplays() {
    let result = rehomed(markers)
    if result != markers { markers = result }
    func onScreen(_ point: CGPoint) -> Bool {
      NSScreen.screens.contains { $0.frame.containsDesktopPoint(point) }
    }
    if let frozenLoupe, !onScreen(frozenLoupe) {
      self.frozenLoupe = nil
      colorSample = nil
    }
    if let frozenCrosshair, !onScreen(frozenCrosshair) { self.frozenCrosshair = nil }
    if let relativeOrigin, !onScreen(relativeOrigin) { self.relativeOrigin = nil }
  }
  private func rehomed(_ items: [DesignMarker]) -> [DesignMarker] {
    guard let main = NSScreen.main else { return items }
    let ids = Set(NSScreen.screens.map { Self.displayID($0) })
    return items.map { marker in
      guard !ids.contains(marker.display) else { return marker }
      var marker = marker
      marker.display = Self.displayID(main)
      marker.x = min(max(0, marker.x), max(0, main.frame.width - min(40, marker.width)))
      marker.y = min(max(0, marker.y), max(0, main.frame.height - min(40, marker.height)))
      return marker
    }
  }
  var selected: DesignMarker? { markers.first { $0.id == selectedID } }
  func selectMarker(_ id: UUID?) {
    selectedID = id
    if let selected { tool = selected.tool }
  }
  func selectTool(_ kind: DesignTool) {
    tool = kind
    guard kind != .loupe, kind != .crosshair, selected?.tool != kind else { return }
    selectedID = markers.last { $0.tool == kind && $0.isVisible }?.id
      ?? markers.last { $0.tool == kind }?.id
  }
  var selectedMarkerIsShown: Bool {
    get { visible && selected?.isVisible == true }
    set {
      guard let index = markers.firstIndex(where: { $0.id == selectedID }) else { return }
      markers[index].isVisible = newValue
      if newValue {
        visible = true
        recordPresentation(.marker(markers[index].id))
      } else if !hasVisibleMarkers {
        visible = false
        if !isActive { editing = false }
      }
    }
  }
  func centerSelectedMarker() {
    guard let marker = selected,
          let screen = NSScreen.screens.first(where: { Self.displayID($0) == marker.display })
    else { return }
    update {
      $0.x = (screen.frame.width - $0.width) / 2
      $0.y = (screen.frame.height - $0.height) / 2
    }
  }
  func applyBreakpoint(_ width: Double) {
    if selected?.attachedWindow != nil { resizeAttachedWindow(width: width) }
    else { update { $0.width = width } }
  }
  func swapOrientation() {
    guard let index = markers.firstIndex(where: { $0.id == selectedID }) else { return }
    var marker = markers[index]
    // Updating the width through update(_:) would also recompute the locked height.
    (marker.width, marker.height) = (marker.height, marker.width)
    if marker.aspectRatio > 0 { marker.aspectRatio = 1 / marker.aspectRatio }
    marker.validate()
    markers[index] = marker
  }
  func update(_ change: (inout DesignMarker) -> Void) {
    guard let index = markers.firstIndex(where: { $0.id == selectedID }) else { return }
    let old = markers[index]
    var marker = old
    change(&marker)
    marker.validate()
    if marker.aspectRatio > 0 {
      if marker.width != old.width {
        marker.height = marker.width / marker.aspectRatio
      } else if marker.height != old.height {
        marker.width = marker.height * marker.aspectRatio
      }
      marker.validate()
    }
    var result = markers
    result[index] = marker
    if linked {
      for i in result.indices
      where result[i].id != marker.id && result[i].tool == marker.tool
        && result[i].display == marker.display && !result[i].locked
      {
        result[i].x += marker.x - old.x
        result[i].y += marker.y - old.y
        result[i].validate()
      }
    }
    if marker.tool == .ruler {
      for i in result.indices where result[i].id != marker.id && result[i].tool == .ruler && !result[i].locked {
        if synchronizeLength { result[i].width = marker.width }
        if synchronizeAngle { result[i].angle = marker.angle }
      }
    }
    markers = result
  }
  func add(_ kind: DesignTool, screen: NSScreen? = nil, screenTemplate: ScreenTemplate = .standardPhone) {
    let screen =
      screen ?? NSScreen.screens.first(where: { $0.frame.containsDesktopPoint(NSEvent.mouseLocation) })
      ?? NSScreen.main
    guard let screen else { return }
    let display = Self.displayID(screen)
    if kind == .ruler && markers.filter({ $0.tool == .ruler }).count >= 2 {
      selectedID = markers.first(where: { $0.tool == .ruler && !$0.isVisible })?.id
        ?? markers.first(where: { $0.tool == .ruler })?.id
      update { $0.isVisible = true }
      tool = kind
      visible = true
      if let selectedID { recordPresentation(.marker(selectedID)) }
      editing = true
      return
    }
    guard markers.count < 100 else {
      error = "Keep at most 100 markers in a layout."
      return
    }
    var marker = DesignMarker(tool: kind, display: display)
    marker.x = min(160, screen.frame.width / 4)
    marker.y = min(160, screen.frame.height / 4)
    if kind == .guides {
      marker.width = screen.frame.width
      marker.height = screen.frame.height
    }
    if kind == .overlay {
      marker.width = min(960, screen.frame.width - 100)
      marker.height = min(640, screen.frame.height - 100)
      marker.columns = 12
      marker.spacing = 8
    }
    if kind == .screens {
      marker.safeAreas = true
      marker.applyScreenTemplate(screenTemplate)
    }
    markers.append(marker)
    selectedID = marker.id
    tool = kind
    visible = true
    editing = true
  }
  func duplicate() { duplicate(forDrag: false) }
  func duplicate(forDrag: Bool) {
    guard var marker = selected, markers.count < 100 else { return }
    if marker.tool == .ruler && markers.filter({ $0.tool == .ruler }).count >= 2 { return }
    marker.id = UUID()
    if forDrag {
      marker.attachedWindow = nil
    } else {
      marker.x += 20
      marker.y += 20
    }
    markers.append(marker)
    selectedID = marker.id
  }
  func remove() {
    guard let selectedID else { return }
    removeMarker(id: selectedID)
  }
  func removeMarker(id: UUID) {
    markers.removeAll { $0.id == id }
    finishRemoval()
  }
  func removeAllMarkers(rulersAndGuidesOnly: Bool = false) {
    markers.removeAll { !rulersAndGuidesOnly || $0.tool == .ruler || $0.tool == .guides }
    finishRemoval()
  }
  private func finishRemoval() {
    if !markers.contains(where: { $0.id == selectedID }) {
      selectMarker(markers.last(where: \.isVisible)?.id ?? markers.last?.id)
    }
    if !markers.contains(where: \.isVisible) { visible = false }
    if !isActive { editing = false }
  }
  func hide() {
    pendingLoupe?.cancel()
    visible = false
    editing = false
    crosshair = false
    loupe = false
  }
  func saveColor() {
    guard let sample = colorSample, !swatches.contains(sample.hex) else { return }
    guard swatches.count < 128 else {
      error = "The palette already has 128 colors. Export and clear it before saving more."
      return
    }
    swatches.append(sample.hex)
  }
  func copyColor() {
    guard colorSample != nil else { return }
    copyColorValue(colorValue)
  }
  func copyColorValue(_ value: String) {
    let failure = L("The color could not be copied. Try again.")
    if !pasteboard.replaceText(value) { error = failure }
    else if error == failure { error = nil }
  }
  private func performFileAction(_ action: () throws -> Void) {
    do {
      try action()
      error = nil
    } catch {
      self.error = error.localizedDescription
    }
  }

  func exportPalette(aco: Bool) {
    let panel = NSSavePanel()
    panel.allowedContentTypes = aco ? [UTType(filenameExtension: "aco") ?? .data] : [.json]
    panel.nameFieldStringValue = "Schnaps Colors." + (aco ? "aco" : "json")
    guard let url = dialogs.choose(panel) else { return }
    performFileAction { try writePalette(to: url, aco: aco) }
  }
  func writePalette(to url: URL, aco: Bool) throws {
    let data =
      aco
      ? ColorPalette.aco(swatches.compactMap(InspectorColor.init(hex:)))
      : try JSONEncoder().encode(swatches)
    try data.write(to: url, options: .atomic)
  }
  func clearPalette() {
    let alert = NSAlert()
    alert.messageText = "Clear Saved Colors?"
    alert.informativeText = "Export your palette first if you want to keep a copy."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Clear")
    if dialogs.confirm(alert) == .alertSecondButtonReturn { swatches = [] }
  }
  func importPalette() {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = false
    guard let url = dialogs.choose(panel) else { return }
    performFileAction { try readPalette(from: url) }
  }
  func readPalette(from url: URL) throws {
    let data = try FileDialogs.readSmallFile(url)
    let values =
      try url.pathExtension.lowercased() == "aco"
      ? ColorPalette.readACO(data).map(\.hex) : JSONDecoder().decode([String].self, from: data)
    let valid = values.compactMap(InspectorColor.init(hex:)).map(\.hex)
    guard valid.count == values.count else {
      throw TextCodecError.invalid("Palette must contain six-digit RGB hex colors.")
    }
    var seen = Set(swatches)
    let additions = valid.filter { seen.insert($0).inserted }
    guard swatches.count + additions.count <= 128 else {
      throw TextCodecError.invalid("Import would exceed 128 colors. Export and clear the saved palette first.")
    }
    swatches.append(contentsOf: additions)
  }
  func exportLayout() {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.json]
    panel.nameFieldStringValue = "Schnaps Layout.json"
    guard let url = dialogs.choose(panel) else { return }
    performFileAction { try writeLayout(to: url) }
  }
  func writeLayout(to url: URL) throws {
    try JSONEncoder().encode(markers).write(to: url, options: .atomic)
  }
  func importLayout() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    panel.allowsMultipleSelection = false
    guard let url = dialogs.choose(panel) else { return }
    performFileAction { try readLayout(from: url) }
  }
  func readLayout(from url: URL) throws {
    let data = try FileDialogs.readSmallFile(url)
    let decoded = try JSONDecoder().decode([DesignMarker].self, from: data)
    guard decoded.count <= 100, decoded.filter({ $0.tool == .ruler }).count <= 2,
      !decoded.contains(where: { $0.tool == .loupe || $0.tool == .crosshair })
    else { throw CocoaError(.fileReadCorruptFile) }
    markers = rehomed(decoded.map {
      var item = $0
      item.id = UUID()
      item.validate()
      item.imageName = nil
      item.attachedWindow = nil
      return item
    })
    selectMarker(markers.first(where: \.isVisible)?.id ?? markers.first?.id)
    visible = true
  }
  static func displayID(_ screen: NSScreen) -> UInt32 {
    (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
      ?? 0
  }
  static var defaultImageFolder: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Schnaps/Overlay Images", isDirectory: true)
  }
  func chooseImage(clipboard: Bool = false) {
    var image: NSImage?
    if clipboard {
      image = NSImage(pasteboard: pasteboard)
    } else {
      let panel = NSOpenPanel()
      panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic]
      panel.allowsMultipleSelection = false
      guard let url = dialogs.choose(panel) else { return }
      image = NSImage(contentsOf: url)
    }
    attachImage(image)
  }
  func attachImage(_ image: NSImage?) {
    guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
      cg.width <= 8192, cg.height <= 8192, cg.width * cg.height <= 32_000_000,
      let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    else {
      error = "Choose an image up to 32 megapixels and 8192 pixels per side."
      return
    }
    do {
      try FileManager.default.createDirectory(
        at: imageFolder, withIntermediateDirectories: true)
      let name = UUID().uuidString + ".png"
      try data.write(to: imageFolder.appendingPathComponent(name), options: .atomic)
      update {
        $0.imageName = name
        // Use one scale for both axes, even when low DPI metadata makes the logical size larger.
        $0.width = min(Double(cg.width), image.size.width)
        $0.height = $0.width * Double(cg.height) / Double(cg.width)
      }
    } catch { self.error = error.localizedDescription }
  }
  private var dragging = false
  func beginDragging() { dragging = true }
  func endDragging() {
    guard dragging else { return }
    dragging = false
    persist()
  }
  private func persist() {
    guard !dragging else { return }
    if let data = try? JSONEncoder().encode(markers) { defaults.set(data, forKey: key) }
  }
}

@MainActor
final class DesignToolsController {
  let state: DesignTools
  private var permission: ScreenRecordingPermission { state.windowSystem.permission }
  private let captureScreens: ScreenSnapshot.Capture
  private let sampleScreens: ScreenSnapshot.Capture
  private let export: (ScreenSnapshot, CGRect, Bool) throws -> Void
  private let presentAlert: (NSAlert) -> NSApplication.ModalResponse
  private var screenObserver: NSObjectProtocol?
  private var windows: [DesignPanel] = []
  private var ticker: Timer?
  private var captureTask: Task<Void, Never>?
  private var exportTask: Task<Void, Never>?
  private var snapshots: [UInt32: ScreenSnapshot] = [:]
  private var lastCapture = Date.distantPast
  private var screenPreview: Bool {
    state.visible && (state.vision != .normal || state.retinaPreview)
      && state.markers.contains { $0.tool == .screens && $0.isVisible }
  }
  private var needsPixels: Bool {
    state.loupe || screenPreview || (state.editing && NSEvent.modifierFlags.contains(.control))
  }
  private var lastWindowUpdate = Date.distantPast
  private var previousApp: NSRunningApplication?
  private var dismissingTool = false
  private var wasEditing = false
  private var localMouseMonitor: Any?
  private var globalMouseMonitor: Any?
  init(state: DesignTools = .shared,
       captureScreens: @escaping ScreenSnapshot.Capture = ScreenSnapshot.capture,
       sampleScreens: @escaping ScreenSnapshot.Capture = ScreenSnapshot.sample,
       export: @escaping (ScreenSnapshot, CGRect, Bool) throws -> Void = { snapshot, region, copy in
         _ = try ScreenshotExport.export(snapshot: snapshot, region: region, copy: copy, togglePadding: false)
       },
       presentAlert: @escaping (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }) {
    self.state = state
    self.captureScreens = captureScreens
    self.sampleScreens = sampleScreens
    self.export = export
    self.presentAlert = presentAlert
    let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseUp]
    localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
      self?.updateMouseInput(after: event.type)
      return event
    }
    globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
      self?.updateMouseInput(after: event.type)
    }
    state.redraw = { [weak self] in self?.synchronize() }
    state.show = { [weak self] tool in self?.activate(tool) }
    state.capture = { [weak self] copy in self?.captureSelected(copy: copy) }
    state.dismiss = { [weak self] in self?.dismissLastTool() }
    screenObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in self?.rebuild() }
    }
  }
  func stop() {
    exportTask?.cancel()
    exportTask = nil
    if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
    if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
    if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    localMouseMonitor = nil
    globalMouseMonitor = nil
    screenObserver = nil
    state.hide()
    for window in windows { window.close() }
    windows.removeAll()
  }

  func activate(_ tool: DesignTool, screenTemplate: ScreenTemplate = .standardPhone) {
    state.pendingLoupe?.cancel()
    if tool == .loupe && !state.loupe {
      permission.refresh()
      guard permission.granted else {
        state.tool = tool
        requestCapture()
        return
      }
    }
    present(tool, screenTemplate: screenTemplate)
  }

  private func present(_ tool: DesignTool, screenTemplate: ScreenTemplate = .standardPhone) {
    if tool == .loupe || tool == .crosshair {
      state.tool = tool
      if tool == .loupe {
        state.loupe.toggle()
      } else {
        state.crosshair.toggle()
      }
      state.editing = false
    } else {
      state.add(tool, screenTemplate: screenTemplate)
    }
    synchronize()
    if (tool == .loupe && state.loupe) || (tool == .crosshair && state.crosshair),
      let window = windows.first(where: { $0.frame.containsDesktopPoint(NSEvent.mouseLocation) }) {
      previousApp = NSWorkspace.shared.frontmostApplication
      window.makeKey()
      window.makeFirstResponder(window.contentView)
    }
  }
  private func restorePreviousApplication() {
    guard let previousApp else { return }
    for window in windows where window.isKeyWindow { window.resignKey() }
    if previousApp.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp.activate(options: []) }
    self.previousApp = nil
  }
  private func dismissLastTool() {
    dismissingTool = true
    _ = state.dismissLastTool()
    dismissingTool = false
  }
  private func requestCapture() {
    let alert = NSAlert()
    alert.messageText = "Allow Screen Recording for Loupe"
    alert.informativeText =
      "Loupe reads screen pixels to magnify and sample colors. Other design markers work without access."
    alert.addButton(withTitle: permission.buttonTitle)
    alert.addButton(withTitle: "Cancel")
    if presentAlert(alert) == .alertFirstButtonReturn {
      if permission.hasRequested {
        permission.openSettings()
      } else {
        state.pendingLoupe = permission.requestForTool { [weak self] in
          self?.present(.loupe)
        }
      }
    }
  }
  private var ownsCursor = false
  private func updateMouseInput(after eventType: NSEvent.EventType? = nil) {
    var dragWindow = windows.first { ($0.contentView as? DesignCanvas)?.isDragging == true }
    // A release on another display can arrive outside the panel that started the drag.
    if eventType == .leftMouseUp, let source = dragWindow?.contentView as? DesignCanvas {
      source.cancelDragging()
      dragWindow = nil
    }
    var cursor: NSCursor? = dragWindow == nil ? nil : .closedHand
    for window in windows {
      guard let canvas = window.contentView as? DesignCanvas else { continue }
      if let dragWindow {
        window.ignoresMouseEvents = window !== dragWindow
        continue
      }
      window.ignoresMouseEvents = !canvas.wantsMouseInput
      canvas.updateHover()
      if window.isVisible, let candidate = canvas.editingCursor { cursor = candidate }
    }
    if let cursor {
      cursor.set()
      ownsCursor = true
    } else if ownsCursor {
      NSCursor.arrow.set()
      ownsCursor = false
    }
  }
  private func rebuild() {
    let hadFocus = windows.contains(where: { $0.isKeyWindow })
    state.endDragging()
    discardSamples()
    for window in windows {
      window.orderOut(nil)
      window.close()
    }
    windows = []
    state.rehomeMissingDisplays()
    synchronize()
    if hadFocus && (state.editing || state.loupe || state.crosshair) {
      let point = state.frozenLoupe ?? state.frozenCrosshair ?? NSEvent.mouseLocation
      let target = windows.first { $0.frame.containsDesktopPoint(point) } ?? windows.first
      target?.makeKey()
      target?.makeFirstResponder(target?.contentView)
    }
  }
  private func discardSamples() {
    captureTask?.cancel()
    captureTask = nil
    snapshots.removeAll()
    for window in windows { (window.contentView as? DesignCanvas)?.clearVisionCache() }
  }
  private func synchronize() {
    let beganEditing = state.editing && !wasEditing
    wasEditing = state.editing
    // A hidden panel won't draw again until shown, so release obsolete images here.
    for window in windows { (window.contentView as? DesignCanvas)?.discardUnusedMockups() }
    guard state.isActive else {
      for window in windows {
        window.orderOut(nil)
        (window.contentView as? DesignCanvas)?.cancelDragging()
      }
      updateMouseInput()
      ticker?.invalidate()
      ticker = nil
      discardSamples()
      state.colorSample = nil
      state.frozenLoupe = nil
      restorePreviousApplication()
      return
    }
    if !needsPixels { discardSamples() }
    if windows.isEmpty {
      for screen in NSScreen.screens {
        let window = DesignPanel(
          contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
          backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.animationBehavior = .none
        window.acceptsMouseMovedEvents = true
        let canvas = DesignCanvas(
          frame: CGRect(origin: .zero, size: screen.frame.size), screen: screen, state: state)
        canvas.snapshot = { [weak self] in self?.snapshots[DesignTools.displayID(screen)] }
        canvas.inputChanged = { [weak self] in self?.updateMouseInput() }
        window.contentView = canvas
        windows.append(window)
      }
    }
    for window in windows {
      if !state.editing, let canvas = window.contentView as? DesignCanvas, canvas.isDraggingMarker {
        canvas.cancelDragging()
      }
      if !window.isVisible { window.orderFrontRegardless() }
      window.contentView?.needsDisplay = true
    }
    updateMouseInput()
    if beganEditing,
      let window = windows.first(where: { $0.frame.containsDesktopPoint(NSEvent.mouseLocation) }),
      !window.isKeyWindow
    {
      previousApp = NSWorkspace.shared.frontmostApplication
      window.makeKey()
      window.makeFirstResponder(window.contentView)
    }
    if !state.editing && !state.loupe && !state.crosshair && !dismissingTool { restorePreviousApplication() }
    if ticker == nil {
      let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.tick() }
      }
      RunLoop.main.add(timer, forMode: .common)
      ticker = timer
    }
  }
  private func tick() {
    if state.loupe && !state.editing && windows.contains(where: { $0.isKeyWindow }),
      let target = windows.first(where: { $0.frame.containsDesktopPoint(state.frozenLoupe ?? NSEvent.mouseLocation) }),
      !target.isKeyWindow
    {
      target.makeKey()
      target.makeFirstResponder(target.contentView)
    }
    if state.crosshair || state.loupe {
      for window in windows { window.contentView?.needsDisplay = true }
    }
    if Date().timeIntervalSince(lastWindowUpdate) > 0.5 {
      lastWindowUpdate = Date()
      followWindows()
    }
    guard needsPixels, permission.granted else {
      if captureTask != nil || !snapshots.isEmpty { discardSamples() }
      return
    }
    guard captureTask == nil, exportTask == nil, Date().timeIntervalSince(lastCapture) > 0.25 else { return }
    lastCapture = Date()
    captureTask = Task { [weak self, sampleScreens] in
      defer { if !Task.isCancelled { self?.captureTask = nil } }
      do {
        let frames = try await sampleScreens()
        guard !Task.isCancelled, let self, self.needsPixels, self.permission.granted else { return }
        self.snapshots = frames
        // A screenshot can be requested before the next timer tick. Mark the
        // new sample ready to draw as soon as it replaces the previous frame.
        for window in self.windows { window.contentView?.needsDisplay = true }
      } catch { /* A transient capture failure keeps the last frame. */  }
    }
  }
  func followWindows() {
    guard state.visible,
      state.markers.contains(where: { $0.attachedWindow != nil && $0.isVisible }),
      state.windowSystem.permission.granted
    else { return }
    let windows = state.windowSystem.onScreen()
    var result = state.markers
    for index in result.indices {
      guard result[index].isVisible, let id = result[index].attachedWindow,
        let rect = windows[id]?.bounds
      else { continue }
      let displays = NSScreen.screens.map { screen in
        let id = DesignTools.displayID(screen)
        return (id: id, bounds: CGDisplayBounds(id))
      }
      if let best = DesignGeometry.bestDisplay(for: rect, displays: displays) {
        result[index].display = best
      }
      let display = CGDisplayBounds(result[index].display)
      result[index].x = rect.minX - display.minX
      result[index].y = rect.minY - display.minY
      result[index].width = rect.width
      result[index].height = rect.height
      result[index].validate()
    }
    if result != state.markers { state.markers = result }
  }
  private func captureSelected(copy: Bool) {
    guard exportTask == nil, let marker = state.selected else { return }
    permission.refresh()
    guard permission.granted else {
      state.error = "Allow Screen Recording in Settings → Permissions to capture a marker."
      return
    }
    state.error = nil
    let vision = marker.tool == .screens ? state.vision : .normal
    let canvas = windows.compactMap { $0.contentView as? DesignCanvas }
      .first { DesignTools.displayID($0.display) == marker.display }
    let region = canvas?.captureRegion(for: marker) ?? marker.rect
    exportTask = Task {
      defer { if !Task.isCancelled { exportTask = nil } }
      do {
        // A regular screenshot already contains any effect drawn by the screen marker.
        // Finish an in-flight sample before deciding whether the first frame needs a filter.
        if vision != .normal { await captureTask?.value }
        guard !Task.isCancelled else { return }
        let previewVisible = vision != .normal && state.vision == vision && state.visible
          && state.markers.contains(where: { $0.id == marker.id && $0.isVisible })
          && snapshots[marker.display] != nil
        if previewVisible { for window in windows { window.displayIfNeeded() } }
        let frames = try await captureScreens()
        guard !Task.isCancelled else { return }
        guard var snapshot = frames[marker.display] else {
          throw ScreenshotExport.ExportError.noCapture
        }
        if vision != .normal && !previewVisible {
          let image = VisionRenderer.apply(snapshot.image, mode: vision)
          if let pixels = PixelBuffer(image: image) {
            snapshot = ScreenSnapshot(
              image: image, pixels: pixels, scaleX: snapshot.scaleX, scaleY: snapshot.scaleY)
          }
        }
        try export(snapshot, region, copy)
      } catch { if !Task.isCancelled { state.error = error.localizedDescription } }
    }
  }
}

final class DesignPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}
