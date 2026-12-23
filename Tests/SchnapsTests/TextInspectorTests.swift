import AppKit
import Foundation
import Testing
@testable import Schnaps

@Test func unicodeSearchHandlesCodesRangesNamesAndRepeatedScalars() {
  func codes(_ query: String) -> [UInt32] {
    UnicodeMatch.search(query, fontName: "Helvetica").map(\.value)
  }
  #expect(codes("U+1F680") == [0x1F680])
  #expect(codes("U+D7FF..U+E000") == [0xD7FF, 0xE000])
  #expect(codes("U+0000..U+10FFFF").count == 200)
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
  func convert(_ args: [String], stdin: String = "") throws -> (Int32?, String, String) {
    let input = Pipe(), output = Pipe(), errors = Pipe()
    try input.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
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
  for format in ["plain", "html", "url", "c", "names", "bytes", "nsdata"] {
    let encoded = try convert(["--convert", format, "A", "é<>"])
    #expect(encoded.0 == 0 && encoded.2.isEmpty)
    let decoded = try convert(["--convert", format, "--decode"], stdin: String(encoded.1.dropLast()))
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
  try Data("Hi &".utf8).write(to: file)
  session.openTextFile()
  #expect(session.input == "Hi &" && session.fileError == nil)
  session.encode()
  #expect(session.output == "Hi &amp;")
  session.input = session.output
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
