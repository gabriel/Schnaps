import Foundation
import CoreGraphics


public enum MeasurementUnit: String, CaseIterable, Sendable {
    case points = "pt"
    case pixels = "px"
}

public enum MeasurementGeometry {
    public static func rectangle(from start: CGPoint, to end: CGPoint, within bounds: CGRect,
                                 square: Bool = false) -> CGRect {
        var delta = CGPoint(x: end.x - start.x, y: end.y - start.y)
        if square {
            let side = min(max(abs(delta.x), abs(delta.y)),
                           delta.x < 0 ? start.x - bounds.minX : bounds.maxX - start.x,
                           delta.y < 0 ? start.y - bounds.minY : bounds.maxY - start.y)
            delta = CGPoint(x: delta.x < 0 ? -side : side, y: delta.y < 0 ? -side : side)
        }
        return CGRect(x: min(start.x, start.x + delta.x), y: min(start.y, start.y + delta.y),
                      width: abs(delta.x), height: abs(delta.y)).intersection(bounds)
    }

    public static func label(_ rect: CGRect, scale: CGFloat, unit: MeasurementUnit) -> String {
        let factor = unit == .pixels ? scale : 1
        return "\(Int((rect.width * factor).rounded())) × \(Int((rect.height * factor).rounded())) \(unit.rawValue)"
    }

    public static func translated(_ rect: CGRect, dx: CGFloat, dy: CGFloat, within bounds: CGRect) -> CGRect {
        CGRect(x: min(max(rect.minX + dx, bounds.minX), bounds.maxX - rect.width),
               y: min(max(rect.minY + dy, bounds.minY), bounds.maxY - rect.height),
               width: rect.width, height: rect.height)
    }
}

/// Top-left-origin, tightly packed RGBA pixels. Independent of AppKit and capture APIs.
public struct PixelBuffer: Sendable {
    public let width: Int
    public let height: Int
    public let bytes: [UInt8]

