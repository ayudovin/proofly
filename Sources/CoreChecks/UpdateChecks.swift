import Foundation
import ProoflyCore

func checkUpdates() {
    let strict: [String: Any] = [
        "SUPublicEDKey": Data(repeating: 7, count: 32).base64EncodedString(),
        "SUFeedURL": "https://github.com/ayudovin/proofly/releases/latest/download/appcast.xml",
        "SUVerifyUpdateBeforeExtraction": true, "SURequireSignedFeed": true, "SURequireFeedBundleIdentifier": true,
        "SUSignedFeedFailureExpirationInterval": 0, "SUAllowsAutomaticUpdates": false, "SUAllowsPackageUpdates": false,
    ]
    /// `NSNull` removes a setting.
    func allowed(_ changes: [String: Any]) -> Bool {
        var info = strict
        for (key, value) in changes { info[key] = value is NSNull ? nil : value }
        return UpdateRules.allowUpdates(info)
    }
    check("updates are on with a public key and strict settings", allowed([:]))
    check("updates are off without any settings", !UpdateRules.allowUpdates([:]))
    check("updates are off without a usable public key",
          !allowed(["SUPublicEDKey": NSNull()]) && !allowed(["SUPublicEDKey": ""]) && !allowed(["SUPublicEDKey": "c2hvcnQ="]))
    check("updates are off if any strict setting is missing or reversed", strict.keys.filter { $0 != "SUPublicEDKey" && $0 != "SUFeedURL" }.allSatisfy {
        !allowed([$0: NSNull()]) && !allowed([$0: $0 == "SUSignedFeedFailureExpirationInterval" ? 1 : !(strict[$0] as! Bool)])
    })
    check("updates are off if the app answers for the user or offers a system profile",
          !allowed(["SUEnableAutomaticChecks": true]) && !allowed(["SUEnableAutomaticChecks": false]) && !allowed(["SUEnableSystemProfiling": true]))
    check("the feed needs HTTPS, except from this Mac",
          !allowed(["SUFeedURL": NSNull()]) && !allowed(["SUFeedURL": "http://example.com/appcast.xml"]) && !allowed(["SUFeedURL": "https:///appcast.xml"])
              && !allowed(["SUFeedURL": "http://127.0.0.1.example.com/appcast.xml"]) && allowed(["SUFeedURL": "http://127.0.0.1:8000/appcast.xml"]))

    let quiet = UpdateMenu.items(available: nil, canCheck: true, automatic: false)
    check("the menu offers a check and the switch", quiet.map(\.title) == ["Check for Updates…", "Check for Updates Automatically"]
        && quiet.map(\.isOn) == [false, false] && quiet.allSatisfy(\.isEnabled))
    let found = UpdateMenu.items(available: "0.4", canCheck: false, automatic: true)
    check("the menu shows an available update first", found.first == .init(title: "Update Available: Proofly 0.4…", action: .showUpdate)
        && found.map(\.isEnabled) == [true, false, true] && found.last?.isOn == true)
}
