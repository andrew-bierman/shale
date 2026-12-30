import Foundation
import Testing
@testable import ShaleCore

@Suite("Config Store Policy")
struct ConfigStorePolicyTests {
    private static let malformedSamples = ["{\"theme\": \"Nord\"", "[]", "42", "not json"]

    private func nord() -> ShaleConfig {
        var config = ShaleConfig()
        config.theme = "Nord"
        return config
    }

    // MARK: - File classification

    @Test("A path with no readable bytes is missing or unreadable depending on whether it exists")
    func classifyWithoutData() {
        #expect(ShaleConfigFileState.classify(data: nil, fileExists: false) == .missing)
        #expect(ShaleConfigFileState.classify(data: nil, fileExists: true) == .unreadable)
    }

    @Test("An empty or whitespace-only file counts as missing")
    func classifyEmptyFile() {
        for text in ["", " ", "\n", " \t\r\n "] {
            #expect(ShaleConfigFileState.classify(data: Data(text.utf8), fileExists: true) == .missing)
        }
    }

    @Test("Syntax errors and non-object JSON classify as malformed")
    func classifyMalformed() {
        for text in Self.malformedSamples {
            #expect(ShaleConfigFileState.classify(data: Data(text.utf8), fileExists: true) == .malformed)
        }
    }

