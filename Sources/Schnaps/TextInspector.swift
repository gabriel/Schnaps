import AppKit
import CoreText
import MeasurementCore
import SettingsUI
import SwiftUI

struct UnicodeMatch: Sendable {
  let value: UInt32
  let name: String
  var fontName: String? = nil
  var character: String { Unicode.Scalar(value).map(String.init) ?? "" }
  var code: String { String(format: "U+%04X", value) }

  static func search(_ value: String, fontName: String) -> [UnicodeMatch] {
    let normalized = value.lowercased()
    let awesome = fontName == "FontAwesome" || normalized.hasPrefix("fa-")
    func codePoint(_ token: String) -> UInt32? {
      let digits = token.hasPrefix("u+") ? token.dropFirst(2) : token[...]
      guard !digits.isEmpty, digits.allSatisfy(\.isHexDigit) else { return nil }
      return UInt32(digits, radix: 16)
    }
    let range = normalized.components(separatedBy: "..")
    if range.count > 1 {
      guard range.count == 2, let first = codePoint(range[0]), let last = codePoint(range[1]),
        first <= last, last <= 0x10ffff else { return [] }
      return Array(
        (first...last).lazy.compactMap { code in
          Unicode.Scalar(code).map {
            UnicodeMatch(value: code, name: $0.properties.name ?? "Unnamed")
          }
        }.prefix(200))
    }
    if normalized.hasPrefix("u+") {
      guard let code = codePoint(normalized), let scalar = Unicode.Scalar(code) else { return [] }
      return [UnicodeMatch(value: code, name: scalar.properties.name ?? "Unnamed")]
    }
    if awesome {
      let text = normalized.hasPrefix("fa-") ? String(normalized.dropFirst(3)) : normalized
      let terms = text.split(whereSeparator: { $0 == " " || $0 == "-" })
      var seen = Set<UInt32>()
      let icons = FontAwesomeNames.values.sorted { $0.key < $1.key }.filter { pair in
        terms.allSatisfy { pair.key.contains($0) }
      }.compactMap { pair -> UnicodeMatch? in
        guard seen.insert(pair.value).inserted else { return nil }
        return UnicodeMatch(value: pair.value, name: "fa-" + pair.key, fontName: "FontAwesome")
      }
      return Array(icons.prefix(200))
    }
    if value.count == 1 {
      return value.unicodeScalars.map {
        UnicodeMatch(value: $0.value, name: $0.properties.name ?? "Unnamed")
      }
    }
    guard value.count >= 2 else { return [] }
    let words = value.uppercased().split(separator: " ")
    var result: [UnicodeMatch] = []
    for code in UInt32(0)...0x10ffff {
      if Task.isCancelled { break }
      guard let scalar = Unicode.Scalar(code), let name = scalar.properties.name,
        words.allSatisfy({ name.contains($0) })
      else { continue }
      result.append(UnicodeMatch(value: code, name: name))
      if result.count >= 200 { break }
    }
    return result
  }
}

enum CharacterPalette {
  static func add(_ input: String, font: String, favorites: inout [String], fonts: inout [String: String]) {
    var saved = Set(favorites)
    fonts = fonts.filter { saved.contains($0.key) }
    for character in input {
      let value = String(character)
      if !saved.contains(value) {
        guard favorites.count < 200 else { continue }
        favorites.append(value)
        saved.insert(value)
      }
      fonts[value] = font
    }
  }
}

