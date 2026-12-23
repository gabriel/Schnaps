import Foundation
import MeasurementCore
import Sparkle
import Testing

@testable import Schnaps

@MainActor @Test func betaOptInSurvivesReceivingAStableBuild() {
    let name = "SchnapsChannelTests.\(UUID().uuidString)"
    // Use an isolated suite; never change the installed app's preferences.
    let isolated = UserDefaults(suiteName: name)!
    defer { isolated.removePersistentDomain(forName: name) }
    let beta = UpdateChannelSettings(defaults: isolated, bundledChannel: "beta")
    #expect(beta.channel == .beta)
    let stable = UpdateChannelSettings(defaults: isolated, bundledChannel: "stable")
    #expect(stable.channel == .beta)
    stable.channel = .stable
    let nextBeta = UpdateChannelSettings(defaults: isolated, bundledChannel: "beta")
    #expect(nextBeta.channel == .stable)
}


@MainActor @Test func stoppedUpdaterReportsInitialStateWithoutCheckingForUpdates() throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let channels = UpdateChannelSettings(defaults: defaults, bundledChannel: "stable")
    let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: channels,
                                                  userDriverDelegate: nil)
    let updater = controller.updater
    let model = UpdateSettings(updater: updater, channels: channels, supportsUpdates: true)
    #expect(model.canCheckForUpdates == updater.canCheckForUpdates)
    #expect(model.allowsAutomaticUpdates == updater.allowsAutomaticUpdates)
    #expect(model.automaticallyChecksForUpdates == updater.automaticallyChecksForUpdates)
    #expect(model.automaticallyDownloadsUpdates == updater.automaticallyDownloadsUpdates)
    #expect(channels.allowedChannels(for: updater).isEmpty)
    channels.channel = .beta
    #expect(channels.allowedChannels(for: updater) == ["beta"])
}
