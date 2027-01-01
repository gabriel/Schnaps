import AppKit
import Foundation
import Testing
@testable import Schnaps

@Test func unicodeSearchHandlesCodesRangesNamesAndRepeatedScalars() {
  func codes(_ query: String) -> [UInt32] {
    UnicodeMatch.search(query, fontName: "Helvetica").map(\.value)
  }
  let privateUse = UnicodeMatch.search("U+E000", fontName: "Helvetica")
  #expect(privateUse.first?.value == 0xE000 && privateUse.first?.name == "Unnamed")
  #expect(codes("U+1F680") == [0x1F680])
  #expect(codes("U+D7FF..U+E000") == [0xD7FF, 0xE000])
  #expect(codes("U+0000..U+10FFFF").count == 200)
  #expect(codes("u+0041..0043") == [65, 66, 67])
  for query in ["U++0041", "U+-0000", "U+0041..U++0042", "U+U+0041..0042", "U+00U+41..0042"] {
    #expect(codes(query).isEmpty)
  }
  #expect(codes("👩‍👩‍👧") == [0x1F469, 0x200D, 0x1F469, 0x200D, 0x1F467])
  #expect(codes("latin capital letter a").first == 65)
}

@Test func iconSearchMatchesUppercasePrefixesAndAliases() {
  for query in ["fa-heart", "FA-HEART", "fa-Heart"] {
    let matches = UnicodeMatch.search(query, fontName: "Helvetica")
    #expect(matches.first?.character == "\u{f004}")
    #expect(matches.first?.fontName == "FontAwesome")
  }
  let icons = UnicodeMatch.search("Battery", fontName: "FontAwesome")
  #expect(Set(icons.map(\.value)).count == icons.count)
  #expect(!icons.isEmpty)
}