@MainActor
final class TextInspectorSession: ObservableObject {
  static let shared = TextInspectorSession()
  @Published var input = "" {
    didSet {
      // Canonically equivalent strings can still produce different byte conversions.
      if (generatedOutput || error != nil) && !input.utf8.elementsEqual(oldValue.utf8) {
        invalidateConversion()
      }
    }
  }
  @Published var output = "" { didSet { generatedOutput = false } }
  @Published var format = TextEncodingFormat.html {
    didSet { if format != oldValue { invalidateConversion() } }
  }
  @Published var query = "" { didSet { updateSearch() } }
  @Published var fontName = "Helvetica Neue" {
    didSet { if fontName != oldValue && !query.isEmpty { updateSearch() } }
  }
  @Published private(set) var matches: [UnicodeMatch] = []
  @Published private(set) var searching = false
  private var searchTask: Task<Void, Never>?
  private var generatedOutput = false
  @Published var fontSize = 32.0
  @Published private(set) var error: String?
  @Published private(set) var fileError: String?
  @Published private(set) var favorites: [String]
  @Published private(set) var favoriteFonts: [String: String]
  private let defaults: UserDefaults
  private let dialogs: FileDialogs
  private let pasteboard: NSPasteboard

  init(defaults: UserDefaults = .standard, dialogs: FileDialogs = FileDialogs(),
       pasteboard: NSPasteboard = .general) {
    self.defaults = defaults
    self.dialogs = dialogs
    self.pasteboard = pasteboard
    favorites = defaults.stringArray(forKey: "characterPalette") ?? []
    favoriteFonts = defaults.dictionary(forKey: "characterPaletteFonts") as? [String: String] ?? [:]
  }

  private func invalidateConversion() {
    // The result editor can also contain the user's own text.
    if generatedOutput { output = "" }
    if error != nil { error = nil }
  }

  private func setResult(_ text: String) {
    output = text
    generatedOutput = true
    error = nil
  }

  func encode() {
    setResult(TextCodec.encode(input, as: format))
  }

  func decode() {
    do {
      setResult(try TextCodec.decode(input, from: format))
    } catch {
      output = ""
      self.error = error.localizedDescription
    }
  }

  func repair() {
    if let repaired = TextCodec.repairMojibake(input) {
      setResult(repaired)
    } else {
      output = ""
      error = "No Windows-1252 / UTF-8 mismatch found."
    }
  }

  func copyResult() {
    guard !output.isEmpty else { return }
    pasteboard.clearContents()
    pasteboard.setString(output, forType: .string)
  }

  func openTextFile() {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = false
    guard let url = dialogs.choose(panel) else { return }
    do {
      let data = try FileDialogs.readSmallFile(url)
      guard let text = String(validating: data, as: UTF8.self) else {
        throw TextCodecError.invalid("Choose a UTF-8 text file up to 1 MB.")
      }
      input = text
      fileError = nil
    } catch { fileError = error.localizedDescription }
  }

  func insert(_ character: String, font: String?) {
    input += character
    if let font { fontName = font }
  }

  private func updateSearch() {
    searchTask?.cancel()
    let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
    matches = []
    searching = !value.isEmpty
    guard searching else { return }
    // Take a snapshot at edit time so a fast sequence of keystrokes cannot
    // leave a button for an earlier query in the list.
    let font = fontName
    searchTask = Task { [weak self] in
      guard !Task.isCancelled else { return }
      let worker = Task.detached(priority: .userInitiated) {
        UnicodeMatch.search(value, fontName: font)
      }
      let result = await withTaskCancellationHandler(
        operation: { await worker.value }, onCancel: { worker.cancel() })
      guard !Task.isCancelled, let self else { return }
      matches = result
      searching = false
    }
  }

  func composeNFC() { input = input.precomposedStringWithCanonicalMapping }
  func decomposeNFD() { input = input.decomposedStringWithCanonicalMapping }
  func composeNFKC() { input = input.precomposedStringWithCompatibilityMapping }

  func saveCharacters() {
    CharacterPalette.add(input, font: fontName, favorites: &favorites, fonts: &favoriteFonts)
    persistCharacters()
  }

  func removeCharacter(_ value: String) {
    favorites.removeAll { $0 == value }
    favoriteFonts.removeValue(forKey: value)
    persistCharacters()
  }

