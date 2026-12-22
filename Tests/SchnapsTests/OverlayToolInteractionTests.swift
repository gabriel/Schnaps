import AppKit
import MeasurementCore
import Testing
@testable import Schnaps

@MainActor
private func mouse(_ type: NSEvent.EventType, at point: CGPoint, in view: NSView,
  modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
  try #require(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
    modifierFlags: modifiers, timestamp: 0, windowNumber: view.window?.windowNumber ?? 0,
    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
}

@MainActor
private func controlW(in view: NSView, repeat isRepeat: Bool = false) throws -> NSEvent {
  try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control],
    timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil,
    characters: "\u{17}", charactersIgnoringModifiers: "w", isARepeat: isRepeat, keyCode: 13))
}

@Test @MainActor func controlWClosesOnlyTheSelectedEditableMarkerAndIgnoresRepeat() throws {
  let screen = try #require(NSScreen.main)
  let name = "Schnaps.CloseSelectedMarker.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let state = DesignTools(defaults: defaults)
  let canvas = DesignCanvas(frame: CGRect(x: 0, y: 0, width: 800, height: 600), screen: screen, state: state)
  let panel = NSPanel(contentRect: canvas.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
  panel.isReleasedWhenClosed = false
  panel.contentView = canvas
  defer { panel.close() }
  let display = DesignTools.displayID(screen)
  let selected = DesignMarker(tool: .frames, display: display)
  var other = DesignMarker(tool: .screens, display: display)
  other.x = 330
  state.markers = [selected, other]
  state.visible = true
  state.editing = true
  state.selectedID = other.id
  let label = try #require(canvas.markerLabelRect(for: selected))
  let point = CGPoint(x: label.midX, y: label.midY)
  canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, in: canvas))
  canvas.keyDown(with: try controlW(in: canvas))
  canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: point, in: canvas))
  canvas.keyDown(with: try controlW(in: canvas, repeat: true))
  #expect(state.markers == [other])
  #expect(!canvas.isDragging)

  state.markers[0].locked = true
  canvas.keyDown(with: try controlW(in: canvas))
  #expect(state.markers.map(\.id) == [other.id])
}

@Test(arguments: [DesignTool.loupe, .crosshair]) @MainActor
func controlWClosesTheClickedPointerTool(tool: DesignTool) throws {
  let screen = try #require(NSScreen.main)
  let name = "Schnaps.ClosePointerTool.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let state = DesignTools(defaults: defaults)
  let canvas = DesignCanvas(frame: CGRect(x: 0, y: 0, width: 800, height: 600), screen: screen, state: state)
  let panel = NSPanel(contentRect: canvas.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
  panel.isReleasedWhenClosed = false
  panel.contentView = canvas
  defer { panel.close() }
  state.tool = tool == .loupe ? .crosshair : .loupe
  state.loupe = true
  state.crosshair = true
  state.frozenLoupe = screen.frame.desktopPoint(from: CGPoint(x: 150, y: 150))
  state.frozenCrosshair = screen.frame.desktopPoint(from: CGPoint(x: 500, y: 200))
  let label = canvas.floatingLabelRect(tool)
  let point = CGPoint(x: label.midX, y: label.midY)
  canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, in: canvas))
  canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, in: canvas))
  canvas.keyDown(with: try controlW(in: canvas))
  #expect(state.loupe == (tool == .crosshair))
  #expect(state.crosshair == (tool == .loupe))
}

@Test(arguments: [DesignTool.ruler, .guides, .frames, .overlay, .screens]) @MainActor
func everyMarkerHasVisibleGrabbableControlsAtDisplayEdges(tool: DesignTool) throws {
  let screen = try #require(NSScreen.main)
  let name = "Schnaps.AllControls.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let state = DesignTools(defaults: defaults)
  state.editing = true
  state.visible = true
  let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
  let canvas = DesignCanvas(frame: bounds, screen: screen, state: state)
  for point in [CGPoint(x: 2, y: 2), CGPoint(x: 798, y: 2),
    CGPoint(x: 2, y: 598), CGPoint(x: 798, y: 598), CGPoint(x: -100, y: -100)] {
    for vertical in [false, true] {
      var marker = DesignMarker(tool: tool, display: DesignTools.displayID(screen))
      marker.x = point.x
      marker.y = point.y
      marker.vertical = vertical
      state.markers = [marker]
      // A ruler whose origin is on another display has its controls on the owning canvas.
      if tool == .ruler && !bounds.contains(point) { continue }
      let label = try #require(canvas.markerLabelRect(for: marker))
      let button = try #require(canvas.removeButtonRect(for: marker))
      #expect(bounds.contains(label.union(button)))
      #expect(button.minY == label.minY)
      #expect(button.height == label.height)
      let center = CGPoint(x: label.midX, y: label.midY)
      #expect(canvas.cursor(at: center) === NSCursor.openHand)
      #expect(canvas.editableMarker(at: center)?.id == marker.id)
      state.markers[0].locked = true
      #expect(canvas.cursor(at: center) == nil)
      #expect(canvas.removeButtonRect(for: state.markers[0]) == nil)
      state.markers[0].locked = false
      state.markers[0].isVisible = false
      #expect(canvas.editableMarker(at: center) == nil)
      state.markers[0].isVisible = true
      state.editing = false
      #expect(canvas.cursor(at: center) == nil)
      state.editing = true
    }
  }
}