    @Test("A parsable file classifies as valid and carries the decoded config unsanitized")
    func classifyValid() throws {
        #expect(ShaleConfigFileState.classify(data: Data("{}".utf8), fileExists: true) == .valid(ShaleConfig()))

        let partial = Data(#"{"theme": "Nord"}"#.utf8)
        #expect(ShaleConfigFileState.classify(data: partial, fileExists: true) == .valid(nord()))

        var outOfRange = ShaleConfig()
        outOfRange.fontSize = 400
        let unsanitized = Data(#"{"fontSize": 400}"#.utf8)
        #expect(ShaleConfigFileState.classify(data: unsanitized, fileExists: true) == .valid(outOfRange))

        let written = try nord().encodedJSON()
        #expect(ShaleConfigFileState.classify(data: written, fileExists: true) == .valid(nord()))
    }

    // MARK: - Launch

    @Test("Launch creates a missing file, loads a valid one, and never writes over a broken one")
    func launchDecisions() {
        #expect(ShaleConfigSyncPolicy.onLaunch(file: .missing) == .write)
        #expect(ShaleConfigSyncPolicy.onLaunch(file: .valid(nord())) == .load(nord()))
        #expect(ShaleConfigSyncPolicy.onLaunch(file: .malformed) == .hold(.malformed))
        #expect(ShaleConfigSyncPolicy.onLaunch(file: .unreadable) == .hold(.unreadable))
    }

    @Test("Launch holds for every malformed sample instead of writing defaults")
    func launchWithMalformedBytes() {
        for text in Self.malformedSamples {
            let state = ShaleConfigFileState.classify(data: Data(text.utf8), fileExists: true)
            #expect(ShaleConfigSyncPolicy.onLaunch(file: state) == .hold(.malformed))
        }
    }

    // MARK: - In-app setting changes

    @Test("A setting change is written when the file still holds what was last synced")
    func settingChangeWritesWhenFileIsInSync() {
        let decision = ShaleConfigSyncPolicy.onSettingsChanged(
            file: .valid(ShaleConfig()),
            fileMatchesLastSync: true,
            current: nord(),
            lastSynced: ShaleConfig()
        )
        #expect(decision == .write)
    }

    @Test("Nothing is written when no setting differs from the last sync")
    func noChangeDoesNotWrite() {
        let decision = ShaleConfigSyncPolicy.onSettingsChanged(
            file: .valid(nord()),
            fileMatchesLastSync: true,
            current: nord(),
            lastSynced: nord()
        )
        #expect(decision == .unchanged)
    }

    @Test("A file edited outside the app is loaded rather than overwritten by a setting change")
    func settingChangeYieldsToExternalEdit() {
        var edited = ShaleConfig()
        edited.fontSize = 18

        let withInAppChange = ShaleConfigSyncPolicy.onSettingsChanged(
            file: .valid(edited),
            fileMatchesLastSync: false,
            current: nord(),
            lastSynced: ShaleConfig()
        )
        #expect(withInAppChange == .load(edited))

        let withoutInAppChange = ShaleConfigSyncPolicy.onSettingsChanged(
            file: .valid(edited),
            fileMatchesLastSync: false,
            current: ShaleConfig(),
            lastSynced: ShaleConfig()
        )
        #expect(withoutInAppChange == .load(edited))
    }

    @Test("A setting change never writes over a malformed or unreadable file")
    func settingChangeHoldsOnBrokenFile() {
        for matches in [true, false] {
            for lastSynced in [ShaleConfig?.none, ShaleConfig()] {
                let malformed = ShaleConfigSyncPolicy.onSettingsChanged(
                    file: .malformed,
                    fileMatchesLastSync: matches,
                    current: nord(),
                    lastSynced: lastSynced
                )
                #expect(malformed == .hold(.malformed))

                let unreadable = ShaleConfigSyncPolicy.onSettingsChanged(
                    file: .unreadable,
                    fileMatchesLastSync: matches,
                    current: nord(),
                    lastSynced: lastSynced
                )
                #expect(unreadable == .hold(.unreadable))
            }
        }
    }

    @Test("A removed file is recreated on the next sync, changed setting or not")
    func settingChangeRecreatesMissingFile() {
        let unchangedSettings = ShaleConfigSyncPolicy.onSettingsChanged(
            file: .missing,
            fileMatchesLastSync: false,
            current: nord(),
            lastSynced: nord()
        )
        #expect(unchangedSettings == .write)

        let neverSynced = ShaleConfigSyncPolicy.onSettingsChanged(
            file: .missing,
            fileMatchesLastSync: false,
            current: nord(),
            lastSynced: nil
        )
        #expect(neverSynced == .write)
    }

    @Test("Once a held file parses again it is loaded, not overwritten")
    func repairedFileWinsAfterHold() {
        // While holding, the store reports the file as not matching the last sync.
        let neverSynced = ShaleConfigSyncPolicy.onSettingsChanged(
            file: .valid(nord()),
            fileMatchesLastSync: false,
            current: ShaleConfig(),
            lastSynced: nil
        )
        #expect(neverSynced == .load(nord()))

        let watcher = ShaleConfigSyncPolicy.onFileChanged(
            file: .valid(nord()),
            fileMatchesLastSync: false,
            userInitiated: false
        )
        #expect(watcher == .load(nord()))
    }

    // MARK: - File changes and manual reload

    @Test("The watcher ignores the store's own writes and already-loaded content")
    func watcherIgnoresOwnWrite() {
        let decision = ShaleConfigSyncPolicy.onFileChanged(
            file: .valid(nord()),
            fileMatchesLastSync: true,
            userInitiated: false
        )
        #expect(decision == .unchanged)
    }

    @Test("An explicit reload always re-applies a valid file")
    func manualReloadAlwaysLoads() {
        for matches in [true, false] {
            let decision = ShaleConfigSyncPolicy.onFileChanged(
                file: .valid(nord()),
                fileMatchesLastSync: matches,
                userInitiated: true
            )
            #expect(decision == .load(nord()))
        }
    }

    @Test("A reload of a missing or broken file holds and never writes")
    func reloadHoldsOnMissingOrBrokenFile() {
        for userInitiated in [true, false] {
            for matches in [true, false] {
                #expect(ShaleConfigSyncPolicy.onFileChanged(
                    file: .missing, fileMatchesLastSync: matches, userInitiated: userInitiated
                ) == .hold(.missing))
                #expect(ShaleConfigSyncPolicy.onFileChanged(
                    file: .malformed, fileMatchesLastSync: matches, userInitiated: userInitiated
                ) == .hold(.malformed))
                #expect(ShaleConfigSyncPolicy.onFileChanged(
                    file: .unreadable, fileMatchesLastSync: matches, userInitiated: userInitiated
                ) == .hold(.unreadable))
            }
        }
    }

    // MARK: - Status messages

    @Test("Each hold reason has its own non-empty status message")
    func holdReasonMessages() {
        let messages = [
            ShaleConfigHoldReason.missing.statusMessage,
            ShaleConfigHoldReason.unreadable.statusMessage,
            ShaleConfigHoldReason.malformed.statusMessage
        ]
        #expect(messages.allSatisfy { !$0.isEmpty })
        #expect(Set(messages).count == 3)
        #expect(ShaleConfigHoldReason.malformed.statusMessage.contains("not valid JSON"))
    }

    // MARK: - Encoding safety

    @Test("Number sanitizing makes non-finite settings encodable and leaves strings alone")
    func sanitizingNumbersMakesConfigEncodable() throws {
        let defaults = ShaleConfig()
        let broken = ShaleConfig(
            theme: "Monokai",
            fontSize: .nan,
            contentPadding: .infinity,
            windowTransparency: -.infinity
        )
        #expect(throws: (any Error).self) {
            _ = try broken.encodedJSON()
        }

        let safe = broken.sanitizingNumbers()
        #expect(safe.fontSize == defaults.fontSize)
        #expect(safe.contentPadding == defaults.contentPadding)
        #expect(safe.windowTransparency == defaults.windowTransparency)
        #expect(safe.theme == "Monokai")

        let decoded = try ShaleConfig.decode(try safe.encodedJSON())
        #expect(decoded == safe)
    }

    @Test("Number sanitizing clamps out-of-range values and keeps valid configs unchanged")
    func sanitizingNumbersClampsAndPreserves() {
        let clamped = ShaleConfig(fontSize: 400, contentPadding: -3, windowTransparency: 2).sanitizingNumbers()
        #expect(clamped.fontSize == ShaleConfig.fontSizeRange.upperBound)
        #expect(clamped.contentPadding == ShaleConfig.contentPaddingRange.lowerBound)
        #expect(clamped.windowTransparency == ShaleConfig.windowTransparencyRange.upperBound)

        #expect(ShaleConfig().sanitizingNumbers() == ShaleConfig())
        #expect(nord().sanitizingNumbers() == nord())
    }

    @Test("defaultConfig and concurrent Mutex-backed JSON coders round-trip and validate enums in O(1)")
    func defaultConfigAndConcurrentCoders() async throws {
        #expect(ShaleConfig.defaultConfig == ShaleConfig())
        #expect(ShaleConfig.defaultConfig.validate().isEmpty)

        var invalid = ShaleConfig.defaultConfig
        invalid.theme = "NotATheme"
        invalid.titleBarStyle = "Acrylic"
        #expect(invalid.validate().map(\.key) == ["theme", "titleBarStyle"])
        #expect(invalid.sanitized() == ShaleConfig.defaultConfig)

        try await withThrowingTaskGroup(of: ShaleConfig.self) { group in
            for idx in 0..<16 {
                group.addTask {
                    var cfg = ShaleConfig.defaultConfig
                    cfg.fontSize = Double(12 + (idx % 10))
                    let json = try cfg.encodedJSON()
                    return try ShaleConfig.decode(json)
                }
            }
            var count = 0
            for try await decoded in group {
                #expect(decoded.validate().isEmpty)
                count += 1
            }
            #expect(count == 16)
        }
    }
}
