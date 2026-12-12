import ArgumentParser

@main
struct Bot: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        subcommands: [
            PrepareVersionCommand.self,
            SubmitBuildToExternalGroupCommand.self,
            UploadBuildCommand.self,
        ]
    )
}