  private func persistCharacters() {
    defaults.set(favorites, forKey: "characterPalette")
    defaults.set(favoriteFonts, forKey: "characterPaletteFonts")
  }
}

enum TextPane: String, CaseIterable {
  case convert = "Convert"
  case unicode = "Unicode"
  case characters = "Characters"
  case glyphs = "Glyphs"
  case palette = "Palette"

  var symbol: String {
    switch self {
    case .convert: "arrow.left.arrow.right"
    case .unicode: "magnifyingglass"
    case .characters: "text.magnifyingglass"
    case .glyphs: "textformat.size"
    case .palette: "star"
    }
  }
}

struct TextInspectorView: View {
  @State private var pane: TextPane? = .convert
  @ObservedObject private var session: TextInspectorSession

  init(session: TextInspectorSession = .shared, pane: TextPane = .convert) {
    self.session = session
    _pane = State(initialValue: pane)
  }

  @State private var foreground = Color.primary
  @State private var background = Color(nsColor: .textBackgroundColor)
  private var font: NSFont {
    NSFontManager.shared.font(
      withFamily: session.fontName, traits: [], weight: 5, size: max(6, min(300, session.fontSize)))
      ?? .systemFont(ofSize: max(6, min(300, session.fontSize)))
  }
  var body: some View {
    SettingsSplitView(selection: $pane, sidebarWidth: (180, 195, 220), sidebarBackground: .clear) {
      ForEach(TextPane.allCases, id: \.self) { pane in
        SettingsSidebarRow(LocalizedStringKey(pane.rawValue), systemImage: pane.symbol, value: pane)
          .lineLimit(1)
          .minimumScaleFactor(0.85)
          .help(pane.rawValue)
      }
    } detail: {
      ScrollViewReader { scroll in
        SettingsForm {
          Section {
            editor($session.input, label: "Input text")
            if let fileError = session.fileError { Text(fileError).foregroundStyle(.red) }
          } header: {
            HStack {
              Text("Input text")
              Spacer()
              Button(action: session.openTextFile) {
                Label("Open File…", systemImage: "folder")
              }
              .buttonStyle(.link)
              .font(.body)
            }
            .id("inputHeading")
          }
          switch pane ?? .convert {
          case .convert: conversion
          case .unicode: unicodeSearch
          case .characters: characters
          case .glyphs: glyphs
          case .palette: palette
          }
        }
        .onChange(of: pane) { scroll.scrollTo("inputHeading", anchor: .top) }
      }
      .navigationTitle((pane ?? .convert).rawValue)
    }
    .frame(minWidth: 650, minHeight: 400)
  }

