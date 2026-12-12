import Foundation
import ArgumentParser
import Bagbutik

struct CommonOptions: ParsableArguments {
    @OptionGroup
    var auth: AuthOptions

    @Option(name: .long, help: "App ID")
    var appID: String

    func service() throws -> BagbutikService {
        // swiftformat:disable acronyms
        try .init(
            jwt: .init(
                keyId: auth.keyID,
                issuerId: auth.issuerID,
                privateKeyPath: auth.privateKeyPath
            ),
            fetchData: { request, delegate in
                try await URLSession.shared.data(for: request, delegate: delegate)
            }
        )
        // swiftformat:enable acronyms
    }
}
