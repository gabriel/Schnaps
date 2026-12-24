import AppKit
import MeasurementCore
import Testing
@testable import Schnaps

@Test func toolOverlayVisibilityIsOptInAndSurvivesRestarts() throws {
    let suite = "Schnaps.ToolOverlay.Tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let preferences = ToolOverlayPreferences(defaults: defaults)
    #expect(!preferences.isEnabled)
    preferences.isEnabled = true
    let restored = ToolOverlayPreferences(defaults: try #require(UserDefaults(suiteName: suite)))
    #expect(restored.isEnabled)
    restored.isEnabled = false
    #expect(!ToolOverlayPreferences(defaults: defaults).isEnabled)
}

@Test @MainActor func screensMenuExposesEveryTemplateWithItsDimensions() {
    let target = NSResponder()
    let action = #selector(NSResponder.cancelOperation(_:))
    let menu = ScreenTemplateMenu.make(target: target, action: action)
    let expectedGroups = [ScreenTemplate.phones, ScreenTemplate.tablets, ScreenTemplate.otherDevices]
    #expect(menu.items.count == expectedGroups.count)
    for (group, expectedTemplates) in zip(menu.items, expectedGroups) {
        let entries = group.submenu?.items ?? []
        #expect(entries.count == expectedTemplates.count)
        for (entry, expected) in zip(entries, expectedTemplates) {
            #expect(entry.action == action)
            #expect(entry.target === target)
            #expect((entry.representedObject as? ScreenTemplate)?.id == expected.id)
            #expect(entry.title.contains("\(Int(expected.width)) × \(Int(expected.height))"))
        }
    }
}

extension OverlayStartupTests {
    @Test(.enabled(if: TestSession.visibleWindows))
    func toolbarRestoresMovedFrame() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let frameKey = "NSWindow Frame SchnapsCompactToolPalette"
        let previous = defaults.object(forKey: frameKey)
        let enabled = defaults.object(forKey: "showToolOverlay")
        defer {
            defaults.set(previous, forKey: frameKey)
            defaults.set(enabled, forKey: "showToolOverlay")
        }
        let screen = try #require(NSScreen.main)
        let start = CGPoint(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.minY + 90)
        let target = CGPoint(x: start.x + 93, y: start.y + 15)

        func launch(move: Bool) throws {
            let controller = ToolOverlayController()
            controller.restore()
            let window = try #require(NSApp.windows.first { $0.delegate === controller })
            defer {
                controller.prepareToTerminate()
                window.close()
                // A new process would also release the autosave name.
                window.setFrameAutosaveName("")
            }
            if move {
                window.setFrameOrigin(start)
                let stack = try #require(window.contentView?.subviews.compactMap { $0 as? NSStackView }.first)
                let grip = try #require(stack.arrangedSubviews.first)
                func mouse(_ type: NSEvent.EventType, _ point: NSPoint) throws -> NSEvent {
                    try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                }
                let grab = NSPoint(x: 14, y: 22)
                grip.mouseDown(with: try mouse(.leftMouseDown, grab))
                // Pull past the left and bottom edges, then move back from
                // the clamped position. The original grip offset must hold.
                let corner = screen.visibleFrame.origin
                let edge = CGPoint(x: corner.x + 1, y: corner.y + 1)
                grip.mouseDragged(with: try mouse(.leftMouseDragged, window.convertPoint(fromScreen: edge)))
                #expect(window.frame.origin == corner)
                let end = CGPoint(x: target.x + grab.x, y: target.y + grab.y)
                grip.mouseDragged(with: try mouse(.leftMouseDragged, window.convertPoint(fromScreen: end)))
                grip.mouseUp(with: try mouse(.leftMouseUp, grab))
                grip.mouseDragged(with: try mouse(.leftMouseDragged, .zero))
            }
            #expect(window.frame.origin == target)
            controller.setEnabled(false)
            #expect(!window.isVisible)
            controller.setEnabled(true)
            #expect(window.isVisible && window.frame.origin == target)
        }
        defaults.set(true, forKey: "showToolOverlay")
        try launch(move: true)
        try launch(move: false)
    }
}
