import CraCore
import Foundation
import Testing

struct VerificationCodeBarTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2564"))
    func theBarShowsUntilItIsTurnedOff() throws {
        #expect(AppSettings().showVerificationCodeBar)
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(settings.showVerificationCodeBar, "a settings file from before the switch keeps the bar")
        settings.showVerificationCodeBar = false
        #expect(try !JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)).showVerificationCodeBar)
    }
}
