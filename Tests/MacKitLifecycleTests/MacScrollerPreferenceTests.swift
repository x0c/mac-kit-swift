import Foundation
import Testing
@testable import MacKitLifecycle

@Suite("MacScrollerPreference")
struct MacScrollerPreferenceTests {
    @Test("install sets AppleShowScrollBars to WhenScrolling in argument domain")
    func installSetsArgumentDomain() {
        let suite = UserDefaults(suiteName: "MacScrollerPreferenceTests.\(UUID().uuidString)")!
        MacScrollerPreference.install(userDefaults: suite)
        let domain = suite.volatileDomain(forName: UserDefaults.argumentDomain)
        #expect(domain["AppleShowScrollBars"] as? String == "WhenScrolling")
    }
}