    public init?(width: Int, height: Int, bytes: [UInt8]) {
        guard width > 0, height > 0,
              width <= Int.max / height / 4, bytes.count == width * height * 4 else { return nil }
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    public init?(image: CGImage) {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = data.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard drawn else { return nil }
        self.init(width: image.width, height: image.height, bytes: data)
    }

    /// Finds independent distances through the pointer. One-pixel runs are valid.
    public func dimensions(at point: CGPoint, tolerance: Int = 18) -> Dimensions? {
        guard point.x.isFinite, point.y.isFinite, point.x >= 0, point.y >= 0,
              point.x < CGFloat(width), point.y < CGFloat(height) else { return nil }
        let x = Int(point.x), y = Int(point.y)
        let threshold = max(0, min(255, tolerance))
        let seed = (y * width + x) * 4
        func matches(_ px: Int, _ py: Int) -> Bool {
            let offset = (py * width + px) * 4
            return colorDifference(offset, seed) <= threshold
        }
        var left = x, right = x, top = y, bottom = y
        while left > 0 && matches(left - 1, y) { left -= 1 }
        while right + 1 < width && matches(right + 1, y) { right += 1 }
        while top > 0 && matches(x, top - 1) { top -= 1 }
        while bottom + 1 < height && matches(x, bottom + 1) { bottom += 1 }
        return Dimensions(
            horizontal: DimensionSpan(start: CGPoint(x: CGFloat(left), y: point.y), end: CGPoint(x: CGFloat(right + 1), y: point.y)),
            vertical: DimensionSpan(start: CGPoint(x: point.x, y: CGFloat(top)), end: CGPoint(x: point.x, y: CGFloat(bottom + 1))))
    }

    public func edges(at point: CGPoint, tolerance: Int = 18) -> CGRect? {
        guard let dimensions = dimensions(at: point, tolerance: tolerance),
              dimensions.horizontal.length > 1, dimensions.vertical.length > 1 else { return nil }
        return dimensions.rect
    }

    /// Trims a loose selection to foreground pixels against its dominant perimeter color.
    /// This measures a whole object (including disconnected text or icon details), rather
    /// than just the color run beneath the pointer. Uniform selections return nil.
    public func objectBounds(in region: CGRect, tolerance: Int = 18, isCancelled: () -> Bool = { false }) -> CGRect? {
        guard !region.isNull, !region.isInfinite,
              region.minX.isFinite, region.minY.isFinite, region.maxX.isFinite, region.maxY.isFinite else { return nil }
        let clipped = region.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !clipped.isNull, clipped.width >= 2, clipped.height >= 2 else { return nil }
        let x0 = Int(floor(clipped.minX)), y0 = Int(floor(clipped.minY))
        let x1 = Int(ceil(clipped.maxX)) - 1, y1 = Int(ceil(clipped.maxY)) - 1
        var samples: [Int] = []
        func sample(_ x: Int, _ y: Int) {
            samples.append((y * width + x) * 4)
        }
        // Bounded perimeter sampling; scan the selected interior at full resolution.
        let strideX = max(1, (x1 - x0) / 512), strideY = max(1, (y1 - y0) / 512)
        for x in stride(from: x0, through: x1, by: strideX) { sample(x, y0); sample(x, y1) }
        if y1 - y0 > 1 {
            for y in stride(from: y0 + 1, to: y1, by: strideY) { sample(x0, y); sample(x1, y) }
        }
        // A corner can be foreground. Use the perimeter median, then require a majority
        // of actual pixels to match it at the same tolerance used for the interior.
        func median(_ channel: Int) -> Int {
            let values = samples.map { bytes[$0 + channel] }.sorted()
            return Int(values[values.count / 2])
        }
        let red = median(0), green = median(1), blue = median(2)
        let threshold = max(0, min(255, tolerance))
        func foreground(_ offset: Int) -> Bool {
            abs(Int(bytes[offset]) - red) > threshold
                || abs(Int(bytes[offset + 1]) - green) > threshold
                || abs(Int(bytes[offset + 2]) - blue) > threshold
        }
        let matches = samples.reduce(0) { $0 + (foreground($1) ? 0 : 1) }
        guard matches * 2 > samples.count else { return nil }
        var left = x1 + 1, right = x0 - 1, top = y1 + 1, bottom = y0 - 1
        for y in y0...y1 {
            guard !isCancelled() else { return nil }
            for x in x0...x1 where foreground((y * width + x) * 4) {
                left = min(left, x); right = max(right, x)
                top = min(top, y); bottom = max(bottom, y)
            }
        }
        guard right >= left, bottom >= top else { return nil }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    private func colorDifference(_ lhs: Int, _ rhs: Int) -> Int {
        max(abs(Int(bytes[lhs]) - Int(bytes[rhs])),
            abs(Int(bytes[lhs + 1]) - Int(bytes[rhs + 1])),
            abs(Int(bytes[lhs + 2]) - Int(bytes[rhs + 2])))
    }
}

public struct DimensionSpan: Equatable, Sendable {
    public var start: CGPoint
    public var end: CGPoint
    public var length: CGFloat { hypot(end.x - start.x, end.y - start.y) }
    public var isHorizontal: Bool { start.y == end.y }
    public init(start: CGPoint, end: CGPoint) { self.start = start; self.end = end }
    public func scaled(x: CGFloat, y: CGFloat) -> Self {
        Self(start: CGPoint(x: start.x * x, y: start.y * y), end: CGPoint(x: end.x * x, y: end.y * y))
    }
}

public struct Dimensions: Equatable, Sendable {
    public let horizontal: DimensionSpan
    public let vertical: DimensionSpan
    public var rect: CGRect {
        CGRect(x: horizontal.start.x, y: vertical.start.y, width: horizontal.length, height: vertical.length)
    }
    public init(horizontal: DimensionSpan, vertical: DimensionSpan) {
        self.horizontal = horizontal; self.vertical = vertical
    }
    public func scaled(x: CGFloat, y: CGFloat) -> Self {
        Self(horizontal: horizontal.scaled(x: x, y: y), vertical: vertical.scaled(x: x, y: y))
    }
}
