import Foundation
import ArgumentParser

struct UploadBuildCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "upload-build",
        abstract: "Archive a Release build and upload it to App Store Connect."
    )

    @OptionGroup
    var auth: AuthOptions

    @Option(name: .long, help: "Team ID")
    var teamID: String

    @Option(name: .long, help: "Scheme")
    var scheme: String

    @Option(name: .long, help: "Workspace. Defaults to <scheme>.xcworkspace.")
    var workspace: String?

    @Option(
        name: .long,
        parsing: .upToNextOption,
        help: "Platforms to archive (iOS, macOS). Omit to archive iOS, then macOS."
    )
    var platform: [AppPlatform] = []

    @Option(name: .long, help: "Build Directory")
    var buildDirectory: String = "build"

    @Option(
        name: .long,
        help: "CloudKit container environment (Development, Production). Omit to leave it unset."
    )
    var icloudContainerEnvironment: ICloudContainerEnvironment?

    func validate() throws {
        let keyURL = auth.privateKeyURL
        var keyIsDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: keyURL.path, isDirectory: &keyIsDirectory),
              !keyIsDirectory.boolValue
        else {
            throw ValidationError("API key not found: `\(keyURL.path)`.")
        }

        let workspace = resolvedWorkspace
        var workspaceIsDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: workspace, isDirectory: &workspaceIsDirectory),
              workspaceIsDirectory.boolValue
        else {
            throw ValidationError("Workspace not found: `\(workspace)`.")
        }
    }

    mutating func run() async throws {
        let worker = UploadBuildWorker(
            keyID: auth.keyID,
            issuerID: auth.issuerID,
            privateKeyPath: auth.privateKeyURL.path,
            teamID: teamID,
            scheme: scheme,
            workspace: resolvedWorkspace,
            buildDirectory: buildDirectory,
            platforms: selectedPlatforms,
            icloudContainerEnvironment: icloudContainerEnvironment
        )

        try await worker.run()
    }

    private var resolvedWorkspace: String {
        workspace ?? "\(scheme).xcworkspace"
    }

    private var selectedPlatforms: [AppPlatform] {
        var seen = Set<AppPlatform>()
        let requested = platform.filter { seen.insert($0).inserted }
        return requested.isEmpty ? [.iOS, .macOS] : requested
    }
}
