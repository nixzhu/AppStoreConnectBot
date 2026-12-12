import Foundation
import ArgumentParser

struct AuthOptions: ParsableArguments {
    @Option(name: .long, help: "Key ID")
    var keyID: String

    @Option(name: .long, help: "Issuer ID")
    var issuerID: String

    var privateKeyPath: String {
        "~/.private_keys/AuthKey_\(keyID).p8"
    }

    var privateKeyURL: URL {
        let expanded = NSString(string: privateKeyPath).expandingTildeInPath
        return URL(fileURLWithPath: expanded)
    }
}