extension TextInspectorSession {
  func waitForSearch() async throws {
    for _ in 0..<200 {
      if !searching { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(!searching)
  }
}

@MainActor @Test func unicodeSearchFollowsTheLastKeystrokeAndFont() async throws {
  let session = TextInspectorSession()
  func firstMatch() async throws -> UnicodeMatch {
    try await session.waitForSearch()
    return try #require(session.matches.first)
  }
  session.query = "U+0260"
  let previous = try await firstMatch()
  #expect(previous.character == "ɠ")
  session.query = "no matching scalar with this long name"
  #expect(session.matches.isEmpty)
  await Task.yield()
  for query in ["U+", "U+2", "U+26", "U+260", "U+2605"] { session.query = query }
  let star = try await firstMatch()
  #expect(star.code == "U+2605" && star.character == "★")
  session.query = "heart"
  session.fontName = "FontAwesome"
  let icon = try await firstMatch()
  #expect(icon.fontName == "FontAwesome")
  session.query = "another long query"
  session.query = "  "
  await Task.yield()
  #expect(!session.searching && session.matches.isEmpty)
}

@MainActor @Test func conversionInvalidationPreservesManualResultEdits() {
  let session = TextInspectorSession()
  session.input = "é"
  session.encode()
  session.decomposeNFD()
  #expect(session.output.isEmpty)
  session.encode()
  session.format = .bytes
  #expect(session.output.isEmpty)
  session.encode()
  session.output += " custom edit"
  let edited = session.output
  session.input = "another input"
  session.format = .html
  #expect(session.output == edited)
}

@MainActor @Test func glyphMetricsStopAtTheFirstLineAcrossLineEndings() {
  let session = TextInspectorSession()
  let view = TextInspectorView(session: session, pane: .glyphs)
  session.input = "Hey"
  let singleLine = view.metrics
  for separator in ["\n", "\r\n", "\r", "\u{2028}", "\u{2029}"] {
    session.input = "Hey" + separator + "a much longer second line"
    #expect(view.metrics == singleLine)
  }
}

@Test func fullCharacterPaletteOnlyStoresFontsForSavedCharacters() {
  var favorites = [String]()
  var fonts = ["unused": "Helvetica"]
  let input = String((0..<220).compactMap { Unicode.Scalar(0x4E00 + $0).map(Character.init) })
  CharacterPalette.add(input, font: "Helvetica", favorites: &favorites, fonts: &fonts)
  #expect(favorites.count == 200)
  #expect(Set(fonts.keys) == Set(favorites))
  CharacterPalette.add("!一", font: "Courier", favorites: &favorites, fonts: &fonts)
  #expect(fonts["!"] == nil)
  #expect(fonts["一"] == "Courier")
}


@Test func conversionCommandSeparatesOutputUsageAndInvalidInput() throws {
  func convert(_ args: [String], stdin: Data = Data()) throws -> (Int32?, String, String) {
    let input = Pipe(), output = Pipe(), errors = Pipe()
    try input.fileHandleForWriting.write(contentsOf: stdin)
    try input.fileHandleForWriting.close()
    let code = TextCommandLine.run(arguments: args, input: input.fileHandleForReading,
       output: output.fileHandleForWriting, errorOutput: errors.fileHandleForWriting)
    try output.fileHandleForWriting.close()
    try errors.fileHandleForWriting.close()
    return (code, String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
            String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
  }
  let launch = try convert([])
  #expect(launch.0 == nil)
  let usage = try convert(["--convert", "unknown"])
  #expect(usage.0 == 2 && usage.1.isEmpty && usage.2.contains("Usage:"))
  let invalid = try convert(["--convert", "bytes", "--decode", "GG"])
  #expect(invalid.0 == 1 && invalid.1.isEmpty && !invalid.2.isEmpty)
  let truncated = try convert(["--convert", "bytes"], stdin: Data([0x41, 0xC3]))
  #expect(truncated.0 == 1 && truncated.1.isEmpty && truncated.2.contains("UTF-8"))
  let replacement = try convert(["--convert", "plain"], stdin: Data("�".utf8))
  #expect(replacement.0 == 0 && replacement.1 == "�\n" && replacement.2.isEmpty)
  let bom = try convert(["--convert", "bytes"], stdin: Data("\u{FEFF}A".utf8))
  #expect(bom.1 == "EF BB BF 41\n")
  for format in ["plain", "html", "url", "c", "names", "bytes", "nsdata"] {
    let encoded = try convert(["--convert", format, "A", "é<>"])
    #expect(encoded.0 == 0 && encoded.2.isEmpty)
    let decoded = try convert(["--convert", format, "--decode"], stdin: Data(encoded.1.dropLast().utf8))
    #expect(decoded.0 == 0 && decoded.1 == "A é<>\n" && decoded.2.isEmpty)
  }
}

@MainActor @Test func textSessionHandlesFileErrorsPaletteRestartsAndStaleResults() throws {
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  let file = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
  let board = NSPasteboard.withUniqueName()
  defer {
    defaults.removePersistentDomain(forName: suite)
    board.releaseGlobally()
    try? FileManager.default.removeItem(at: file)
  }
  let session = TextInspectorSession(defaults: defaults, dialogs: FileDialogs(choose: { _ in file }),
                                     pasteboard: board)
  session.input = "Keep"
  for invalid in [Data([0xff]), Data(repeating: 65, count: 1_000_001)] {
    try invalid.write(to: file)
    session.openTextFile()
    #expect(session.fileError != nil && session.input == "Keep")
  }
  try Data("\u{FEFF}Hi".utf8).write(to: file)
  session.openTextFile()
  #expect(session.input == "\u{FEFF}Hi")
  try Data("Hi &".utf8).write(to: file)
  session.repair()
  #expect(session.error != nil)
  session.openTextFile()
  #expect(session.input == "Hi &" && session.fileError == nil && session.error == nil)
  session.encode()
  #expect(session.output == "Hi &amp;")
  session.input = session.output
  #expect(session.output.isEmpty && session.input == "Hi &amp;")
  session.decode()
  session.copyResult()
  #expect(board.string(forType: .string) == "Hi &")
  let count = board.changeCount
  session.input = "&#xD800;"
  session.decode()
  #expect(session.error != nil && session.output.isEmpty)
  session.copyResult()
  #expect(board.changeCount == count)
  session.input = "cafÃ©"
  session.repair()
  #expect(session.output == "café" && session.error == nil)
  session.input = "A"
  session.repair()
  #expect(session.output.isEmpty && session.error != nil)
  session.fontName = "Courier"
  session.saveCharacters()
  let reopened = TextInspectorSession(defaults: defaults)
  #expect(reopened.favorites == ["A"] && reopened.favoriteFonts["A"] == "Courier")
  #expect(reopened.input.isEmpty && reopened.output.isEmpty)
  reopened.removeCharacter("A")
  let cleared = TextInspectorSession(defaults: defaults)
  #expect(cleared.favorites.isEmpty && cleared.favoriteFonts.isEmpty)
}

/// Resolve the sibling SwiftPM executable so these checks include main(), exit codes and streams.
private final class ConversionTestBundle {}

@Test func conversionProcessExitsWithoutOpeningTheApp() async throws {
  let products = Bundle(for: ConversionTestBundle.self).bundleURL.deletingLastPathComponent()
  for (arguments, expectedCode, expectedOutput) in [
    (["html", "A & B"], Int32(0), "A &amp; B\n"),
    (["bytes", "--decode", "GG"], 1, ""),
    (["unknown"], 2, ""),
  ] {
    let process = Process()
    let output = Pipe()
    let errors = Pipe()
    process.executableURL = products.appendingPathComponent("Schnaps")
    process.arguments = ["--convert"] + arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    process.standardError = errors
    try process.run()
    defer { if process.isRunning { process.terminate() } }
    for _ in 0..<250 where process.isRunning { try await Task.sleep(for: .milliseconds(20)) }
    try #require(!process.isRunning)
    #expect(process.terminationReason == .exit)
    #expect(process.terminationStatus == expectedCode)
    let stdout = output.fileHandleForReading.readDataToEndOfFile()
    let stderr = errors.fileHandleForReading.readDataToEndOfFile()
    #expect(String(decoding: stdout, as: UTF8.self) == expectedOutput)
    #expect(stderr.isEmpty == (expectedCode == 0))
  }
}

@MainActor @Test func normalizationPreservesEmojiAndPaletteInsertRestoresFont() throws {
  let name = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let model = TextInspectorSession(defaults: defaults)
  model.fontName = "Helvetica"
  model.insert("éﬁ👩‍💻", font: nil)
  #expect(model.fontName == "Helvetica")
  // String equality alone would treat the composed and decomposed forms as equal.
  model.decomposeNFD()
  #expect(model.input.unicodeScalars.map(\.value) == [101, 769, 0xfb01, 0x1f469, 0x200d, 0x1f4bb])
  model.composeNFC()
  #expect(model.input.unicodeScalars.map(\.value) == [233, 0xfb01, 0x1f469, 0x200d, 0x1f4bb])
  model.composeNFKC()
  #expect(model.input == "éfi👩‍💻")
  model.input = ""
  let icon = try #require(UnicodeMatch.search("fa-heart", fontName: "Helvetica").first)
  model.insert(icon.character, font: icon.fontName)
  model.saveCharacters()
  let reopened = TextInspectorSession(defaults: defaults)
  let favorite = try #require(reopened.favorites.first)
  reopened.insert(favorite, font: reopened.favoriteFonts[favorite])
  #expect(reopened.input == icon.character && reopened.fontName == "FontAwesome")
}
