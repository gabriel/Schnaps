import CoreGraphics
import Testing
@testable import MeasurementCore

private func fixture(width: Int = 80, height: Int = 60, boxes: [(CGRect, UInt8)]) throws -> PixelBuffer {
    var bytes = [UInt8](repeating: 255, count: width * height * 4)
    for (rect, value) in boxes {
        for y in Int(rect.minY)..<Int(rect.maxY) {
            for x in Int(rect.minX)..<Int(rect.maxX) {
                for c in 0..<3 { bytes[(y * width + x) * 4 + c] = value }
            }
        }
    }
    return try #require(PixelBuffer(width: width, height: height, bytes: bytes))
}

@Test func measuresGapAndIndependentAxes() throws {
    let pixels = try fixture(boxes: [
        (CGRect(x: 5, y: 10, width: 15, height: 40), 0),
        (CGRect(x: 35, y: 10, width: 20, height: 40), 0)])
    let gap = try #require(pixels.dimensions(at: CGPoint(x: 27, y: 30)))
    #expect(gap.horizontal.start == CGPoint(x: 20, y: 30))
    #expect(gap.horizontal.end == CGPoint(x: 35, y: 30))
    #expect(gap.horizontal.length == 15)
    #expect(gap.vertical.length == 60)
    let object = try #require(pixels.dimensions(at: CGPoint(x: 10, y: 30)))
    #expect(object.horizontal.length == 15)
    #expect(object.vertical.length == 40)
}

@Test func findsOnePixelFeaturesAndClampsAtDisplayBoundary() throws {
    let pixels = try fixture(width: 10, height: 10, boxes: [(CGRect(x: 0, y: 0, width: 1, height: 10), 0)])
    let result = try #require(pixels.dimensions(at: .zero))
    #expect(result.horizontal.length == 1)
    #expect(result.vertical.length == 10)
    #expect(pixels.dimensions(at: CGPoint(x: 10, y: 0)) == nil)
    #expect(pixels.dimensions(at: CGPoint(x: -0.1, y: 0)) == nil)
}

@Test func looseDragSnapsToWholeObjectAndDisconnectedDetails() throws {
    let pixels = try fixture(boxes: [
        (CGRect(x: 20, y: 15, width: 10, height: 10), 30),
        (CGRect(x: 35, y: 20, width: 8, height: 15), 120)])
    #expect(pixels.objectBounds(in: CGRect(x: 10, y: 5, width: 45, height: 40))
            == CGRect(x: 20, y: 15, width: 23, height: 20))
    #expect(pixels.objectBounds(in: CGRect(x: 0, y: 40, width: 70, height: 15)) == nil)
}

@Test func higherToleranceCanExcludeShadows() throws {
    let pixels = try fixture(boxes: [
        (CGRect(x: 15, y: 10, width: 40, height: 35), 230),
        (CGRect(x: 20, y: 15, width: 30, height: 25), 30)])
    let region = CGRect(x: 5, y: 5, width: 60, height: 50)
    #expect(pixels.objectBounds(in: region, tolerance: 18) == CGRect(x: 15, y: 10, width: 40, height: 35))
    #expect(pixels.objectBounds(in: region, tolerance: 36) == CGRect(x: 20, y: 15, width: 30, height: 25))
}

@Test func lowestToleranceDistinguishesNearlyMatchingBackgrounds() throws {
    let canvas = CGRect(x: 0, y: 0, width: 80, height: 60)
    let box = CGRect(x: 20, y: 15, width: 20, height: 25)
    let pixels = try fixture(boxes: [(canvas, 44), (box, 48)])
    let point = CGPoint(x: box.midX, y: box.midY)
    let selection = CGRect(x: 10, y: 5, width: 50, height: 45)
    let lowest = TolerancePreset.lowest.defaultThreshold
    let low = TolerancePreset.low.defaultThreshold

    #expect(pixels.dimensions(at: point, tolerance: lowest)?.rect == box)
    #expect(pixels.objectBounds(in: selection, tolerance: lowest) == box)
    #expect(pixels.dimensions(at: point, tolerance: low)?.rect == canvas)
    #expect(pixels.objectBounds(in: selection, tolerance: low) == nil)
}