@Test @MainActor func screensHasOneTopLabelThatMovesItsMarkerAboveOverlappingTools() throws {
  let screen = try #require(NSScreen.main)
  let name = "Schnaps.LabelPriority.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let state = DesignTools(defaults: defaults)
  state.editing = true
  state.visible = true
  var screenMarker = DesignMarker(tool: .screens, display: DesignTools.displayID(screen))
  screenMarker.y = 0
  screenMarker.topInset = 59
  var covering = DesignMarker(tool: .frames, display: screenMarker.display)
  covering.x = 0; covering.y = 0; covering.width = 800; covering.height = 600
  state.markers = [screenMarker, covering]
  let canvas = DesignCanvas(frame: CGRect(x: 0, y: 0, width: 800, height: 600), screen: screen, state: state)
  let panel = NSPanel(contentRect: canvas.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
  panel.isReleasedWhenClosed = false
  panel.contentView = canvas
  defer { panel.close() }
  let labels = canvas.markerLabelRects(for: screenMarker)
  #expect(labels.count == 1)
  let label = try #require(labels.first)
  #expect(label.minY == canvas.bounds.minY)
  let start = CGPoint(x: label.midX, y: label.midY)
  #expect(canvas.editableMarker(at: start)?.id == screenMarker.id)
  #expect(canvas.cursor(at: start) === NSCursor.openHand)
  canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, in: canvas))
  let end = CGPoint(x: start.x + 30, y: start.y + 40)
  canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: canvas))
  canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, in: canvas))
  #expect(state.markers[0].x == screenMarker.x + 30)
  #expect(state.markers[0].y == screenMarker.y + 40)
  #expect(state.markers[0].width == screenMarker.width)
  #expect(state.markers[1] == covering)
  let movedLabel = try #require(canvas.markerLabelRect(for: state.markers[0]))
  #expect(movedLabel.maxY < state.markers[0].rect.minY)
}

@Test(arguments: [DesignTool.ruler, .guides, .frames, .overlay, .screens], [false, true]) @MainActor
func draggingAMarkerTransfersItsDisplayAndPersistsTheDrop(tool: DesignTool, above: Bool) throws {
  let screen = try #require(NSScreen.main)
  let name = "Schnaps.MarkerAcrossDisplays.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let state = DesignTools(defaults: defaults)
  let source = screen.frame
  let sourceID = DesignTools.displayID(screen)
  let targetID = UInt32.max
  let target = CGRect(x: above ? source.minX : source.maxX,
    y: above ? source.maxY : source.maxY - 1000, width: 1200, height: 1000)
  let canvas = DesignCanvas(frame: CGRect(origin: .zero, size: source.size), screen: screen, state: state) {
    [(sourceID, source), (targetID, target)]
  }
  let panel = DesignPanel(contentRect: source, styleMask: [.borderless, .nonactivatingPanel],
    backing: .buffered, defer: false)
  panel.isReleasedWhenClosed = false
  panel.contentView = canvas
  defer { panel.close() }
  var marker = DesignMarker(tool: tool, display: sourceID)
  marker.vertical = above
  state.markers = [marker]
  state.visible = true
  state.editing = true
  let saved = defaults.data(forKey: "designMarkers.v1")
  let label = try #require(canvas.markerLabelRect(for: marker))
  let start = CGPoint(x: label.midX, y: label.midY)
  let targetOrigin = source.displayPoint(from: target.desktopPoint(from: CGPoint(x: 80, y: 120)))
  let drop = CGPoint(x: start.x + targetOrigin.x - marker.x, y: start.y + targetOrigin.y - marker.y)

  canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, in: canvas))
  #expect(canvas.isDragging)
  canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: drop, in: canvas))
  let moved = try #require(state.selected)
  #expect(moved.id == marker.id)
  #expect(moved.display == targetID)
  #expect(abs(moved.x - 80) < 0.001)
  #expect(abs(moved.y - 120) < 0.001)
  #expect(moved.width == marker.width && moved.height == marker.height)
  #expect(defaults.data(forKey: "designMarkers.v1") == saved)
  canvas.mouseUp(with: try mouse(.leftMouseUp, at: drop, in: canvas))
  #expect(!canvas.isDragging)
  let persisted = try #require(defaults.data(forKey: "designMarkers.v1"))
  #expect(try JSONDecoder().decode([DesignMarker].self, from: persisted) == [moved])
}

