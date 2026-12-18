import ArgumentParser

struct DeleteUnusedAssetsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "delete-unused-assets",
        abstract: "Delete Asset Library images and videos that have no placements."
    )

    @OptionGroup
    var common: CommonOptions

    mutating func run() async throws {
        let worker = try DeleteUnusedAssetsWorker(
            service: common.service(),
            appID: common.appID
        )
        try await worker.run()
    }
}
