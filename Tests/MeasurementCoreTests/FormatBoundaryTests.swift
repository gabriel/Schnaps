import Foundation
import MeasurementCore
import Testing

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
    #expect(throws: ReleaseFeed.Failure.self) { try ReleaseFeed.entries(Data("<rss/>".utf8)) }
    #expect(throws: ReleasePlanning.Failure.self) {
        try ReleasePlanning.nextBeta(configured: "1.0.0", known: ["1.0.0-beta." + String(Int.max)])
    }
}
