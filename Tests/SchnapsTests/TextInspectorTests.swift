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