@Test(arguments: [DesignTool.frames, .overlay, .screens]) @MainActor
func aMarkerAcrossTheSeamCanMoveAndCloseFromItsNewDisplay(tool: DesignTool) throws {
  let screen = try #require(NSScreen.main)
  let name = "Schnaps.MarkerSeam.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let state = DesignTools(defaults: defaults)
  let destination = screen.frame
  let destinationID = DesignTools.displayID(screen)
  let sourceID = UInt32.max
  let source = destination.offsetBy(dx: destination.width, dy: 0)
  let canvas = DesignCanvas(frame: CGRect(origin: .zero, size: destination.size), screen: screen, state: state) {
    [(sourceID, source), (destinationID, destination)]
  }
  let panel = DesignPanel(contentRect: destination, styleMask: [.borderless, .nonactivatingPanel],
    backing: .buffered, defer: false)
  panel.isReleasedWhenClosed = false
  panel.contentView = canvas
  defer { panel.close() }
  var marker = DesignMarker(tool: tool, display: sourceID)
  marker.x = -40
  state.markers = [marker]
  state.visible = true
  state.editing = true

  let projection = try #require(canvas.displayedMarkers.first)
  #expect(projection.rect.minX == destination.width - 40)
  #expect(canvas.markerLabelRect(for: projection) == nil)
  #expect(canvas.removeButtonRect(for: projection) == nil)
  let start = CGPoint(x: destination.width - 20, y: marker.y + 50)
  #expect(canvas.editableMarker(at: start)?.id == marker.id)

  let stationary = DesignMarker(tool: .frames, display: destinationID)
  state.markers.append(stationary)
  let drop = CGPoint(x: start.x - 170, y: start.y)
  canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, in: canvas))
  canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: drop, in: canvas))
  canvas.mouseUp(with: try mouse(.leftMouseUp, at: drop, in: canvas))

  let moved = try #require(state.selected)
  #expect(moved.id == marker.id)
  #expect(moved.display == destinationID)
  #expect(moved.rect.maxX > destination.width)
  #expect(state.markers == [moved, stationary])
  let button = try #require(canvas.removeButtonRect(for: moved))
  let click = try mouse(.leftMouseDown, at: CGPoint(x: button.midX, y: button.midY), in: canvas)
  #expect(canvas.acceptsFirstMouse(for: click))
  canvas.mouseDown(with: click)

  #expect(state.markers == [stationary])
  #expect(canvas.displayedMarkers == [stationary])
  let persisted = try #require(defaults.data(forKey: "designMarkers.v1"))
  #expect(try JSONDecoder().decode([DesignMarker].self, from: persisted) == [stationary])
}

@Test(arguments: [DesignTool.loupe, .crosshair], [false, true]) @MainActor
func floatingToolLabelsDragWithoutCloseControls(tool: DesignTool, editing: Bool) throws {
  let screen = try #require(NSScreen.main)
  let name = "Schnaps.FloatingControls.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let state = DesignTools(defaults: defaults)
  state.editing = editing
  state.loupe = tool == .loupe
  state.crosshair = tool == .crosshair
  let global = CGPoint(x: screen.frame.minX + 200, y: screen.frame.maxY - 200)
  if tool == .loupe { state.frozenLoupe = global } else { state.frozenCrosshair = global }
  let canvas = DesignCanvas(frame: CGRect(origin: .zero, size: screen.frame.size), screen: screen, state: state)
  let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
  panel.isReleasedWhenClosed = false
  panel.contentView = canvas
  defer { panel.close() }
  let stats = canvas.floatingText(tool)
  if tool == .loupe {
    #expect(stats.contains("8.0×"))
    #expect(stats.contains("Waiting for screen pixels"))
  } else {
    #expect(stats.contains("Crosshair"))
    #expect(stats.contains("x 200.0  y 200.0 pt"))
  }
  let label = canvas.floatingLabelRect(tool)
  #expect(canvas.bounds.contains(label))
  let start = CGPoint(x: label.midX, y: label.midY)
  #expect(canvas.cursor(at: start) === NSCursor.openHand)
  canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, in: canvas))
  #expect(canvas.cursor(at: start) === NSCursor.closedHand)
  let end = CGPoint(x: start.x - 60, y: start.y + 40)
  canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: canvas))
  canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, in: canvas))
  #expect((tool == .loupe ? state.frozenLoupe : state.frozenCrosshair) == CGPoint(x: global.x - 60, y: global.y - 40))
  let movedLabel = canvas.floatingLabelRect(tool)
  #expect(abs(movedLabel.minX - label.minX + 60) < 0.001)
  #expect(abs(movedLabel.minY - label.minY - 40) < 0.001)
  state.editing = false
  #expect(canvas.cursor(at: CGPoint(x: movedLabel.midX, y: movedLabel.midY)) === NSCursor.openHand)
  state.editing = editing
  let besideLabel = CGPoint(x: movedLabel.maxX + 15, y: movedLabel.midY)
  #expect(canvas.cursor(at: besideLabel) == nil)
  #expect(tool == .loupe ? state.loupe : state.crosshair)
  #expect(!canvas.isDragging)
}

