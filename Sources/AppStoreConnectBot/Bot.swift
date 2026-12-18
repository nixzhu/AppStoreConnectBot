import ArgumentParser

@main
struct Bot: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        subcommands: [
            DeleteUnusedAssetsCommand.self,
            PrepareVersionCommand.self,
            SubmitBuildToExternalGroupCommand.self,
            UploadBuildCommand.self,
        ]
    )
}