  private func editor(_ text: Binding<String>, label: String) -> some View {
    TextEditor(text: text)
      .font(.system(.body, design: .monospaced))
      .scrollContentBackground(.hidden)
      .frame(height: 96)
      .padding(4)
      .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 5))
      .accessibilityLabel(label)
  }

  @ViewBuilder private var conversion: some View {
    Section("Conversion") {
      SettingsPicker("Format", selection: $session.format) {
        ForEach(TextEncodingFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }
      HStack {
        Button("Encode", action: session.encode)
        Button("Decode", action: session.decode)
        Spacer()
        Button("Repair UTF-8", action: session.repair)
      }
      if let error = session.error { Text(error).foregroundStyle(.red) }
    }
    Section("Result") {
      editor($session.output, label: "Converted text")
      HStack {
        Button("Copy Result", action: session.copyResult)
        Button("Use Result") { session.input = session.output }
      }
      .disabled(session.output.isEmpty)
    }
  }

  private var unicodeSearch: some View {
    Section("Unicode search") {
      TextField("Search name, character, or U+code", text: $session.query)
      if session.searching {
        ProgressView().controlSize(.small).accessibilityLabel("Searching Unicode")
      } else if !session.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && session.matches.isEmpty {
        Text("No matching characters").foregroundStyle(.secondary)
      }
      ForEach(Array(session.matches.prefix(60).enumerated()), id: \.offset) { _, match in
        LabeledContent {
          Button(match.name) {
            session.insert(match.character, font: match.fontName)
          }.lineLimit(2)
        } label: {
          HStack {
            Text(match.character).font(.custom(match.fontName ?? session.fontName, size: 18))
            Text(match.code).monospaced()
          }
        }
      }
    }
  }

  @ViewBuilder private var characters: some View {
    Section("Normalization") {
      ViewThatFits(in: .horizontal) {
        HStack { normalizationActions }
        VStack(alignment: .leading) { normalizationActions }
      }
      .disabled(session.input.isEmpty)
    }
    Section("Characters in text") {
      if session.input.isEmpty {
        Text("Enter text to inspect its characters.").foregroundStyle(.secondary)
      }
      ForEach(Array(session.input.unicodeScalars.prefix(100).enumerated()), id: \.offset) {
        _, scalar in
        VStack(alignment: .leading, spacing: 3) {
          Text(
            "\(String(scalar))   \(String(format:"U+%04X",scalar.value))   \(scalar.properties.name ?? "Unnamed")"
          ).textSelection(.enabled)
          Text(
            "\(String(describing:scalar.properties.generalCategory)) · UTF-8 \(TextCodec.encode(String(scalar),as:.bytes)) · UTF-16 \(String(scalar).utf16.map{String(format:"%04X",$0)}.joined(separator:" "))"
          ).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
        }
      }
    }
  }

  @ViewBuilder private var normalizationActions: some View {
    Button("Compose NFC", action: session.composeNFC)
    Button("Decompose NFD", action: session.decomposeNFD)
    Button("Compatibility NFKC", action: session.composeNFKC)
  }

  @ViewBuilder private var glyphs: some View {
    Section("Typeface") {
      SettingsPicker("Font", selection: $session.fontName) {
        ForEach(NSFontManager.shared.availableFontFamilies.sorted(), id: \.self) {
          Text($0).tag($0)
        }
      }
      LabeledContent("Size") {
        SliderValueInput(title: "Font size", value: $session.fontSize, range: 6...300, unit: "pt")
      }
      ColorPicker("Foreground", selection: $foreground)
      ColorPicker("Background", selection: $background)
    }
    Section("Glyph preview") {
      Text(session.input.isEmpty ? "Ag" : session.input).font(Font(font)).foregroundStyle(
        foreground
      ).padding(8)
        .frame(maxWidth: .infinity, alignment: .leading).background(background)
      Text(metrics).monospacedDigit().textSelection(.enabled)
    }
  }

  private var palette: some View {
    Section("Saved characters") {
      Button("Save Input to Palette", action: session.saveCharacters)
        .disabled(session.input.isEmpty)
      if session.favorites.isEmpty {
        Text("Save characters from the input to reuse them here.").foregroundStyle(.secondary)
      }
      ForEach(session.favorites, id: \.self) { value in
        HStack {
          Button {
            session.insert(value, font: session.favoriteFonts[value])
          } label: {
            Text(value).font(session.favoriteFonts[value].map { Font.custom($0, size: 18) } ?? .body)
          }
          Spacer()
          Button("Remove") { session.removeCharacter(value) }
        }
      }
    }
  }
  private var metrics: String {
    let text =
      session.input.isEmpty
      ? "Ag"
      : String(session.input.split(separator: "\n", omittingEmptySubsequences: false).first ?? "")
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(string: text, attributes: [.font: font]))
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var leading: CGFloat = 0
    let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
    return String(
      format:
        "Advance %.2f pt · ascent %.2f · descent %.2f · leading %.2f\nCap height %.2f · x-height %.2f · CSS line-height %.2f px (first line)",
      width, ascent, descent, leading, font.capHeight, font.xHeight,
      ceil(ascent + descent + leading))
  }
}
