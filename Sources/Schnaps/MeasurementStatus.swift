import AppKit
import QuartzCore
import SwiftUI

/// Keep clipboard values and error descriptions out of the short, single-line status item.
struct MeasurementNotice: Equatable {
    enum Kind { case setting, selectionHint, info, success, warning }
    let kind: Kind
    private let titleKey: String
    private let detailKey: String?
    var title: String { L(titleKey, compact: true) }
    var detail: String { L(detailKey ?? titleKey) }

    init(_ title: String, detail: String? = nil, kind: Kind = .setting) {
        self.titleKey = title
        self.detailKey = detail
        self.kind = kind
    }

    var duration: TimeInterval { kind == .warning ? 6 : 3 }
}

/// Shown only when the menu bar can't present the notice. The label neither
/// intercepts clicks nor forces a full-screen redraw for each frame of the fade.
final class CanvasNoticeView: NSView {
    private var dismissal: Task<Void, Never>?

    init(_ notice: MeasurementNotice, around target: CGRect, in bounds: CGRect, avoiding controls: [CGRect]) {
        let label = NSTextField(wrappingLabelWithString: notice.detail)
        label.font = OverlayLabelStyle.font
        label.textColor = OverlayLabelStyle.foreground
        label.maximumNumberOfLines = 5
        let padding = OverlayLabelStyle.horizontalPadding
        label.preferredMaxLayoutWidth = max(1, min(320, bounds.width - 2 * padding))
        let size = label.fittingSize
        let frame = OverlayControlPlacement.frame(
            size: CGSize(width: size.width + 2 * padding, height: max(OverlayLabelStyle.height, size.height + 12)),
            around: target, in: bounds, avoiding: controls)
        super.init(frame: frame)
        label.frame = self.bounds.insetBy(dx: padding, dy: 6)
        addSubview(label)
        wantsLayer = true
        layer?.backgroundColor = OverlayLabelStyle.background.cgColor
        layer?.cornerRadius = OverlayLabelStyle.height / 2
        if UserDefaults.standard.bool(forKey: PreferenceKey.animations),
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.duration = notice.duration
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.04, 0.90, 1]
            layer?.add(fade, forKey: "fade")
        }
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(notice.duration))
            guard !Task.isCancelled else { return }
            self?.removeFromSuperview()
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func removeFromSuperview() {
        dismissal?.cancel()
        super.removeFromSuperview()
    }
}

/// Read the canvas once when opening the menu. Pointer motion never resizes the status item.
struct MeasurementStatusView: View {
    let mode: MeasurementMode
    let settings: String
    let reading: String?
    let notice: MeasurementNotice?

    private var hint: String {
        L(mode == .area
            ? "Drag an exact rectangle, then move, resize, pin, or copy the measurement."
            : "Move the pointer to measure distances between edges. Drag around an object to find its bounds.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                Image(systemName: mode == .area ? "rectangle.dashed" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 32, height: 32)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(L(mode.rawValue)).font(.headline)
                        Spacer(minLength: 6)
                        Text(L("In progress")).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(settings).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            if let reading {
                Text(reading).font(.title3.weight(.medium)).monospacedDigit()
            }
            if let notice, notice.kind != .selectionHint || reading == nil {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: notice.kind == .warning ? "exclamationmark.triangle.fill" :
                            notice.kind == .success ? "checkmark.circle.fill" : "info.circle")
                        .foregroundStyle(notice.kind == .warning ? Color.orange :
                            notice.kind == .success ? Color.green : Color.secondary)
                        .accessibilityHidden(true)
                    Text(notice.detail).lineLimit(5)
                }
                .font(.subheadline)
            } else if reading == nil {
                Text(hint).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(width: 300, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