@Test(arguments: [DesignTool.loupe, .crosshair]) @MainActor
func draggingAPinnedCursorToolTransfersItsSample(tool: DesignTool) throws {
  let screen = try #require(NSScreen.main)
  let name = "Schnaps.CursorToolAcrossDisplays.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let state = DesignTools(defaults: defaults)
  let source = screen.frame
  let sourceID = DesignTools.displayID(screen)
  let targetID = UInt32.max
  let target = source.offsetBy(dx: -source.width, dy: 0)
  let canvas = DesignCanvas(frame: CGRect(origin: .zero, size: source.size), screen: screen, state: state) {
    [(sourceID, source), (targetID, target)]
  }
  let panel = DesignPanel(contentRect: source, styleMask: [.borderless, .nonactivatingPanel],
    backing: .buffered, defer: false)
  panel.isReleasedWhenClosed = false
  panel.contentView = canvas
  defer { panel.close() }
  let sample = source.desktopPoint(from: CGPoint(x: 200, y: 200))
  if tool == .loupe {
    state.loupe = true
    state.frozenLoupe = sample
  } else {
    state.crosshair = true
    state.frozenCrosshair = sample
  }
  let label = canvas.floatingLabelRect(tool)
  let start = CGPoint(x: label.midX, y: label.midY)
  let drop = CGPoint(x: start.x - source.width, y: start.y + 30)
  canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, in: canvas))
  canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: drop, in: canvas))
  canvas.mouseUp(with: try mouse(.leftMouseUp, at: drop, in: canvas))

  let moved = try #require(tool == .loupe ? state.frozenLoupe : state.frozenCrosshair)
  #expect(target.contains(moved))
  #expect(abs(moved.x - sample.x + source.width) < 0.001)
  #expect(abs(moved.y - sample.y + 30) < 0.001)
}

@Test @MainActor func loupeLabelStaysBelowTheMagnifiedViewAtDisplayEdges() throws {
  let screen = try #require(NSScreen.main)
  let name = "Schnaps.LoupeLabel.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let state = DesignTools(defaults: defaults)
  state.loupe = true
  let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
  let canvas = DesignCanvas(frame: bounds, screen: screen, state: state)

  for x: CGFloat in [0, 200, 799] {
    for y: CGFloat in [0, 200, 599] {
      let point = CGPoint(x: x, y: y)
      state.frozenLoupe = screen.frame.desktopPoint(from: point)
      let view = canvas.loupeRect(at: point)
      let label = canvas.floatingLabelRect(.loupe)
      #expect(bounds.contains(view.union(label)))
      #expect(label.minY > view.maxY)
      #expect(label.minX < view.midX && label.maxX > view.midX)
      if x == 200 { #expect(label.midX == view.midX) }
      #expect(canvas.cursor(at: CGPoint(x: label.midX, y: label.midY)) === NSCursor.openHand)
    }
  }
}

@Test @MainActor func crosshairLabelStaysCenteredBelowTheIntersectionWhenItFits() throws {
  let screen = try #require(NSScreen.main)
  let name = "Schnaps.CrosshairLabel.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let state = DesignTools(defaults: defaults)
  state.crosshair = true
  let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
  let canvas = DesignCanvas(frame: bounds, screen: screen, state: state)

  for x: CGFloat in [0, 200, 799] {
    for y: CGFloat in [200, 599] {
      let point = CGPoint(x: x, y: y)
      state.frozenCrosshair = screen.frame.desktopPoint(from: point)
      let label = canvas.floatingLabelRect(.crosshair)
      #expect(bounds.contains(label))
      if x == 200 { #expect(label.midX == x) }
      if x == 0 { #expect(label.minX == bounds.minX) }
      if x == 799 { #expect(label.maxX == bounds.maxX) }
      #expect(y == 200 ? label.minY > y : label.maxY < y)
    }
  }
}

@Test @MainActor func spacePinsAndReleasesCrosshair() throws {
  let screen = try #require(NSScreen.main)
  let name = "Schnaps.CrosshairPin.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let state = DesignTools(defaults: defaults)
  state.crosshair = true
  let canvas = DesignCanvas(frame: CGRect(origin: .zero, size: screen.frame.size), screen: screen, state: state)
  let space = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
    timestamp: 0, windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ",
    isARepeat: false, keyCode: 49))

  canvas.keyDown(with: space)
  #expect(state.frozenCrosshair != nil)
  canvas.keyDown(with: space)
  #expect(state.frozenCrosshair == nil)
}

@Test(arguments: [false, true]) @MainActor
func measurementAreaLabelsDragAndClose(inFindMode: Bool) throws {
  let view = MeasurementView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), scale: 1,
    snapshot: nil, mode: inFindMode ? .findDimensions : .area)
  let panel = NSPanel(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
  panel.isReleasedWhenClosed = false
  panel.contentView = view
  defer { panel.close() }
  let first = CGRect(x: 100, y: 100, width: 160, height: 100)
  let other = CGRect(x: 500, y: 400, width: 100, height: 100)
  view.pinned = [first, other]
  let control = try #require(view.labelControls().first)
  let start = CGPoint(x: control.label.midX, y: control.label.midY)
  #expect(view.interactionCursor(at: start) === NSCursor.openHand)
  view.mouseDown(with: try mouse(.leftMouseDown, at: start, in: view))
  let end = CGPoint(x: start.x + 30, y: start.y + 40)
  view.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: view))
  #expect(view.interactionCursor(at: end) === NSCursor.closedHand)
  view.mouseUp(with: try mouse(.leftMouseUp, at: end, in: view))
  #expect(view.selection == first.offsetBy(dx: 30, dy: 40))
  #expect(view.pinned == [other])
  let active = try #require(view.labelControls().first { $0.target == .selection })
  let button = try #require(active.close)
  #expect(button.minY == active.label.minY)
  #expect(button.height == active.label.height)
  #expect(active.group.contains(button))
  let close = CGPoint(x: button.midX, y: button.minY + 1)
  #expect(view.interactionCursor(at: close) === NSCursor.pointingHand)
  view.mouseDown(with: try mouse(.leftMouseDown, at: close, in: view))
  view.mouseUp(with: try mouse(.leftMouseUp, at: close, in: view))
  #expect(view.selection == nil)
  #expect(view.pinned == [other])
}