@Test func areaBackgroundUsesTheSelectedToleranceAcrossTheWholePerimeter() throws {
    let area = CGRect(x: 0, y: 0, width: 80, height: 60)
    // The foreground touches the first sampled corner but most of the border is white.
    let corner = CGRect(x: 0, y: 0, width: 20, height: 12)
    let faint = try fixture(boxes: [(corner, 250)])
    #expect(faint.objectBounds(in: area, tolerance: 0) == corner)
    #expect(faint.objectBounds(in: area, tolerance: 2) == corner)
    #expect(faint.objectBounds(in: area, tolerance: 5) == nil)

    // An even split has no majority at zero tolerance. At one the two tones form one background.
    let left = CGRect(x: 0, y: 0, width: 40, height: 60)
    let object = CGRect(x: 22, y: 12, width: 35, height: 30)
    let split = try fixture(boxes: [(area, 248), (left, 247), (object, 40)])
    #expect(split.objectBounds(in: area, tolerance: 0) == nil)
    #expect(split.objectBounds(in: area, tolerance: 1) == object)
    let distinct = try fixture(boxes: [(left, 30), (object, 0)])
    #expect(distinct.objectBounds(in: area, tolerance: 36) == nil)
}

@Test func mediumToleranceDetectsSubtleEdges() throws {
    let box = CGRect(x: 20, y: 15, width: 20, height: 25)
    let pixels = try fixture(boxes: [(box, 240)])
    let point = CGPoint(x: box.midX, y: box.midY)
    let selection = CGRect(x: 10, y: 5, width: 50, height: 45)
    let threshold = TolerancePreset.medium.defaultThreshold
    #expect(pixels.dimensions(at: point, tolerance: threshold)?.rect == box)
    #expect(pixels.objectBounds(in: selection, tolerance: threshold) == box)
    #expect(pixels.dimensions(at: point, tolerance: 18)?.rect == CGRect(x: 0, y: 0, width: 80, height: 60))
    #expect(pixels.objectBounds(in: selection, tolerance: 18) == nil)
}

@Test func snappedRegionClipsAndRejectsInvalidInput() throws {
    let pixels = try fixture(boxes: [(CGRect(x: 4, y: 3, width: 11, height: 7), 0)])
    #expect(pixels.objectBounds(in: CGRect(x: -10, y: -10, width: 100, height: 100))
            == CGRect(x: 4, y: 3, width: 11, height: 7))
    #expect(pixels.objectBounds(in: .null) == nil)
    #expect(pixels.objectBounds(in: .infinite) == nil)
    #expect(pixels.objectBounds(in: CGRect(x: 200, y: 0, width: 10, height: 10)) == nil)
}

@Test func dimensionsConvertToLogicalRetinaCoordinates() throws {
    let pixels = try fixture(boxes: [(CGRect(x: 20, y: 10, width: 30, height: 40), 0)])
    let dimensions = try #require(pixels.dimensions(at: CGPoint(x: 30, y: 20))).scaled(x: 0.5, y: 0.5)
    #expect(dimensions.horizontal.length == 15)
    #expect(dimensions.vertical.length == 20)
    #expect(dimensions.rect == CGRect(x: 10, y: 5, width: 15, height: 20))
}

@Test func areaScanCanStopBetweenRows() throws {
    let pixels = try #require(PixelBuffer(width: 200, height: 200,
                                         bytes: [UInt8](repeating: 255, count: 200 * 200 * 4)))
    var rows = 0
    let result = pixels.objectBounds(in: CGRect(x: 0, y: 0, width: 200, height: 200), isCancelled: {
        rows += 1
        return rows == 3
    })
    #expect(result == nil)
    #expect(rows == 3)
}
