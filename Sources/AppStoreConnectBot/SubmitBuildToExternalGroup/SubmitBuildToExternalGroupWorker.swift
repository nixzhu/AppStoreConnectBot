import Foundation
import ArgumentParser
import Bagbutik
import CustomDump

actor SubmitBuildToExternalGroupWorker {
    private let service: BagbutikService
    private let appID: String
    private let buildVersion: String
    private let platforms: [BuildPlatform]
    private let groupName: String
    private let whatsNew: String
    private let maxRetries: Int
    private let verbose: Bool

    init(
        service: BagbutikService,
        appID: String,
        buildVersion: String,
        platforms: [BuildPlatform],
        groupName: String,
        whatsNew: String,
        maxRetries: Int,
        verbose: Bool
    ) {
        self.service = service
        self.appID = appID
        self.buildVersion = buildVersion
        self.platforms = platforms
        self.groupName = groupName
        self.whatsNew = whatsNew
        self.maxRetries = maxRetries
        self.verbose = verbose
    }

    func run() async throws {
        print("➡️  Find group…")

        guard let group = try await externalGroup() else {
            print("❌  No external group named `\(groupName)` found.")
            return
        }

        if verbose {
            customDump(group, name: "Group")
        }

        if platforms.isEmpty {
            try await submitLatestBuild(to: group)
        } else {
            try await submit(platforms: platforms, to: group)
        }
    }

    private func submitLatestBuild(to group: BetaGroup) async throws {
        print("➡️  Find build…")

        guard let build = try await findLatestBuild() else {
            print("❌  No builds found.")
            return
        }

        if verbose {
            customDump(build, name: "Build")
        }

        try await publish(build, to: group, platformName: nil)
    }

    private func submit(
        platforms: [BuildPlatform],
        to group: BetaGroup
    ) async throws {
        for platform in platforms {
            print("➡️  Find \(platform.rawValue) build…")
        }

        var pending = platforms
        var failures: [String] = []
        var retries = 0

        while !pending.isEmpty {
            var stillPending: [(platform: BuildPlatform, reason: PendingReason)] = []

            for platform in pending {
                switch try await lookupBuild(platform: platform) {
                case .found(let build):
                    if verbose {
                        customDump(build, name: "\(platform.rawValue) Build")
                    }
                    try await publish(build, to: group, platformName: platform.rawValue)
                case .pending(let reason):
                    stillPending.append((platform, reason))
                case .rejected(let message):
                    print("❌  \(message)")
                    failures.append(message)
                }
            }

            pending = stillPending.map(\.platform)

            if pending.isEmpty {
                break
            }

            if retries < maxRetries {
                for item in stillPending {
                    print(item.reason.retryMessage(platform: item.platform, buildVersion: buildVersion))
                }
                retries += 1
                print("Retry in 60 seconds…")
                try await Task.sleep(for: .seconds(60))
            } else {
                for item in stillPending {
                    let message = item.reason.failureMessage(platform: item.platform, buildVersion: buildVersion)
                    print("❌  \(message)")
                    failures.append(message)
                }
                break
            }
        }

        if !failures.isEmpty {
            throw ExitCode.failure
        }
    }

    private enum PendingReason {
        case missing
        case processing

        func retryMessage(platform: BuildPlatform, buildVersion: String) -> String {
            switch self {
            case .missing:
                "\(platform.rawValue) build \(buildVersion) is not available for now."
            case .processing:
                "\(platform.rawValue) build \(buildVersion) is still processing."
            }
        }

        func failureMessage(platform: BuildPlatform, buildVersion: String) -> String {
            switch self {
            case .missing:
                "No \(platform.rawValue) build \(buildVersion) found."
            case .processing:
                "\(platform.rawValue) build \(buildVersion) is still processing."
            }
        }
    }

    private enum BuildLookup {
        case found(Build)
        case pending(PendingReason)
        case rejected(String)
    }

    private func lookupBuild(platform: BuildPlatform) async throws -> BuildLookup {
        let response = try await service.request(
            .listBuildsV1(
                filters: [
                    .app([appID]),
                    .preReleaseVersion_platform([platform.ascPlatform]),
                    .version([buildVersion]),
                ],
                includes: [.betaGroups],
                sorts: [.uploadedDateDescending],
                limits: [
                    .betaGroups(50),
                    .limit(1),
                ]
            )
        )

        guard let build = response.data.first else {
            return .pending(.missing)
        }

        switch build.attributes?.processingState {
        case .valid:
            return .found(build)
        case .failed:
            return .rejected("\(platform.rawValue) build \(buildVersion) failed processing.")
        case .invalid:
            return .rejected("\(platform.rawValue) build \(buildVersion) is invalid.")
        case .processing:
            return .pending(.processing)
        case .none:
            return .found(build)
        }
    }

    private func publish(
        _ build: Build,
        to group: BetaGroup,
        platformName: String?
    ) async throws {
        let label = platformName.map { "\($0) build" } ?? "build"

        print("➡️  Update WhatsNew of \(label)…")

        let localization = try await updateWhatsNew(of: build)

        if verbose {
            customDump(localization, name: platformName.map { "\($0) Localization" } ?? "Localization")
        }

        print("➡️  Add \(label) to group if needed…")

        try await addBuildToGroupIfNeeded(build: build, group: group)

        let submissions = try await submissions(for: build)

        guard submissions.isEmpty else {
            if let platformName {
                print("⚠️  \(platformName) build \(buildVersion) already has a beta review submission.")
            }
            customDump(submissions, name: "⚠️  Existing submissions")
            return
        }

        print("➡️  Submit \(label) to review…")

        let submission = try await submitBuildToReview(build: build)

        if verbose {
            customDump(submission, name: platformName.map { "\($0) Submission" } ?? "Submission")
        }

        if let platformName {
            print("✅  \(platformName) build \(buildVersion) is submitted to TestFlight.")
        } else {
            print("✅  Build \(buildVersion) is submitted to TestFlight.")
        }
    }

    private func findLatestBuild() async throws -> Build? {
        enum Outcome {
            case found(Build)
            case notFound
            case continuePolling
        }

        func checkLatestBuild() async throws -> Outcome {
            let response = try await service.request(
                .listBuildsV1(
                    filters: [.app([appID])],
                    includes: [.betaGroups],
                    limits: [
                        .betaGroups(50),
                        .limit(1),
                    ]
                )
            )

            guard let latestBuild = response.data.first else {
                return .notFound
            }

            if latestBuild.attributes?.version == buildVersion {
                return .found(latestBuild)
            }

            return .continuePolling
        }

        var retries = 0

        while true {
            switch try await checkLatestBuild() {
            case .found(let build):
                return build
            case .notFound:
                return nil
            case .continuePolling:
                if retries < maxRetries {
                    retries += 1
                    print("Build \(buildVersion) is not available for now.")
                    print("Retry in 60 seconds…")
                    try await Task.sleep(for: .seconds(60))
                } else {
                    return nil
                }
            }
        }
    }

    private func submissions(for build: Build) async throws -> [BetaAppReviewSubmission] {
        try await service.request(
            .listBetaAppReviewSubmissionsV1(filters: [.build([build.id])])
        )
        .data
    }

    private func externalGroup() async throws -> BetaGroup? {
        let groups = try await service.request(
            .listBetaGroupsV1(
                filters: [.app([appID])]
            )
        )
        .data

        guard let group = groups.first(where: { $0.attributes?.name == groupName }),
              group.attributes?.isInternalGroup == false
        else { return nil }

        return group
    }

    private func addBuildToGroupIfNeeded(
        build: Build,
        group: BetaGroup
    ) async throws {
        let groupIDs = build.relationships?.betaGroups?.data?.map { $0.id } ?? []

        guard !groupIDs.contains(group.id) else { return }

        try await service.request(
            .createBetaGroupsForBuildV1(
                id: build.id,
                requestBody: .init(
                    data: [.init(id: group.id)]
                )
            )
        )
    }

    private func updateWhatsNew(
        of build: Build
    ) async throws -> BetaBuildLocalization {
        let locale = "en-US"

        let enUS = try await service.request(
            .listBetaBuildLocalizationsV1(filters: [.build([build.id])])
        )
        .data
        .first(where: { $0.attributes?.locale == locale })

        let localization: BetaBuildLocalization = if let enUS {
            enUS
        } else {
            try await service.request(
                .createBetaBuildLocalizationV1(
                    requestBody: .init(
                        data: .init(
                            attributes: .init(locale: locale),
                            relationships: .init(build: .init(data: .init(id: build.id)))
                        )
                    )
                )
            )
            .data
        }

        return try await service.request(
            .updateBetaBuildLocalizationV1(
                id: localization.id,
                requestBody: .init(
                    data: .init(
                        id: localization.id,
                        attributes: .init(whatsNew: whatsNew)
                    )
                )
            )
        )
        .data
    }

    private func submitBuildToReview(
        build: Build
    ) async throws -> BetaAppReviewSubmission {
        try await service.request(
            .createBetaAppReviewSubmissionV1(
                requestBody: .init(
                    data: .init(
                        relationships: .init(
                            build: .init(data: .init(id: build.id))
                        )
                    )
                )
            )
        )
        .data
    }
}