@Test(arguments: [false, true]) @MainActor
func pinnedDistanceLabelsMoveAndCloseOnlyTheirSpans(paired: Bool) throws {
  let view = MeasurementView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), scale: 1,
    snapshot: nil, mode: .findDimensions)
  let horizontal = DimensionSpan(start: CGPoint(x: 100, y: 150), end: CGPoint(x: 300, y: 150))
  let vertical = DimensionSpan(start: CGPoint(x: 200, y: 100), end: CGPoint(x: 200, y: 250))
  let other = DimensionSpan(start: CGPoint(x: 500, y: 400), end: CGPoint(x: 600, y: 400))
  let spans = paired ? [horizontal, vertical] : [horizontal]
  view.pinnedDistances = spans + [other]
  let control = try #require(view.labelControls().first)
  let start = CGPoint(x: control.label.midX, y: control.label.midY)
  view.mouseDown(with: try mouse(.leftMouseDown, at: start, in: view))
  let end = CGPoint(x: start.x + 20, y: start.y + 30)
  view.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: view))
  view.mouseUp(with: try mouse(.leftMouseUp, at: end, in: view))
  #expect(view.pinnedDistances.first?.start == CGPoint(x: 120, y: 180))
  #expect(view.pinnedDistances.last == other)
  let moved = try #require(view.labelControls().first)
  let button = try #require(moved.close)
  let close = CGPoint(x: button.midX, y: button.midY)
  view.mouseDown(with: try mouse(.leftMouseDown, at: close, in: view))
  view.mouseUp(with: try mouse(.leftMouseUp, at: close, in: view))
  #expect(view.pinnedDistances == [other])
}

@Test @MainActor func measurementGuidesHaveDraggableLabelsAndCloseButtons() throws {
  let view = MeasurementView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), scale: 1,
    snapshot: nil, mode: .area)
  // Shift-H adds a horizontal guide through the current pointer.
  view.mouseMoved(with: try mouse(.mouseMoved, at: CGPoint(x: 300, y: 200), in: view))
  let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.shift],
    timestamp: 0, windowNumber: 0, context: nil, characters: "H", charactersIgnoringModifiers: "h",
    isARepeat: false, keyCode: 4))
  view.keyDown(with: key)
  let control = try #require(view.labelControls().first)
  let start = CGPoint(x: control.label.midX, y: control.label.midY)
  view.mouseDown(with: try mouse(.leftMouseDown, at: start, in: view))
  view.mouseDragged(with: try mouse(.leftMouseDragged, at: CGPoint(x: start.x, y: start.y + 40), in: view))
  view.mouseUp(with: try mouse(.leftMouseUp, at: start, in: view))
  let moved = try #require(view.labelControls().first)
  #expect(moved.text.contains("240"))
  #expect(view.selection == nil)
  let button = try #require(moved.close)
  let close = CGPoint(x: button.midX, y: button.midY)
  view.mouseDown(with: try mouse(.leftMouseDown, at: close, in: view))
  view.mouseUp(with: try mouse(.leftMouseUp, at: close, in: view))
  #expect(view.labelControls().isEmpty)
}

@Test func rulerExtensionsCanBeGrabbedAndCombinedDimensionsClearBothAxes() {
  var marker = DesignMarker(tool: .ruler, display: 0)
  marker.calipers = true
  #expect(marker.containsEditingPoint(CGPoint(x: 100, y: 160)))
  marker.calipers = false
  marker.square = true
  #expect(marker.containsEditingPoint(CGPoint(x: 200, y: 340)))
  let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
  for point in [CGPoint(x: 2, y: 2), CGPoint(x: 798, y: 598), CGPoint(x: 798, y: 2), CGPoint(x: 2, y: 598)] {
    let frame = FindDimensionsLabel.frame(at: point, size: CGSize(width: 160, height: 28), in: bounds)
    #expect(bounds.insetBy(dx: 8, dy: 8).contains(frame))
    #expect(frame.maxX <= point.x - 8 || frame.minX >= point.x + 8)
    #expect(frame.maxY <= point.y - 8 || frame.minY >= point.y + 8)
  }
}

