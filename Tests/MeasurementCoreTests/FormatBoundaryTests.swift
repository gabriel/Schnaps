import Foundation
import MeasurementCore
import Testing

@Test func textRoundTripsPreserveLeadingUnicodeByteOrderMark() throws {
    let input = "\u{FEFF}A\u{0}😀"
    for format in TextEncodingFormat.allCases {
        let output = try TextCodec.decode(TextCodec.encode(input, as: format), from: format)
        #expect(Array(output.utf8) == Array(input.utf8), "Changed bytes for \(format.rawValue)")
    }
}

@Test func cStringsAvoidControlCharacterNamesAndTrigraphs() throws {
    let controls = "\u{7}\u{8}\u{B}\u{C}\u{1B}7\u{7F}\u{80}\u{9F}0"
    let encoded = TextCodec.encode(controls, as: .cString)
    #expect(encoded == #""\a\b\v\f\0337\177\302\200\302\2370""#)
    #expect(try TextCodec.decode(encoded, from: .cString) == controls)

    let punctuation = "??/ ??= ???) ??! ??< ??- ??' ??( ??>"
    let literal = TextCodec.encode(punctuation, as: .cString)
    #expect(!literal.contains("??"))
    #expect(try TextCodec.decode(literal, from: .cString) == punctuation)
}

@Test func urlDecodingPreservesAllUTF8BytesAndLiteralPlusSigns() throws {
    let input = "\u{FEFF}A\u{0}😀+\u{FEFF}"
    #expect(TextCodec.encode(input, as: .url) == "%EF%BB%BFA%00%F0%9F%98%80%2B%EF%BB%BF")
    let output = try TextCodec.decode("%ef%BB%bfA%00😀+%EF%BB%BF", from: .url)
    #expect(Array(output.utf8) == Array(input.utf8))
    for invalid in ["%", "%F", "%+1", "%GG", "%ef%bb", "%FF", "%C0%80"] {
        #expect(throws: TextCodecError.self) { try TextCodec.decode(invalid, from: .url) }
    }
}

@Test func longHTMLConversionPreservesBoundariesAndDecodesOnce() throws {
    let source = "😀&amp;lt; &Unrecognized; &#x41;&#769; &NotEqualTilde;→"
    let decoded = "😀&lt; &Unrecognized; A\u{301} ≂̸→"
    let result = try TextCodec.decode(String(repeating: source, count: 5000), from: .html)
    #expect(result.utf8.elementsEqual(String(repeating: decoded, count: 5000).utf8))
}

@Test func hueAndPlatformFormats() throws {
    for (hex, value) in [("000000", "0°, 0%, 0%"), ("FF00FF", "300°, 100%, 100%"),
                         ("00FF00", "120°, 100%, 100%"), ("0000FF", "240°, 100%, 100%")] {
        let color = try #require(InspectorColor(hex: hex))
        #expect(color.formatted("HSB") == "hsb(" + value + ")")
        #expect(color.formatted("Swift").hasPrefix("NSColor("))
        #expect(color.formatted("SwiftUI").hasPrefix("Color("))
        #expect(color.formatted("UIColor").hasPrefix("UIColor("))
        #expect(color.formatted("HSL").hasPrefix("hsl("))
    }
}

@Test func invalidPaletteRecordsAndEscapes() {
    let unsupported = Data([0, 1, 0, 1, 0, 2] + Array(repeating: UInt8(0), count: 8))
    let missingName = Data([0, 2, 0, 1] + Array(repeating: UInt8(0), count: 10) + [0, 0, 0, 4])
    for data in [unsupported, missingName] {
        #expect(throws: TextCodecError.self) { try ColorPalette.readACO(data) }
    }
    #expect(throws: TextCodecError.self) { try TextCodec.decode("\\400", from: .cString) }
    for malformed in [#"\u+041"#, #"\U-0000000"#] {
        #expect(throws: TextCodecError.self) { try TextCodec.decode(malformed, from: .cString) }
    }
    for malformed in ["U++0041", "U+-0000"] {
        #expect(throws: TextCodecError.self) { try TextCodec.decode(malformed, from: .named) }
    }
    for malformed in ["<41", "41>", "><4142>", "<<41>>"] {
        #expect(throws: TextCodecError.self) { try TextCodec.decode(malformed, from: .nsData) }
    }
    #expect(throws: ReleaseFeed.Failure.self) { try ReleaseFeed.entries(Data("<rss/>".utf8)) }
    #expect(throws: ReleasePlanning.Failure.self) {
        try ReleasePlanning.nextBeta(configured: "1.0.0", known: ["1.0.0-beta." + String(Int.max)])
    }
}

@Test func legacyFeedUsesEnclosureVersionsAndRejectsMissingBuilds() throws {
    let signature = Data(repeating: 1, count: 64).base64EncodedString()
    func legacy(_ attributes: String) -> Data {
        Data("""
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
        <channel><item><enclosure url="https://github.com/gabriel/Schnaps/releases/download/v1/test.zip"
          sparkle:edSignature="\(signature)" \(attributes)/></item></channel></rss>
        """.utf8)
    }
    let item = legacy(#"sparkle:version="42" sparkle:shortVersionString="2.5.1""#)
    let entry = try #require(ReleaseFeed.entries(item).first)
    #expect(entry.build == 42 && entry.version == "2.5.1")
    for invalid in [#"sparkle:version="42""#, #"sparkle:shortVersionString="2.5.1""#] {
        #expect(throws: ReleaseFeed.Failure.self) { try ReleaseFeed.entries(legacy(invalid)) }
    }
}

@Test func firstBuildAndRequestedBetaWithoutHistory() throws {
    #expect(try ReleasePlanning.nextBuild(configured: 0, published: []) == 1)
    let beta = try ReleasePlanning.nextBeta(configured: "1.0.0", known: [], requested: "1.1.0")
    #expect(beta.string == "1.1.0-beta.1")
    #expect(ReleaseVersion(beta.base)?.string == "1.1.0")
    let display = MeasurementPresentation(showIndicators: true)
    #expect(display.distance(13, scale: 2) == "13 pt")
}

@Test func paletteColorsAllowOnlyAnOptionalLeadingHash() {
    for malformed in ["+12345", "##123456", "123456#", "#123456#", "AABBCCDD"] {
        #expect(InspectorColor(hex: malformed) == nil)
    }
    #expect(InspectorColor(hex: "#aabbcc")?.hex == "#AABBCC")
    #expect(InspectorColor(hex: "abcdef")?.hex == "#ABCDEF")
}
