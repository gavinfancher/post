import Testing
@testable import Post

@MainActor @Suite struct SettingsTests {
    /// How many emails fit is a guess, so it's a round number, and each size holds twice the one before.
    @Test(arguments: [(29_530.0, ["30k", "60k", "120k", "240k", "480k", "960k"]),
                      (41_000.0, ["40k", "80k", "160k", "320k", "640k", "1.3M"]),
                      (830.0, ["800", "1.6k", "3.2k", "6.4k", "13k", "26k"])])
    func emailEstimatesAreRound(fits: Double, shown: [String]) {
        let least = SizeTiers.tiers[0]
        #expect(SizeTiers.tiers.map { SizeTiers.short(SizeTiers.round(fits) * Double($0 / least)) } == shown)
    }
}
