import AppKit
import MeasurementCore
import UniformTypeIdentifiers

enum ScreenshotSound: String, CaseIterable {
    case pop = "Pop", purr = "Purr", glass = "Glass", tink = "Tink"

    static func selected(forCopy copy: Bool = true, in defaults: UserDefaults = .standard) -> Self {
        let key = copy ? PreferenceKey.screenshotCopySound : PreferenceKey.screenshotSaveSound
        return Self(rawValue: defaults.string(forKey: key) ?? "") ?? (copy ? .pop : .purr)
    }

    @MainActor func play() {
        NSSound(named: NSSound.Name(rawValue))?.play()
    }
}

@MainActor
protocol ScreenshotPasteboard {
    func clearContents() -> Int
    func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool
    func setData(_ data: Data?, forType type: NSPasteboard.PasteboardType) -> Bool
}

extension NSPasteboard: ScreenshotPasteboard {}

@MainActor
enum ScreenshotExport {
    enum ExportError: LocalizedError {
        case noCapture, emptySelection, encoding, clipboard
        var errorDescription: String? {
            switch self {
            case .noCapture: L("Screen Recording is needed for screenshots.")
            case .emptySelection: L("Select an area or point between edges first.")
            case .clipboard: L("The screenshot could not be copied. Try again or save it to a file.")
            case .encoding: L("The screenshot could not be encoded.")
            }
        }
    }
    static func image(
        snapshot: ScreenSnapshot, region: CGRect, togglePadding: Bool,
        padding: Int? = nil, scaleTo1x: Bool? = nil
    ) throws -> CGImage {
        let d = UserDefaults.standard
        let bounds = CGRect(
            x: 0, y: 0, width: CGFloat(snapshot.image.width) / snapshot.scaleX,
            height: CGFloat(snapshot.image.height) / snapshot.scaleY)
        let area = ScreenshotGeometry.region(
            region, in: bounds, padding: padding ?? d.integer(forKey: PreferenceKey.screenshotPadding),
            togglePadding: togglePadding)
        let pixelRect = ScreenshotGeometry.pixelRect(
            area, scaleX: snapshot.scaleX, scaleY: snapshot.scaleY,
            imageSize: CGSize(width: snapshot.image.width, height: snapshot.image.height))
        guard !pixelRect.isNull, pixelRect.width > 0, pixelRect.height > 0,
            let crop = snapshot.image.cropping(to: pixelRect)
        else { throw ExportError.emptySelection }
        guard scaleTo1x ?? d.bool(forKey: PreferenceKey.screenshotScale) else { return crop }
        let width = max(1, Int((CGFloat(crop.width) / snapshot.scaleX).rounded()))
        let height = max(1, Int((CGFloat(crop.height) / snapshot.scaleY).rounded()))
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ExportError.encoding }
        context.interpolationQuality = .high
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { throw ExportError.encoding }
        return image
    }
    static func encoded(_ image: CGImage, format: String) throws -> Data {
        let rep = NSBitmapImageRep(cgImage: image)
        guard
            let data = rep.representation(
                using: format == "jpg" ? .jpeg : .png,
                properties: format == "jpg" ? [.compressionFactor: 0.92] : [:])
        else { throw ExportError.encoding }
        return data
    }
    static func export(
        snapshot: ScreenSnapshot, region: CGRect, copy: Bool, togglePadding: Bool,
        defaults d: UserDefaults = .standard, pasteboard: any ScreenshotPasteboard = NSPasteboard.general,
        playSound: (ScreenshotSound) -> Void = { $0.play() }
    ) throws -> URL? {
        let format = d.string(forKey: PreferenceKey.screenshotFormat) == "jpg" ? "jpg" : "png"
        let image = try image(
            snapshot: snapshot, region: region, togglePadding: togglePadding,
            padding: d.integer(forKey: PreferenceKey.screenshotPadding),
            scaleTo1x: d.bool(forKey: PreferenceKey.screenshotScale))
        let data = try encoded(image, format: format)
        if copy {
            let type = NSPasteboard.PasteboardType(format == "jpg" ? UTType.jpeg.identifier : UTType.png.identifier)
            _ = pasteboard.clearContents()
            guard pasteboard.writeObjects([NSImage(cgImage: image, size: .zero)]),
                  pasteboard.setData(data, forType: type)
            else { throw ExportError.clipboard }
        }
        var url: URL?
        if !copy {
            let folder = URL(
                fileURLWithPath: d.string(forKey: PreferenceKey.screenshotFolder) ?? NSHomeDirectory() + "/Desktop",
                isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            let base = "Schnaps \(formatter.string(from:Date()))"
            var candidate = folder.appendingPathComponent(base + "." + format)
            var index = 2
            while FileManager.default.fileExists(atPath: candidate.path) {
                candidate = folder.appendingPathComponent("\(base) \(index).\(format)")
                index += 1
            }
            try data.write(to: candidate, options: .atomic)
            url = candidate
        }
        if d.bool(forKey: PreferenceKey.screenshotSound) {
            playSound(ScreenshotSound.selected(forCopy: copy, in: d))
        }
        return url
    }
}
