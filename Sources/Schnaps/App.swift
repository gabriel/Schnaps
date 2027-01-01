import AppKit
import SwiftUI
import Carbon
import Combine
import Sparkle
import MeasurementCore

@main
struct SchnapsApp {
    @MainActor static func main() {
        if TextCommandLine.runIfRequested() { return }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private(set) var statusItem: NSStatusItem?
    private var applyingPreferences = false
    private var settingsWindow: NSWindow?
    private let settingsNavigation = SettingsNavigation()
    private let recordingPermission: ScreenRecordingPermission
    private let overlay: OverlayController
    private let presentAlert: (NSAlert) -> NSApplication.ModalResponse
    private let designTools = DesignToolsController()
    private let toolOverlay = ToolOverlayController()
    private let textInspector = TextInspectorWindow()
    private var toolOverlayMenuItems: [NSMenuItem] = []
    private let menuBarStatus = MenuBarStatus(designTools: .shared)
    private var statusSubscription: AnyCancellable?
    private var activityItem = NSMenuItem()
    private var measureItem = NSMenuItem()
    private let updateChannels = UpdateChannelSettings()
    private lazy var updaterController = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: updateChannels, userDriverDelegate: nil)
    typealias RegisterShortcut = @MainActor (ShortcutBinding, UInt32) -> (() -> Void)?
    private let registerShortcut: RegisterShortcut
    private var removeRegistrations: [() -> Void] = []
    private var recordingShortcut = false
    private var handler: EventHandlerRef?
    private var floatingToolsActive = false
    private var measurementBlocksEscape = false
    private var escapeSubscriptions = Set<AnyCancellable>()
    private lazy var floatingEscape = FloatingToolEscapeShortcut {
        DesignTools.shared.dismiss?()
    }

    init(recordingPermission: ScreenRecordingPermission = .shared,
         overlay: OverlayController = OverlayController(),
         presentAlert: @escaping (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() },
         registerShortcut: @escaping RegisterShortcut = AppDelegate.registerHotKey) {
        self.recordingPermission = recordingPermission
        self.overlay = overlay
        self.presentAlert = presentAlert
        self.registerShortcut = registerShortcut
    }