@Test(arguments: [
  CGSize(width: 6, height: 100), CGSize(width: 100, height: 6), CGSize(width: 0.5, height: 0.5)
]) @MainActor
func resizingThinAreasKeepsTheOppositeCornerFixed(size: CGSize) throws {
  let view = MeasurementView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), scale: 2,
    snapshot: nil, mode: .area)
  let origin = CGPoint(x: 100, y: 100)
  let corner = CGPoint(x: origin.x + size.width, y: origin.y + size.height)
  let end = CGPoint(x: 250, y: 240)
  view.pinned = [CGRect(origin: origin, size: size)]
  let label = try #require(view.labelControls().first?.label)
  let center = CGPoint(x: label.midX, y: label.midY)
  view.mouseDown(with: try mouse(.leftMouseDown, at: center, in: view))
  view.mouseUp(with: try mouse(.leftMouseUp, at: center, in: view))
  view.mouseDown(with: try mouse(.leftMouseDown, at: corner, in: view))
  view.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: view))
  view.mouseUp(with: try mouse(.leftMouseUp, at: end, in: view))
  #expect(view.selection == CGRect(origin: origin, size: CGSize(width: 150, height: 140)))

  // Grabbing the handle off-center must not change the untouched axis.
  let grab = CGPoint(x: end.x - 3, y: end.y - 3)
  let drop = CGPoint(x: grab.x + 20, y: grab.y)
  #expect(view.interactionCursor(at: grab) === NSCursor.crosshair)
  #expect(view.interactionCursor(at: CGPoint(x: end.x + 4, y: 150)) == nil)
  view.mouseDown(with: try mouse(.leftMouseDown, at: grab, in: view))
  view.mouseDragged(with: try mouse(.leftMouseDragged, at: drop, in: view))
  view.mouseUp(with: try mouse(.leftMouseUp, at: drop, in: view))
  #expect(view.selection == CGRect(x: 100, y: 100, width: 170, height: 140))
}

@Test(arguments: [UInt16(51), 49, 6]) @MainActor
func changingSelectionDuringAreaDragEndsTheGesture(keyCode: UInt16) throws {
  let view = MeasurementView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), scale: 1,
    snapshot: nil, mode: .area)
  let saved = CGRect(x: 500, y: 300, width: 50, height: 50)
  let undo = keyCode == 6, pin = keyCode == 49
  if undo { view.pinned = [saved] }
  let start = CGPoint(x: 100, y: 100)
  let end = CGPoint(x: 300, y: 300)
  view.mouseDown(with: try mouse(.leftMouseDown, at: start, in: view))
  view.mouseDragged(with: try mouse(.leftMouseDragged, at: CGPoint(x: 200, y: 200), in: view))
  let character = undo ? "z" : pin ? " " : "\u{7f}"
  view.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: undo ? .command : [],
    timestamp: 0, windowNumber: 0, context: nil, characters: character, charactersIgnoringModifiers: character,
    isARepeat: false, keyCode: keyCode)))
  view.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: view))
  view.mouseUp(with: try mouse(.leftMouseUp, at: end, in: view))
  #expect(view.selection == (undo ? saved : nil))
  #expect(view.pinned == (pin ? [CGRect(x: 100, y: 100, width: 100, height: 100)] : []))
}

@Test @MainActor func deletingAPinnedDistanceDuringDragIgnoresFurtherMovement() throws {
  let view = MeasurementView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), scale: 1,
    snapshot: nil, mode: .findDimensions)
  view.pinnedDistances = [DimensionSpan(start: CGPoint(x: 100, y: 150), end: CGPoint(x: 300, y: 150))]
  let start = CGPoint(x: 120, y: 150)
  let end = CGPoint(x: 160, y: 190)
  view.mouseDown(with: try mouse(.leftMouseDown, at: start, in: view))
  view.mouseDragged(with: try mouse(.leftMouseDragged, at: CGPoint(x: 140, y: 170), in: view))
  #expect(view.pinnedDistances.first?.start == CGPoint(x: 120, y: 170))
  view.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
    timestamp: 0, windowNumber: 0, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}",
    isARepeat: false, keyCode: 51)))
  view.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: view))
  view.mouseUp(with: try mouse(.leftMouseUp, at: end, in: view))
  #expect(view.pinnedDistances.isEmpty)
}

extension OverlayStartupTests {
  @Test func emptyDragsCannotRestoreAZeroSizeAreaAfterSnapping() async throws {
    let previous = UserDefaults.standard.object(forKey: PreferenceKey.snapDrawnAreas)
    MeasurementPreferences.snapDrawnAreas = true
    defer { UserDefaults.standard.set(previous, forKey: PreferenceKey.snapDrawnAreas) }
    let view = MeasurementView(frame: CGRect(x: 0, y: 0, width: 200, height: 200), scale: 1,
      snapshot: try testSnapshot(), mode: .findDimensions)
    let start = CGPoint(x: 10, y: 20)
    let end = CGPoint(x: 180, y: 20)
    view.mouseDown(with: try mouse(.leftMouseDown, at: start, in: view))
    view.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: view))
    view.mouseUp(with: try mouse(.leftMouseUp, at: end, in: view))
    #expect(!view.areaDetection.isPending)
    _ = await view.areaDetection.completionForCurrent().value
    #expect(view.selection == nil)
  }
}

