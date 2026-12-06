import Testing
@testable import MeasurementCore

@Test func tolerancePresetsMigrateOldSliderValues() {
    #expect(TolerancePreset.allCases.map(\.rawValue) == [0, 2, 8, 18, 24, 36])
    #expect(TolerancePreset.allCases.map(\.defaultThreshold) == [0, 2, 8, 12, 24, 36])
    #expect(TolerancePreset.closest(to: 0) == .zero)
    #expect(TolerancePreset.closest(to: 12) == .low)
    #expect(TolerancePreset.closest(to: 18) == .medium)
    #expect(TolerancePreset.closest(to: 30) == .highest)
    #expect(TolerancePreset.closest(to: Int.min) == .zero)
    #expect(TolerancePreset.closest(to: Int.max) == .highest)
}

@Test func toleranceScrollStopsAtEndpointsAndKeyboardWraps() {
    #expect(TolerancePreset.zero.stepped(by: -1) == .zero)
    #expect(TolerancePreset.lowest.stepped(by: 1) == .low)
    #expect(TolerancePreset.medium.stepped(by: 1) == .high)
    #expect(TolerancePreset.high.cycled() == .highest)
    #expect(TolerancePreset.lowest.stepped(by: -1) == .zero)
    #expect(TolerancePreset.highest.stepped(by: Int.max) == .highest)
    #expect(TolerancePreset.zero.stepped(by: Int.min) == .zero)
    #expect(TolerancePreset.highest.cycled() == .zero)
    #expect(TolerancePreset.zero.cycled(backward: true) == .highest)
}
