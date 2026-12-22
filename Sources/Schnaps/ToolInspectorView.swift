import AppKit
import MeasurementCore
import SettingsUI
import SwiftUI

struct ToolInspectorView: View {
  private enum Pane { case tool, workspace }
  @State private var pane = Pane.tool
  @ObservedObject var tools = DesignTools.shared
  @State private var preset = ScreenTemplate.standardPhone.name
  @State private var breakpoint = 960.0
  private func field(_ title: String, _ key: WritableKeyPath<DesignMarker, Double>) -> some View {
    LabeledContent(title) {
      TextField(title, value: Binding(
        get: { tools.selected?[keyPath: key] ?? 0 },
        set: { value in tools.update { $0[keyPath: key] = value } }),
        format: .number.grouping(.never))
        .labelsHidden()
        .multilineTextAlignment(.trailing)
        .monospacedDigit()
        .frame(width: 82)
    }
  }
  private func toggle(_ title: String, _ key: WritableKeyPath<DesignMarker, Bool>) -> some View {
    Toggle(
      title,
      isOn: Binding(
        get: { tools.selected?[keyPath: key] ?? false },
        set: { value in tools.update { $0[keyPath: key] = value } }))
  }
  var body: some View {
    VStack(spacing: 0) {
      Picker("Inspector pane", selection: $pane) {
        Text("Tool").tag(Pane.tool)
        Text("Workspace").tag(Pane.workspace)
      }
      .labelsHidden()
      .pickerStyle(.segmented)
      .padding(.horizontal, 20)
      .padding(.vertical, 12)

      Divider()
      SettingsForm {
        if let error = tools.error {
          Section {
            HStack {
              Text(error).foregroundStyle(.red)
              Spacer()
              Button("Dismiss") { tools.error = nil }
            }
          }
        }
        switch pane {
        case .tool: toolControls
        case .workspace: workspace
        }
      }
      .id(pane)
    }
    .background(Color(nsColor: .windowBackgroundColor))
  }

  @ViewBuilder private var toolControls: some View {
    Section {
      SettingsPicker("Tool", selection: Binding(get: { tools.tool }, set: { tools.selectTool($0) })) {
        ForEach(DesignTool.allCases) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
      }
      if tools.tool != .loupe && tools.tool != .crosshair {
        Button {
          tools.show?(tools.tool)
        } label: {
          Label("Add Marker", systemImage: "plus")
        }
      }
    }
    if tools.tool == .loupe {
      loupe
    } else if tools.tool == .crosshair {
      crosshair
    } else {
      markerSettings
    }
  }

  @ViewBuilder private var workspace: some View {
    Section("Visibility") {
      Toggle("Show design markers", isOn: $tools.visible)
      Toggle("Edit on screen", isOn: $tools.editing).disabled(!tools.isActive)
      Button("Hide All", action: tools.hide)
    }
    Section("Layouts") {
      HStack {
        Button("Save Layout…", action: tools.exportLayout)
        Button("Load Layout…", action: tools.importLayout)
      }
    }
    Section("Previews") {
      previewLink("Image & Window Preview", action: ImagePreview.shared.show)
      previewLink("Responsive Web Preview", action: BrowserPreview.shared.show)
    }
    Section("Remove markers") {
      Button("Remove All Rulers & Guides", role: .destructive) {
        tools.removeAllMarkers(rulersAndGuidesOnly: true)
      }
      .disabled(!tools.markers.contains { $0.tool == .ruler || $0.tool == .guides })
      Button("Remove All Markers", role: .destructive) { tools.removeAllMarkers() }
        .disabled(tools.markers.isEmpty)
    }
  }

