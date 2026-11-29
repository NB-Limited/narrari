import Foundation
import NarrariKit
import Synchronization

// A UserDefaults suite of its own per test, never the app's domain. An absolute path keeps its file
// in the test's folder, out of ~/Library/Preferences, so it goes with the folder.
final class ThrowawaySettings: @unchecked Sendable {
    let defaults: SuiteWithArguments
    let store: SettingsStore
    private let folder = TemporaryFolder()

    // Launch arguments stand above the suite, as `open --args -key value` does, so no write in the test changes them.
    init(arguments: [String: String] = [:]) {
        defaults = SuiteWithArguments(suiteName: folder.url.appending(path: "settings").path, arguments: arguments)!
        store = SettingsStore(defaults: defaults)
    }

    // What a page reads the settings through, over the same suite.
    @MainActor
    var mirror: SettingsMirror { SettingsMirror(store) }
}

final class SuiteWithArguments: UserDefaults, @unchecked Sendable {
    let writes = Mutex(0)
    private let arguments: [String: String]

    init?(suiteName: String, arguments: [String: String]) {
        self.arguments = arguments
        super.init(suiteName: suiteName)
    }

    override func object(forKey key: String) -> Any? {
        arguments[key] ?? super.object(forKey: key)
    }

    override func set(_ value: Any?, forKey key: String) {
        writes.withLock { $0 += 1 }
        super.set(value, forKey: key)
    }
}
