/// Shared presets for menus, settings, keyboard cycling, and scroll adjustment.
/// Raw values identify saved presets. The original four also map legacy thresholds.
public enum TolerancePreset: Int, CaseIterable, Sendable {
    case zero = 0
    case low = 8
    case mediumLow = 6
    case medium = 18
    case mediumHigh = 24
    case high = 36

    public var defaultThreshold: Int {
        switch self {
        case .low: 2
        case .medium: 12
        default: rawValue
        }
    }

    public var title: String {
        switch self {
        case .zero: "Zero"
        case .low: "Low"
        case .mediumLow: "Medium-Low"
        case .medium: "Medium"
        case .mediumHigh: "Medium-High"
        case .high: "High"
        }
    }

    public static func closest(to value: Int) -> Self {
        let bounded = min(high.rawValue, max(zero.rawValue, value))
        let legacyPresets: [Self] = [.zero, .low, .medium, .high]
        return legacyPresets.min { abs($0.rawValue - bounded) < abs($1.rawValue - bounded) } ?? .medium
    }

    public func stepped(by amount: Int) -> Self {
        let index = Self.allCases.firstIndex(of: self)!
        let offset = min(Self.allCases.count, max(-Self.allCases.count, amount))
        return Self.allCases[min(Self.allCases.count - 1, max(0, index + offset))]
    }

    public func cycled(backward: Bool = false) -> Self {
        let index = Self.allCases.firstIndex(of: self)!
        return Self.allCases[(index + (backward ? Self.allCases.count - 1 : 1)) % Self.allCases.count]
    }
}
