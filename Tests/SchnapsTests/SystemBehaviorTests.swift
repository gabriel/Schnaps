import AppKit
import Combine
import MeasurementCore
import ServiceManagement
import Testing
@testable import Schnaps

@MainActor
final class MockScreenAccess {
    var allowed = false
    private(set) var checks = 0

    func preflight() -> Bool {
        checks += 1
        return allowed
    }
}

@MainActor
final class MockLoginService: LoginService {
    var status = SMAppService.Status.notRegistered
    var requiresApproval = false
    var fails = false

    func register() throws {
        if fails { throw CocoaError(.fileWriteNoPermission) }
        status = requiresApproval ? .requiresApproval : .enabled
    }

    func unregister() throws {
        if fails { throw CocoaError(.fileWriteNoPermission) }
        status = .notRegistered
    }
}

@MainActor
final class MockUpdater: UpdateService {
    let events = PassthroughSubject<Void, Never>()
    var changes: AnyPublisher<Void, Never> { events.eraseToAnyPublisher() }
    var automaticallyChecksForUpdates = true
    var automaticallyDownloadsUpdates = false
    var canCheckForUpdates = true
    var allowsAutomaticUpdates = true
    var resets = 0
    var checks = 0
    func resetUpdateCycleAfterShortDelay() { resets += 1 }
    func checkForUpdates() { checks += 1 }
}

@MainActor
struct SystemBehaviorTests {
    @Test func loginApprovalRevocationAndRetry() {
        let service = MockLoginService()
        let item = LoginItem(service: service)
        #expect(!item.enabled && !item.needsApproval)
        service.requiresApproval = true
        item.setEnabled(true)
        #expect(item.needsApproval && !item.enabled)
        service.status = .enabled
        item.refresh()
        #expect(item.enabled && !item.needsApproval)
        service.fails = true
        item.setEnabled(false)
        #expect(item.enabled && item.error != nil)
        service.fails = false
        item.setEnabled(false)
        #expect(!item.enabled && item.error == nil)
        service.status = .notFound
        service.fails = true
        item.setEnabled(true)
        #expect(item.error != nil && !item.enabled)
        service.fails = false
        service.requiresApproval = false
        item.setEnabled(true)
        #expect(item.enabled && item.error == nil)
    }

    @Test(arguments: [false, true])
    func updatesFollowExternalChangesAndDisabledBuilds(enabled: Bool) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = MockUpdater()
        let channels = UpdateChannelSettings(defaults: defaults, bundledChannel: "stable")
        let model = UpdateSettings(updater: service, channels: channels, supportsUpdates: enabled)
        #expect(model.automaticallyChecksForUpdates == enabled)
        #expect(model.canCheckForUpdates == enabled)
        model.checkForUpdates()
        #expect(service.checks == (enabled ? 1 : 0))
        model.channel = .beta
        model.channel = .beta
        #expect(service.resets == (enabled ? 1 : 0))
        model.automaticallyChecksForUpdates = false
        model.automaticallyDownloadsUpdates = true
        #expect(service.automaticallyChecksForUpdates == !enabled)
        #expect(service.automaticallyDownloadsUpdates == enabled)
        service.automaticallyChecksForUpdates = true
        service.automaticallyDownloadsUpdates = false
        service.canCheckForUpdates = false
        service.allowsAutomaticUpdates = false
        service.events.send()
        #expect(model.automaticallyChecksForUpdates == enabled)
        #expect(!model.canCheckForUpdates && !model.allowsAutomaticUpdates)
        model.checkForUpdates()
        #expect(service.checks == (enabled ? 1 : 0))
    }

    @Test(arguments: [false, true])
    func screenRecordingRequestsCoalesceAndPersist(allow: Bool) async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var granted = false
        var opened: [URL] = []
        var requests = 0
        let started = AsyncStream<Void>.makeStream()
        var gate: CheckedContinuation<Void, Never>?
        let permission = ScreenRecordingPermission(defaults: defaults, preflight: { granted },
            requestAccess: {
                requests += 1
                await withCheckedContinuation { gate = $0; started.continuation.yield() }
                if !allow { throw CocoaError(.userCancelled) }
                granted = true
            }, open: { opened.append($0) })
        #expect(permission.buttonTitle == "Allow Screen Recording…")
        let task = Task { await permission.request() }
        var iterator = started.stream.makeAsyncIterator()
        await iterator.next()
        #expect(permission.requesting)
        await permission.request()
        #expect(requests == 1)
        gate?.resume()
        await task.value
        #expect(!permission.requesting && permission.granted == allow)
        #expect(opened.isEmpty)
        let relaunched = ScreenRecordingPermission(defaults: defaults, preflight: { granted })
        #expect(relaunched.hasRequested && relaunched.granted == allow)
        #expect(relaunched.buttonTitle == "Open Screen Recording Settings…")
        permission.openSettings()
        #expect(opened.first?.absoluteString.hasSuffix("Privacy_ScreenCapture") == true)
        granted.toggle()
        relaunched.refresh()
        #expect(relaunched.granted != allow)
    }
}