@Test @MainActor func grabbedMeasurementKeepsOtherSelectionsAndResizeHandlesWork() throws {
  let view = MeasurementView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), scale: 1,
    snapshot: nil, mode: .area)
  let first = CGRect(x: 100, y: 100, width: 100, height: 100)
  let second = CGRect(x: 400, y: 300, width: 100, height: 100)
  view.pinned = [first, second]
  func clickLabel(_ target: MeasurementView.ControlTarget) throws {
    let control = try #require(view.labelControls().first { $0.target == target })
    let point = CGPoint(x: control.label.midX, y: control.label.midY)
    view.mouseDown(with: try mouse(.leftMouseDown, at: point, in: view))
    view.mouseUp(with: try mouse(.leftMouseUp, at: point, in: view))
  }
  try clickLabel(.area(0))
  #expect(view.selection == first)
  try clickLabel(.area(0))
  #expect(view.selection == second)
  #expect(view.pinned == [first])
  let corner = CGPoint(x: second.maxX, y: second.maxY)
  #expect(view.interactionCursor(at: corner) === NSCursor.crosshair)
  view.mouseDown(with: try mouse(.leftMouseDown, at: corner, in: view))
  let resized = CGPoint(x: corner.x + 40, y: corner.y + 30)
  view.mouseDragged(with: try mouse(.leftMouseDragged, at: resized, in: view))
  view.mouseUp(with: try mouse(.leftMouseUp, at: resized, in: view))
  #expect(view.selection == CGRect(x: 400, y: 300, width: 140, height: 130))
  #expect(view.pinned == [first])
}

@Test @MainActor func heldDimensionsCanMoveByTheirLabelWithoutCloseControl() throws {
  let context = try #require(CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8,
    bytesPerRow: 1600, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
  context.setFillColor(NSColor.white.cgColor)
  context.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
  context.setFillColor(NSColor.black.cgColor)
  context.fill(CGRect(x: 100, y: 100, width: 100, height: 100))
  let image = try #require(context.makeImage())
  let snapshot = ScreenSnapshot(image: image, pixels: try #require(PixelBuffer(image: image)), scaleX: 1, scaleY: 1)
  let view = MeasurementView(frame: CGRect(x: 0, y: 0, width: 400, height: 400), scale: 1,
    snapshot: snapshot, mode: .findDimensions)
  let point = CGPoint(x: 150, y: 250)
  view.mouseDown(with: try mouse(.leftMouseDown, at: point, in: view))
  view.mouseUp(with: try mouse(.leftMouseUp, at: point, in: view))
  let original = try #require(view.heldDimensions)
  let control = try #require(view.labelControls().first { $0.target == .held })
  let start = CGPoint(x: control.label.midX, y: control.label.midY)
  view.mouseDown(with: try mouse(.leftMouseDown, at: start, in: view))
  let end = CGPoint(x: start.x + 10, y: start.y + 20)
  view.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: view))
  view.mouseUp(with: try mouse(.leftMouseUp, at: end, in: view))
  #expect(view.heldDimensions?.rect == original.rect.offsetBy(dx: 10, dy: 20))
  let moved = try #require(view.labelControls().first { $0.target == .held })
  #expect(moved.close == nil)
  #expect(moved.group == moved.label)
  #expect(view.selection == nil)
}

@Test @MainActor func rulerControlPlacementClearsCalipersAndSquareExtensions() throws {
  let screen = try #require(NSScreen.main)
  let name = "Schnaps.ExtendedRulerControls.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let state = DesignTools(defaults: defaults)
  state.editing = true
  state.visible = true
  let canvas = DesignCanvas(frame: CGRect(x: 0, y: 0, width: 800, height: 600), screen: screen, state: state)
  var marker = DesignMarker(tool: .ruler, display: DesignTools.displayID(screen))
  marker.x = 300; marker.y = 250
  marker.calipers = true
  marker.square = true
  for angle in [0.0, 45, 90, 180, 270] {
    marker.angle = angle
    state.markers = [marker]
    let label = try #require(canvas.markerLabelRect(for: marker))
    let close = try #require(canvas.removeButtonRect(for: marker))
    let group = label.union(close)
    #expect(canvas.bounds.contains(group))
    // Check the actual rendered segments, including both calipers and the square.
    let start = CGPoint(x: marker.x, y: marker.y)
    let corner = DesignGeometry.endpoint(origin: start, length: marker.height, degrees: angle + 90)
    let far = DesignGeometry.endpoint(origin: corner, length: marker.width, degrees: angle)
    var segments = [(start, marker.end), (start, corner), (corner, far)]
    for endpoint in [start, marker.end] {
      segments.append((DesignGeometry.endpoint(origin: endpoint, length: 70, degrees: angle + 90),
        DesignGeometry.endpoint(origin: endpoint, length: 70, degrees: angle - 90)))
    }
    for (a, b) in segments {
      for step in 0...100 {
        let point = CGPoint(x: a.x + (b.x - a.x) * Double(step) / 100,
          y: a.y + (b.y - a.y) * Double(step) / 100)
        #expect(!group.insetBy(dx: -3, dy: -3).contains(point))
      }
    }
  }
}

