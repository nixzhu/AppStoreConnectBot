import ArgumentParser
import Bagbutik

enum BuildPlatform: String, CaseIterable, ExpressibleByArgument {
    case iOS
    case macOS

    var ascPlatform: Platform {
        switch self {
        case .iOS:
            .iOS
        case .macOS:
            .macOS
        }
    }
}

struct SubmitBuildToExternalGroupCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "submit-build-to-external-group"
    )

    @OptionGroup
    var common: CommonOptions

    @Option(name: .long, help: "Build Version")
    var buildVersion: String

    @Option(
        name: .long,
        parsing: .upToNextOption,
        help: "Platforms to submit (iOS, macOS). Omit to submit the latest build of any platform."
    )
    var platform: [BuildPlatform] = []

    @Option(name: .long, help: "Group Name")
    var groupName: String

    @Option(name: .long, help: "What's New")
    var whatsNew: String

    @Option(name: .long, help: "Wait Seconds")
    var waitSeconds: Double = 0

    @Option(name: .long, help: "Max Retries")
    var maxRetries: Int = 10

    @Flag(name: .long, help: "Show verbose output")
    var verbose = false

    mutating func run() async throws {
        if waitSeconds > 0 {
            print("🍄 Wait \(waitSeconds) seconds…")
            try await Task.sleep(for: .seconds(waitSeconds))
        }

        let service = try common.service()

        var seen = Set<BuildPlatform>()
        let platforms = platform.filter { seen.insert($0).inserted }

        let worker = SubmitBuildToExternalGroupWorker(
            service: service,
            appID: common.appID,
            buildVersion: buildVersion,
            platforms: platforms,
            groupName: groupName,
            whatsNew: whatsNew,
            maxRetries: maxRetries,
            verbose: verbose
        )

        try await worker.run()
    }
}
