import Foundation
import Combine
import Sparkle
import MeasurementCore

enum ReleaseUpdates {
    static let enabled = supports(
        configuration: Bundle.main.object(forInfoDictionaryKey: "SchnapsBuildConfiguration") as? String,
        bundleIdentifier: Bundle.main.bundleIdentifier)

    static func supports(configuration: String?, bundleIdentifier: String?) -> Bool {
        configuration == "release" && bundleIdentifier == "com.gabrielhandford.Schnap"
    }
}

@MainActor
protocol UpdateService: AnyObject {
    var automaticallyChecksForUpdates: Bool { get set }
    var automaticallyDownloadsUpdates: Bool { get set }
    var changes: AnyPublisher<Void, Never> { get }
    var canCheckForUpdates: Bool { get }
    var allowsAutomaticUpdates: Bool { get }
    func resetUpdateCycleAfterShortDelay()
    func checkForUpdates()
}

extension SPUUpdater: UpdateService {
    var changes: AnyPublisher<Void, Never> {
        Publishers.Merge4(
            publisher(for: \.canCheckForUpdates).map { _ in () },
            publisher(for: \.allowsAutomaticUpdates).map { _ in () },
            publisher(for: \.automaticallyChecksForUpdates).map { _ in () },
            publisher(for: \.automaticallyDownloadsUpdates).map { _ in () }
        ).eraseToAnyPublisher()
    }
}

@MainActor
final class UpdateSettings: ObservableObject {
    let supportsUpdates: Bool
    private var observation: AnyCancellable?
    private let updater: any UpdateService
    private let channels: UpdateChannelSettings
    @Published var channel: UpdateChannel {
        didSet {
            guard channels.channel != channel else { return }
            channels.channel = channel
            if supportsUpdates { updater.resetUpdateCycleAfterShortDelay() }
        }
    }
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var allowsAutomaticUpdates = false
    @Published var automaticallyChecksForUpdates: Bool {
        didSet {
            if supportsUpdates && updater.automaticallyChecksForUpdates != automaticallyChecksForUpdates {
                updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
            }
        }
    }
    @Published var automaticallyDownloadsUpdates: Bool {
        didSet {
            if supportsUpdates && updater.automaticallyDownloadsUpdates != automaticallyDownloadsUpdates {
                updater.automaticallyDownloadsUpdates = automaticallyDownloadsUpdates
            }
        }
    }

    init(updater: any UpdateService, channels: UpdateChannelSettings,
         supportsUpdates: Bool = ReleaseUpdates.enabled) {
        self.supportsUpdates = supportsUpdates
        self.updater = updater
        self.channels = channels
        channel = channels.channel
        automaticallyChecksForUpdates = supportsUpdates && updater.automaticallyChecksForUpdates
        automaticallyDownloadsUpdates = supportsUpdates && updater.automaticallyDownloadsUpdates
        guard supportsUpdates else { return }
        // Observe Sparkle's own preferences, including changes made in its update dialogs.
        canCheckForUpdates = updater.canCheckForUpdates
        allowsAutomaticUpdates = updater.allowsAutomaticUpdates
        observation = updater.changes.sink { [weak self] in
            guard let self else { return }
            self.canCheckForUpdates = updater.canCheckForUpdates
            self.allowsAutomaticUpdates = updater.allowsAutomaticUpdates
            self.automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
            self.automaticallyDownloadsUpdates = updater.automaticallyDownloadsUpdates
        }
    }

    func checkForUpdates() {
        guard supportsUpdates, canCheckForUpdates else { return }
        updater.checkForUpdates()
    }
}