@Test(arguments: [DesignTool.loupe, .crosshair]) @MainActor
func frozenFloatingToolsOnlyInterceptTheirOwningDisplay(tool: DesignTool) throws {
  let screen = try #require(NSScreen.main)
  let name = "Schnaps.FloatingDisplayInput.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let state = DesignTools(defaults: defaults)
  state.editing = true
  state.loupe = tool == .loupe
  state.crosshair = tool == .crosshair
  let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
  let canvas = DesignCanvas(frame: bounds, screen: screen, state: state)
  let offscreen = CGPoint(x: screen.frame.minX + 1000, y: screen.frame.maxY - 200)
  if tool == .loupe { state.frozenLoupe = offscreen } else { state.frozenCrosshair = offscreen }
  // An offscreen loupe would be clamped to the right edge; a crosshair would pass y=200.
  let point = tool == .loupe ? CGPoint(x: 740, y: 250) : CGPoint(x: 100, y: 200)
  #expect(canvas.cursor(at: point) == nil)
}

@Test @MainActor func loupeStatsShowLiveColorAndMagnificationWithoutEditing() throws {
  let screen = try #require(NSScreen.main)
  let name = "Schnaps.LoupeStats.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let state = DesignTools(defaults: defaults)
  state.loupe = true
  state.zoom = 12
  state.frozenLoupe = CGPoint(x: screen.frame.minX + 1, y: screen.frame.maxY - 1)
  let canvas = DesignCanvas(frame: CGRect(origin: .zero, size: screen.frame.size), screen: screen, state: state)
  let context = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8,
    bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
  context.setFillColor(NSColor.red.cgColor)
  context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
  let image = try #require(context.makeImage())
  let snapshot = ScreenSnapshot(image: image, pixels: try #require(PixelBuffer(image: image)), scaleX: 1, scaleY: 1)
  canvas.snapshot = { snapshot }
  #expect(!state.editing)
  #expect(canvas.floatingText(.loupe).contains("12.0×"))
  #expect(canvas.floatingText(.loupe).contains("#FF0000"))
  let label = canvas.floatingLabelRect(.loupe)
  #expect(canvas.cursor(at: CGPoint(x: label.midX, y: label.midY)) === NSCursor.openHand)
  state.zoom = 16
  #expect(canvas.floatingText(.loupe).contains("16.0×"))
}

@Test @MainActor func keyboardEditsRespectMarkerVisibilityLocksAndPendingDrags() throws {
  let screen = try #require(NSScreen.main)
  let name = "Schnaps.MarkerKeyboard.Tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let state = DesignTools(defaults: defaults)
  let canvas = DesignCanvas(frame: CGRect(x: 0, y: 0, width: 800, height: 600), screen: screen, state: state)
  let panel = NSPanel(contentRect: canvas.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
  panel.isReleasedWhenClosed = false
  panel.contentView = canvas
  defer { panel.close() }
  func key(_ keyCode: UInt16, _ text: String, flags: NSEvent.ModifierFlags = []) throws {
    canvas.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
      modifierFlags: flags, timestamp: 0, windowNumber: panel.windowNumber, context: nil,
      characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: keyCode)))
  }
  let display = DesignTools.displayID(screen)
  var hidden = DesignMarker(tool: .frames, display: display)
  hidden.isVisible = false
  var locked = DesignMarker(tool: .ruler, display: display)
  locked.locked = true
  let ruler = DesignMarker(tool: .ruler, display: display)
  let original = [hidden, locked, ruler]
  state.markers = original
  state.visible = true
  state.editing = true
  state.selectMarker(locked.id)
  try key(124, "\u{f703}", flags: .option)
  try key(51, "\u{7f}")
  try key(3, "f")
  #expect(state.selectedID == locked.id)
  state.selectMarker(hidden.id)
  try key(51, "\u{7f}")
  #expect(state.markers == original)

  // Both rulers exist, so Option-drag must leave the original alone.
  let start = CGPoint(x: 240, y: 100)
  let end = CGPoint(x: 270, y: 130)
  canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, in: canvas, modifiers: .option))
  canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: canvas, modifiers: .option))
  canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, in: canvas))
  #expect(state.markers == original)

  canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, in: canvas))
  #expect(canvas.isDragging)
  try key(51, "\u{7f}")
  canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: canvas))
  canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, in: canvas))
  #expect(state.markers == [hidden, locked])
  #expect(DesignTools(defaults: defaults).markers == [hidden, locked])
}