    private static func registerHotKey(_ binding: ShortcutBinding, id: UInt32) -> (() -> Void)? {
        var key: EventHotKeyRef?
        let result = RegisterEventHotKey(binding.keyCode, binding.carbonModifiers,
            EventHotKeyID(signature: 0x5343484E, id: id), GetApplicationEventTarget(), 0, &key)
        guard result == noErr, let key else { return nil }
        return { UnregisterEventHotKey(key) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppBranding.installIcon()
        AppFonts.install()
        UserDefaults.standard.register(defaults: MeasurementPreferences.defaults)
        MeasurementPreferences.selectTolerance(MeasurementPreferences.selectedTolerance)
        updateDockVisibility()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusSubscription = menuBarStatus.$state.combineLatest(menuBarStatus.$notice)
            .sink { [weak self] state, notice in self?.updateMenuBar(state, notice: notice) }
        overlay.onStateChanged = { [weak self] mode in self?.menuBarStatus.measurementChanged(mode) }
        overlay.onNotice = { [weak self] notice, screen in
            guard let self else { return false }
            menuBarStatus.show(notice)
            NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
                .announcement: notice.detail,
                .priority: (notice.kind == .warning ? NSAccessibilityPriorityLevel.medium : .low).rawValue
            ])
            guard let screen, screen.frame.maxY - screen.visibleFrame.maxY > 1,
                  let item = statusItem, item.isVisible, let window = item.button?.window else { return false }
            return window.isVisible && window.frame.intersects(screen.frame)
        }
        toolOverlay.measure = { [weak self] in self?.start(mode: $0) }
        toolOverlay.activateTool = { [weak self] in self?.activateDesignTool($0) }
        toolOverlay.activateScreen = { [weak self] in self?.activateDesignTool(.screens, screenTemplate: $0) }
        toolOverlay.showText = { [weak self] palette in
            guard let self else { return }
            overlay.stop()
            textInspector.show(below: palette)
        }
        toolOverlay.beforeInspecting = { [weak self] in
            self?.overlay.stop()
            DesignTools.shared.editing = false
        }
        toolOverlay.onVisibilityChanged = { [weak self] in self?.updateToolOverlayMenu() }
        overlay.onActivationChanged = { [weak self] active in
            self?.toolOverlay.measurementChanged(active)
            self?.measurementBlocksEscape = active
            self?.updateEscapeShortcut()
        }
        buildMenus()
        toolOverlay.restore()
        // Creating a status item can synchronously change its autosaved visibility defaults.
        // Observe only once the item and menus are ready.
        NotificationCenter.default.addObserver(self, selector: #selector(preferencesChanged),
                                               name: UserDefaults.didChangeNotification, object: nil)
        preferencesChanged()
        let runtime = Bundle.main.object(forInfoDictionaryKey: "SchnapsBuildConfiguration") as? String == "release" ? "release" : "debug"
        updaterController.updater.httpHeaders = [
            "X-Analytics-Excluded": UserDefaults.standard.bool(forKey: "SchnapsAnalyticsExcluded") ? "1" : "0",
            "X-Schnaps-Client": "macos-updater",
            "X-Schnaps-App-Version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
            "X-Schnaps-Runtime": runtime
        ]
        if ReleaseUpdates.enabled { updaterController.startUpdater() }
        installHotKey()
        Publishers.CombineLatest(DesignTools.shared.$crosshair, DesignTools.shared.$loupe)
            .sink { [weak self] crosshair, loupe in
                self?.floatingToolsActive = crosshair || loupe
                self?.updateEscapeShortcut()
            }.store(in: &escapeSubscriptions)
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] _ in
                // Let AppKit finish transferring key-window ownership first.
                DispatchQueue.main.async { self?.updateEscapeShortcut() }
            }.store(in: &escapeSubscriptions)
        }
        ShortcutSettings.shared.onChange = { [weak self] in
            guard let self else { return }
            if !recordingShortcut { refreshHotKeys() }
            buildMenus()
        }
        ShortcutSettings.shared.onRecordingChanged = { [weak self] recording in
            self?.recordingShortcut = recording
            if recording { self?.removeHotKeys() } else { self?.refreshHotKeys() }
            self?.updateEscapeShortcut()
        }
        ShortcutSettings.shared.checkAvailability = { [registerShortcut] binding in
            guard let unregister = registerShortcut(binding, 100) else { return false }
            unregister()
            return true
        }
        let launchEvent = NSAppleEventManager.shared().currentAppleEvent
        let launchedAtLogin = launchEvent?.eventID == kAEOpenApplication
            && launchEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !launchedAtLogin && !toolOverlay.isEnabled { showSettings() }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func updateMenuBar(_ state: MenuBarIconState, notice: MeasurementNotice?) {
        guard let statusItem, let button = statusItem.button else { return }
        let image = MenuBarIcon.image(for: state)
        let title = notice?.title ?? (state.isMeasuring ? L(state.title, compact: true) : "")
        button.image = image
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        button.cell?.lineBreakMode = .byTruncatingTail
        button.title = title
        // Keep the click target and neighbouring items still as messages come and go.
        statusItem.length = title.isEmpty ? NSStatusItem.variableLength : image.size.width + 124
        let name = ReleaseUpdates.enabled ? "Schnaps" : "SchnapsDebug"
        // A menu bar tooltip can become part of the frozen screen capture.
        let tool = L(state.title)
        let detail = notice?.detail
        button.setAccessibilityLabel([name, tool, detail == tool ? nil : detail].compactMap { $0 }.joined(separator: " — "))
    }

    private func updateActivity() {
        let canvas = overlay.activeCanvas
        measureItem.title = L(canvas == nil ? "Start Measuring" : "Stop Measuring")
        measureItem.action = canvas == nil ? #selector(startDefaultTool) : #selector(stopMeasuring)
        activityItem.isHidden = canvas == nil
        guard let canvas else {
            activityItem.view = nil
            return
        }
        let view = MeasurementStatusView(mode: canvas.mode, settings: canvas.statusSettings,
                                         reading: canvas.statusReading, notice: menuBarStatus.lastNotice)
        let header = NSHostingView(rootView: view)
        header.setFrameSize(header.fittingSize)
        activityItem.view = header
    }

    private var menuLanguage: String?
    private var menuShowsAllTools: Bool?

    private func buildMenus() {
        guard let statusItem else { return }
        toolOverlayMenuItems.removeAll()
        let menu = NSMenu()
        menu.delegate = self
        activityItem = NSMenuItem()
        activityItem.isHidden = true
        menu.addItem(activityItem)
        measureItem = item("Start Measuring", action: #selector(startDefaultTool), key: "")
        menu.addItem(measureItem)
        menu.addItem(.separator())
        menu.addItem(shortcutItem(.dimensions, action: #selector(findDimensions)))
        menu.addItem(shortcutItem(.area, action: #selector(measureArea)))
        menu.addItem(.separator())
        menu.addItem(toolOverlayMenuItem())
        if UserDefaults.standard.bool(forKey: PreferenceKey.showAllMenuBarTools) {
            addDesignToolLaunchers(to: menu)
            menu.addItem(designToolsMenu(includeLaunchers: false))
        } else {
            menu.addItem(designToolsMenu())
        }
        menu.addItem(item("Remove All Rulers & Guides", action: #selector(removeRulersAndGuides), key: ""))
        menu.addItem(toleranceMenuItem())
        menu.addItem(.separator())
        menu.addItem(item("Settings…", action: #selector(showSettings), key: ","))
        menu.addItem(updateMenuItem())
        menu.addItem(.separator())
        menu.addItem(item("Quit Schnaps", action: #selector(quit), key: "q"))
        statusItem.menu = menu
        let mainMenu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(item("About Schnaps", action: #selector(about), key: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Settings…", action: #selector(showSettings), key: ","))
        appMenu.addItem(toolOverlayMenuItem())
        appMenu.addItem(designToolsMenu())
        appMenu.addItem(toleranceMenuItem())
        appMenu.addItem(.separator())
        appMenu.addItem(updateMenuItem())
        appMenu.addItem(.separator())
        appMenu.addItem(item("Quit Schnaps", action: #selector(quit), key: "q"))
        let editMenu=NSMenu(title:"Edit")
        for (title,action,key) in [("Undo","undo:","z"),("Redo","redo:","Z"),("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")] {
            let entry=NSMenuItem(title:title,action:Selector(action),keyEquivalent:key.lowercased())
            entry.keyEquivalentModifierMask=key=="Z" ? [.command,.shift]:[.command]
            editMenu.addItem(entry)
        }
        editMenu.addItem(.separator())
        for (title,key,tag) in [("Find…","f",1),("Find Next","g",2),("Find Previous","G",3)] {
            let entry=NSMenuItem(title:title,action:#selector(NSTextView.performFindPanelAction(_:)),keyEquivalent:key.lowercased())
            entry.keyEquivalentModifierMask=key=="G" ? [.command,.shift]:[.command];entry.tag=tag
            editMenu.addItem(entry)
        }
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)
        let fileMenu = NSMenu(title: L("File"))
        fileMenu.addItem(withTitle: L("Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let fileItem = NSMenuItem()
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)
        let editItem=NSMenuItem();editItem.submenu=editMenu;mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }

    @objc private func preferencesChanged() {
        // AppKit visibility/policy setters can post another defaults notification inline.
        guard !applyingPreferences, let statusItem else { return }
        applyingPreferences = true
        defer { applyingPreferences = false }
        updateDockVisibility()
        let showMenuBar = UserDefaults.standard.bool(forKey: PreferenceKey.showMenuBar)
        if statusItem.isVisible != showMenuBar {
            statusItem.isVisible = showMenuBar
            if overlay.isActive { toolOverlay.measurementChanged(true) }
        }
        NSApp.appearance = MeasurementPreferences.appearance
        let language = UserDefaults.standard.string(forKey: PreferenceKey.language) ?? "system"
        let showAllTools = UserDefaults.standard.bool(forKey: PreferenceKey.showAllMenuBarTools)
        if language != menuLanguage || showAllTools != menuShowsAllTools {
            menuLanguage = language
            menuShowsAllTools = showAllTools
            buildMenus()
            settingsWindow?.title = L("Schnaps Settings")
            updateMenuBar(menuBarStatus.state, notice: menuBarStatus.notice)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if overlay.isActive { return true }
        showSettings()
        return true
    }

    @objc private func updateDockVisibility() {
        DockVisibility.update()
    }

    private func toolOverlayMenuItem() -> NSMenuItem {
        let entry = item("Tool Overlay", action: #selector(toggleToolOverlay), key: "")
        entry.state = toolOverlay.isEnabled ? .on : .off
        toolOverlayMenuItems.append(entry)
        return entry
    }
    private func updateToolOverlayMenu() {
        for item in toolOverlayMenuItems { item.state = toolOverlay.isEnabled ? .on : .off }
    }
    @objc private func toggleToolOverlay() { toolOverlay.toggle() }

    private func addDesignToolLaunchers(to menu: NSMenu) {
        for index in DesignTool.allCases.indices {
            let entry = shortcutItem(ShortcutAction(rawValue: UInt32(index + 3))!, action: #selector(launchDesignTool(_:)))
            entry.tag = index
            if DesignTool.allCases[index] == .screens {
                let screens = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
                entry.title = L("Add Standard Phone")
                screens.submenu = ScreenTemplateMenu.make(
                    target: self, action: #selector(launchScreenTemplate(_:)), defaultItem: entry)
                menu.addItem(screens)
            } else {
                menu.addItem(entry)
            }
        }
    }

    private func designToolsMenu(includeLaunchers: Bool = true) -> NSMenuItem {
        let parent = NSMenuItem(title: "Design Tools", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        if includeLaunchers {
            addDesignToolLaunchers(to: menu)
            menu.addItem(.separator())
        }
        menu.addItem(item("Image & Window Preview…", action:#selector(showImagePreview), key:""))
        menu.addItem(item("Responsive Web Preview…", action:#selector(showBrowserPreview), key:""))
        menu.addItem(item("Text Inspector…", action: #selector(showTextTools), key: ""))
        menu.addItem(item("Tool Inspector…", action: #selector(editDesignTools), key: ""))
        menu.addItem(shortcutItem(.edit, action: #selector(editOnScreen)))
        menu.addItem(shortcutItem(.hide, action: #selector(hideDesignTools)))
        menu.addItem(shortcutItem(.copyColor, action: #selector(copySampledColor)))
        menu.addItem(.separator())
        menu.addItem(item("Remove All Rulers & Guides", action: #selector(removeRulersAndGuides), key: ""))
        menu.addItem(item("Remove All Markers", action: #selector(removeAllMarkers), key: ""))
        parent.submenu = menu; return parent
    }
    @objc private func launchDesignTool(_ sender: NSMenuItem) {
        guard DesignTool.allCases.indices.contains(sender.tag) else { return }
        activateDesignTool(DesignTool.allCases[sender.tag])
    }
    @objc private func launchScreenTemplate(_ sender: NSMenuItem) {
        guard let template = sender.representedObject as? ScreenTemplate else { return }
        activateDesignTool(.screens, screenTemplate: template)
    }
    private func activateDesignTool(_ tool: DesignTool, screenTemplate: ScreenTemplate = .standardPhone) {
        overlay.stop()
        designTools.activate(tool, screenTemplate: screenTemplate)
    }
    @objc private func editDesignTools() { toolOverlay.inspect() }
    @objc private func showImagePreview() { overlay.stop(); ImagePreview.shared.show() }
    @objc private func showBrowserPreview() { overlay.stop(); BrowserPreview.shared.show() }
    @objc private func showTextTools() { overlay.stop(); textInspector.show() }
    @objc private func editOnScreen() {
        overlay.stop()
        if !DesignTools.shared.isActive { DesignTools.shared.visible=true };DesignTools.shared.editing.toggle()
    }
    @objc private func copySampledColor() { DesignTools.shared.copyColor() }
    @objc private func removeRulersAndGuides() { DesignTools.shared.removeAllMarkers(rulersAndGuidesOnly: true) }
    @objc private func removeAllMarkers() { DesignTools.shared.removeAllMarkers() }
    @objc private func hideDesignTools() { DesignTools.shared.hide() }

    private func toleranceMenuItem() -> NSMenuItem {
        let parent = NSMenuItem(title: L("Color Tolerance"), action: nil, keyEquivalent: "")
        let menu = NSMenu(title: L("Color Tolerance"))
        menu.delegate = self
        for preset in TolerancePreset.allCases {
            let entry = item(preset.title, action: #selector(selectTolerance(_:)), key: "")
            entry.tag = preset.rawValue
            menu.addItem(entry)
        }
        menuNeedsUpdate(menu)
        parent.submenu = menu
        return parent
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === statusItem?.menu {
            updateActivity()
            return
        }
        let value = MeasurementPreferences.selectedTolerance.rawValue
        for entry in menu.items { entry.state = entry.tag == value ? .on : .off }
    }

    @objc private func selectTolerance(_ sender: NSMenuItem) {
        if let preset = TolerancePreset(rawValue: sender.tag) { MeasurementPreferences.selectTolerance(preset) }
    }

    private func updateMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: L("Check for Updates…"), action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        item.target = ReleaseUpdates.enabled ? updaterController : nil
        if !ReleaseUpdates.enabled {
            item.action = nil
            item.isEnabled = false
        }
        return item
    }

    private func shortcutItem(_ action: ShortcutAction, action selector: Selector) -> NSMenuItem {
        let binding = ShortcutSettings.shared.binding(for: action)
        return item(action.title, action: selector, key: binding.enabled ? binding.key : "", modifiers: binding.flags)
    }

    private func item(_ title: String, action: Selector, key: String, modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: L(title), action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        return item
    }

    @objc func startDefaultTool() {
        start(mode: MeasurementMode(rawValue: UserDefaults.standard.string(forKey: PreferenceKey.defaultTool) ?? "") ?? .findDimensions)
    }

    @objc private func stopMeasuring() { overlay.stop() }
    @objc private func findDimensions() { start(mode: .findDimensions) }
    @objc private func measureArea() { start(mode: .area) }

    private func start(mode: MeasurementMode) {
        guard !recordingPermission.requesting else { return }
        designTools.state.hide()
        recordingPermission.refresh()
        if mode == .findDimensions && !recordingPermission.granted {
            showSettings()
            let alert = NSAlert()
            alert.messageText = L("Allow Screen Recording to Find Dimensions")
            alert.informativeText = L("Schnaps uses a still image of your screen to find edges. Allow access, or measure an area manually.")
            alert.addButton(withTitle: L(recordingPermission.hasRequested ? "Open Settings…" : "Allow Screen Recording…"))
            alert.addButton(withTitle: L("Measure Area"))
            alert.addButton(withTitle: L("Cancel"))
            let response = presentAlert(alert)
            if response == .alertFirstButtonReturn {
                if recordingPermission.hasRequested {
                    recordingPermission.openSettings()
                } else {
                    overlay.requestDimensions(using: recordingPermission)
                }
                return
            }
            guard response == .alertSecondButtonReturn else { return }
            overlay.toggle(mode: .area)
            return
        }
        overlay.toggle(mode: mode)
    }

    @objc private func screensChanged() {
        // Only an existing canvas has stale geometry. A pending permission
        // request builds its windows from the current screens on activation.
        if overlay.isActive { overlay.stop() }
    }
    @objc private func about() {
        settingsNavigation.pane = .about
        showSettings()
    }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func showSettings() {
        DesignTools.shared.editing=false
        overlay.stop()
        if settingsWindow == nil {
            let window = AppWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = L("Schnaps Settings")
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.minSize = NSSize(width: 720, height: 500)
            window.setFrameAutosaveName("SchnapSettings")
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: SettingsView(
                navigation: settingsNavigation, updates: UpdateSettings(updater: updaterController.updater, channels: updateChannels),
                recordingPermission: recordingPermission))
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func installHotKey() {
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard let event, GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr else {
                return OSStatus(eventNotHandledErr)
            }
            guard id.signature == 0x5343484E else { return OSStatus(eventNotHandledErr) }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            MainActor.assumeIsolated {
                let delegate = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
                delegate.handleHotKey(id.id, pressed: pressed)
            }
            return noErr
        }, eventTypes.count, &eventTypes, pointer, &handler)
        refreshHotKeys()
    }

    func handleHotKey(_ id: UInt32, pressed: Bool) {
        // A Carbon event may already be queued when the recorder unregisters the shortcuts.
        guard !recordingShortcut else { return }
        if id == FloatingToolEscapeShortcut.identifier {
            floatingEscape.handle(pressed: pressed)
            return
        }
        guard pressed, let action = ShortcutAction(rawValue: id) else { return }
        switch action {
        case .area: start(mode: .area)
        case .dimensions: start(mode: .findDimensions)
        case .ruler, .guides, .frames, .overlay, .screens, .loupe, .crosshair:
            activateDesignTool(DesignTool.allCases[Int(action.rawValue - ShortcutAction.ruler.rawValue)])
        case .edit: editOnScreen()
        case .hide: hideDesignTools()
        case .copyColor: copySampledColor()
        }
    }

    private func updateEscapeShortcut() {
        // Settings, popovers, shortcut recording, and measurement canvases retain Escape.
        let otherWindowHasFocus = NSApp.keyWindow.map { !($0 is DesignPanel) } ?? false
        floatingEscape.update(active: floatingToolsActive,
            blocked: measurementBlocksEscape || recordingShortcut || otherWindowHasFocus)
    }

    private func removeHotKeys() {
        for unregister in removeRegistrations { unregister() }
        removeRegistrations.removeAll()
    }
    private func refreshHotKeys() {
        removeHotKeys()
        var errors: [String] = []
        for action in ShortcutAction.allCases {
            let binding = ShortcutSettings.shared.binding(for: action)
            guard binding.enabled else { continue }
            if let unregister = registerShortcut(binding, action.rawValue) { removeRegistrations.append(unregister) }
            else { errors.append("\(action.title): \(binding.label) is in use by macOS or another app.") }
        }
        ShortcutSettings.shared.registrationErrors = errors
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        overlay.stop()
        toolOverlay.prepareToTerminate()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusSubscription = nil
        menuBarStatus.clearNotice()
        floatingEscape.update(active: false, blocked: false)
        NotificationCenter.default.removeObserver(self)
        removeHotKeys()
        if let handler { RemoveEventHandler(handler) }
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
        ShortcutSettings.shared.onChange = nil
        ShortcutSettings.shared.onRecordingChanged = nil
        ShortcutSettings.shared.checkAvailability = nil
        designTools.stop()
    }
}