  private func previewLink(_ title: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack {
        Text(title)
        Spacer()
        Image(systemName: "arrow.up.right").accessibilityHidden(true)
      }
    }
    .buttonStyle(.link)
  }

  @ViewBuilder private var markerSettings: some View {
    Section {
      if tools.markers.isEmpty {
        ContentUnavailableView("No markers", systemImage: "ruler",
          description: Text("Add a marker to adjust its position, size, and style."))
      } else {
        SettingsPicker("Selected marker", selection: Binding(
          get: { tools.selectedID }, set: { tools.selectMarker($0) }
        )) {
          Text("None").tag(UUID?.none)
          ForEach(Array(tools.markers.enumerated()), id: \.element.id) { index, marker in
            Text("\(index + 1). \(marker.tool.rawValue)").tag(Optional(marker.id))
          }
        }
      }
      if tools.selected != nil {
        HStack {
          Button("Duplicate", action: tools.duplicate)
          Button("Remove", role: .destructive, action: tools.remove)
        }
      }
    } header: {
      Text("Markers")
    } footer: {
      if tools.selected != nil {
        Text("Drag a marker or its label to move it. Control snaps to edges. Press Delete to remove the marker, Control-W to close it, or Escape to dismiss the last tool shown.")
      }
    }
    if let marker = tools.selected {
      Section("Position") {
        SettingsPicker(
          "Display",
          selection: Binding(
            get: { marker.display }, set: { id in tools.update { $0.display = id } })
        ) {
          ForEach(NSScreen.screens, id: \.self) { screen in
            Text(screen.localizedName).tag(DesignTools.displayID(screen))
          }
        }
        field("X (pt)", \.x)
        field("Y (pt)", \.y)
        Toggle("Show marker", isOn: $tools.selectedMarkerIsShown)
        toggle("Lock position", \.locked)
        Toggle("Move matching markers together", isOn: $tools.linked)
      }
      if marker.tool == .ruler {
        Section {
          field("Length (pt)", \.width)
          field("Angle (°)", \.angle)
          field("Scale", \.scale)
          toggle("Calipers", \.calipers)
          toggle("Square extension", \.square)
          field("Extension length (pt)", \.height)
          toggle("Fraction and golden ratio marks", \.marks)
          Toggle("Synchronize lengths", isOn: $tools.synchronizeLength)
          Toggle("Synchronize angles", isOn: $tools.synchronizeAngle)
          Button("Rotate 90°") { tools.update { $0.angle += 90 } }
        } header: {
          Text("Ruler")
        } footer: {
          Text("Drag the round end handle to rotate. Hold Shift to snap to 45°.")
        }
      } else if marker.tool == .guides {
        Section("Guide") { toggle("Vertical", \.vertical) }
      } else {
        Section("Size") {
          field("Width (pt)", \.width)
          field("Height (pt)", \.height)
          field("Aspect ratio (0 = free)", \.aspectRatio)
          HStack {
            Button("Portrait / Landscape", action: tools.swapOrientation)
            Button("Center on Display") {
              if let screen = NSScreen.screens.first(where: {
                DesignTools.displayID($0) == marker.display
              }) {
                tools.update {
                  $0.x = (screen.frame.width - $0.width) / 2
                  $0.y = (screen.frame.height - $0.height) / 2
                }
              }
            }
          }
        }
        if marker.tool == .screens { screens }
        if marker.tool == .overlay { overlay }
        Section("Grid") {
          Stepper(
            "Columns: \(marker.columns)",
            value: Binding(get: { marker.columns }, set: { v in tools.update { $0.columns = v } }),
            in: 1...64)
          Stepper(
            "Rows: \(marker.rows)",
            value: Binding(get: { marker.rows }, set: { v in tools.update { $0.rows = v } }),
            in: 1...64)
          field("Margin (pt)", \.margin)
          field("Gutter (pt)", \.gutter)
          field("Baseline spacing (pt)", \.spacing)
          toggle("Center alignment marks", \.marks)
          Text(
            "Column width: \(DesignGeometry.columnWidth(width:marker.width,columns:marker.columns,margin:marker.margin,gutter:marker.gutter),format:.number.precision(.fractionLength(1))) pt"
          ).foregroundStyle(.secondary)
        }
        Section("Capture") {
          HStack {
            Button("Copy Screenshot") { tools.capture?(true) }
            Button("Save Screenshot") { tools.capture?(false) }
          }
        }
      }
      Section("Style") {
        LabeledContent("Opacity") {
          SliderValueInput(title: "Opacity",
            value: Binding(get: { marker.opacity * 100 }, set: { v in tools.update { $0.opacity = v / 100 } }),
            range: 5...100, unit: "%")
        }
        ColorPicker(
          "Marker color",
          selection: Binding(
            get: { Color(nsColor: NSColor(schnapsHex: marker.color) ?? .systemBlue) },
            set: { color in
              guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
              let hex = String(
                format: "%02X%02X%02XFF", Int((rgb.redComponent * 255).rounded()),
                Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
              tools.update { $0.color = hex }
            }), supportsOpacity: false)
      }
    }
  }
  private var screens: some View {
    Section("Screen template") {
      SettingsPicker("Device", selection: $preset) {
        ForEach(ScreenTemplate.presets) { Text($0.name).tag($0.name) }
      }
      Button("Apply Template") {
        if let device = ScreenTemplate.presets.first(where: { $0.name == preset }) {
          tools.update { $0.applyScreenTemplate(device) }
        }
      }
      toggle("Title and action safe areas", \.safeAreas)
      field("Top inset (pt)", \.topInset)
      field("Bottom inset (pt)", \.bottomInset)
      field("Left inset (pt)", \.leftInset)
      field("Right inset (pt)", \.rightInset)
      field("Keyboard height (pt)", \.keyboardHeight)
      Toggle("Simulate 1× display", isOn: $tools.retinaPreview)
      SettingsPicker("Vision preview", selection: $tools.vision) {
        ForEach(VisionSimulation.allCases) { Text($0.rawValue).tag($0) }
      }
    }
  }
  @ViewBuilder private var overlay: some View {
    Section("Window") {
      Button("Refresh Windows", action: tools.refreshWindows)
      SettingsPicker(
        "Follow window",
        selection: Binding(
          get: { tools.selected?.attachedWindow },
          set: { value in tools.update { $0.attachedWindow = value } })
      ) {
        Text("Independent").tag(UInt32?.none)
        ForEach(tools.availableWindows) { Text($0.title).tag(Optional($0.id)) }
      }
      Button("Open Responsive Preview…") { BrowserPreview.shared.show() }
    }
    Section("Mockup") {
      HStack {
        Button("Choose Image…") { tools.chooseImage() }
        Button("Paste Image") { tools.chooseImage(clipboard: true) }
      }
      Button("Remove Image") { tools.update { $0.imageName = nil } }
      SettingsPicker("Breakpoint", selection: $breakpoint) {
        ForEach([320.0, 375, 393, 768, 960, 1024, 1280, 1440], id: \.self) {
          Text("\(Int($0)) pt").tag($0)
        }
      }
      Button("Apply Breakpoint") {
        if tools.selected?.attachedWindow != nil {
          tools.resizeAttachedWindow(width: breakpoint)
        } else {
          tools.update { $0.width = breakpoint }
        }
      }
      Button("Next Breakpoint") {
        let sizes = [320.0, 375, 393, 768, 960, 1024, 1280, 1440]
        breakpoint = sizes.first(where: { $0 > breakpoint }) ?? sizes[0]
        if tools.selected?.attachedWindow != nil {
          tools.resizeAttachedWindow(width: breakpoint)
        } else {
          tools.update { $0.width = breakpoint }
        }
      }
    }
  }
  private var crosshair: some View {
    Section {
      Toggle(
        "Crosshair", isOn: Binding(get: { tools.crosshair }, set: { _ in tools.show?(.crosshair) }))
      LabeledContent("Line width") {
        SliderValueInput(title: "Line width", value: $tools.lineWidth, range: 0.5...8, unit: "pt")
      }
      Button("Reset Origin") { tools.relativeOrigin = nil }
      Button("Follow Pointer") { tools.frozenCrosshair = nil }
        .disabled(tools.frozenCrosshair == nil)
    } header: {
      Text("Coordinates")
    } footer: {
      Text(
        "Press Space to pin the crosshair or resume following the pointer. Drag the pinned label to move it. While editing, click to set a relative origin. O sets the origin at the pointer; R resets it. Coordinates use the top-left of each display."
      )
    }
  }
  private var loupe: some View {
    Group {
      Section {
        Toggle("Loupe", isOn: Binding(get: { tools.loupe }, set: { _ in tools.show?(.loupe) }))
        LabeledContent("Magnification") {
          SliderValueInput(title: "Magnification", value: $tools.zoom, range: 2...32, unit: "×")
        }
        Toggle("Pixel grid", isOn: $tools.pixelGrid)
      } header: {
        Text("Loupe")
      } footer: {
        Text("Drag the label to pin and move the loupe. Arrow keys move one pixel, or ten with Shift. Space pins or resumes following the pointer. C copies the color and Shift-C saves a swatch.")
      }
      Section("Color sample") {
        SettingsPicker("Color format", selection: $tools.colorFormat) {
          ForEach(
            ["Hex", "Short hex", "RGB", "HSL", "HSB", "Lab", "Swift", "SwiftUI", "UIColor"],
            id: \.self
          ) { Text($0).tag($0) }
        }
        LabeledContent("Sample", value: tools.colorValue).textSelection(.enabled)
        SettingsPicker("Reference color format", selection: $tools.referenceFormat) {
          ForEach(["Hex", "RGB", "HSL", "HSB", "Lab"], id: \.self) { Text($0).tag($0) }
        }
        LabeledContent("Reference value", value: tools.referenceColor).textSelection(.enabled)
        HStack {
          Button("Copy Color", action: tools.copyColor)
          Button("Save Swatch", action: tools.saveColor)
        }
        Button("Set Contrast Reference") { tools.contrastSample = tools.colorSample }
        LabeledContent("Contrast ratio", value: tools.contrast)
        SettingsPicker("Vision preview", selection: $tools.vision) {
          ForEach(VisionSimulation.allCases) { Text($0.rawValue).tag($0) }
        }
      }
      Section("Palette") {
        ForEach(tools.swatches, id: \.self) { hex in
          LabeledContent {
            Button(hex) {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(hex, forType: .string)
            }
          } label: {
            Color(nsColor: NSColor(schnapsHex: hex + "FF") ?? .clear).frame(width: 24, height: 16)
              .accessibilityLabel(hex)
          }
        }
        HStack {
          Button("Import Palette…", action: tools.importPalette)
          Menu("Export Palette…") {
            Button("JSON…") { tools.exportPalette(aco: false) }
            Button("ACO…") { tools.exportPalette(aco: true) }
          }.fixedSize()
          Button("Clear…", action: tools.clearPalette)
        }

      }
    }
  }
}
