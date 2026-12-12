import Foundation
import ArgumentParser
import Subprocess

struct UploadBuildWorker {
    var keyID: String
    var issuerID: String
    var privateKeyPath: String
    var teamID: String
    var scheme: String
    var workspace: String
    var buildDirectory: String
    var platforms: [AppPlatform]
    var icloudContainerEnvironment: ICloudContainerEnvironment?

    func run() async throws {
        let started = Date()
        let stamp = dateStamp()
        try FileManager.default.createDirectory(
            at: URL(fileURLWithPath: buildDirectory, isDirectory: true),
            withIntermediateDirectories: true
        )
        let exportOptionsPath = "\(buildDirectory)/ExportOptions.plist"
        try writeExportOptions(to: exportOptionsPath)

        for platform in platforms {
            try await upload(platform, stamp: stamp, exportOptionsPath: exportOptionsPath)
        }

        print("✅ Finished in \(elapsedSeconds(since: started)) seconds.")
    }

    private func upload(
        _ platform: AppPlatform,
        stamp: String,
        exportOptionsPath: String
    ) async throws {
        let archiveLabel = archiveLabel(for: platform)
        let destination = destination(for: platform)
        let archivePath = "\(buildDirectory)/\(scheme)_\(archiveLabel)_\(stamp).xcarchive"
        let exportPath = "\(buildDirectory)/\(scheme)_\(archiveLabel)_\(stamp)"
        let archiveStarted = Date()

        print("📦 Archive \(platform.rawValue) (\(destination))…")
        guard try await commandSucceeded("xcodebuild", arguments: archiveArguments(
            destination: destination,
            archivePath: archivePath
        )) else {
            print("❌ \(platform.rawValue) archive failed.")
            throw ExitCode.failure
        }

        print("📦 \(platform.rawValue) archive took \(elapsedSeconds(since: archiveStarted)) seconds.")

        // A quarantined Swift compatibility library copied into the archive makes Mac TestFlight reject the upload with 91109.
        // codesign does not remove the attribute. xattr -dr exits 0 when the attribute is already absent.
        guard try await commandSucceeded(
            "xattr",
            arguments: ["-dr", "com.apple.quarantine", archivePath]
        ) else {
            print("❌ Could not remove the quarantine attribute from `\(archivePath)`.")
            throw ExitCode.failure
        }

        print("📲 Export and upload \(platform.rawValue)…")
        guard try await commandSucceeded("xcodebuild", arguments: exportArguments(
            archivePath: archivePath,
            exportPath: exportPath,
            exportOptionsPath: exportOptionsPath
        )) else {
            print("❌ \(platform.rawValue) export or upload failed.")
            throw ExitCode.failure
        }
    }

    private func archiveArguments(destination: String, archivePath: String) -> [String] {
        [
            "archive",
            "-workspace", workspace,
            "-scheme", scheme,
            "-configuration", "Release",
            "-destination", destination,
            "-archivePath", archivePath,
            "-onlyUsePackageVersionsFromResolvedFile",
        ] + authenticationArguments
    }

    private func exportArguments(
        archivePath: String,
        exportPath: String,
        exportOptionsPath: String
    ) -> [String] {
        [
            "-exportArchive",
            "-archivePath", archivePath,
            "-exportPath", exportPath,
            "-exportOptionsPlist", exportOptionsPath,
        ] + authenticationArguments
    }

    private var authenticationArguments: [String] {
        [
            "-allowProvisioningUpdates",
            "-authenticationKeyPath", privateKeyPath,
            "-authenticationKeyID", keyID,
            "-authenticationKeyIssuerID", issuerID,
        ]
    }

    private func writeExportOptions(to path: String) throws {
        // method is app-store-connect. app-store is deprecated in Xcode 27.
        // destination upload exports and uploads in one step.
        // manageAppVersionAndBuildNumber defaults to true and would replace the build number already in the archive.
        var options: [String: Any] = [
            "destination": "upload",
            "generateAppStoreInformation": false,
            "manageAppVersionAndBuildNumber": false,
            "method": "app-store-connect",
            "signingStyle": "automatic",
            "stripSwiftSymbols": true,
            "teamID": teamID,
            "testFlightInternalTestingOnly": false,
            "uploadSymbols": true,
        ]
        if let icloudContainerEnvironment {
            options["iCloudContainerEnvironment"] = icloudContainerEnvironment.rawValue
        }

        let data = try PropertyListSerialization.data(
            fromPropertyList: options,
            format: .xml,
            options: 0
        )
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    private func commandSucceeded(_ name: String, arguments: [String]) async throws -> Bool {
        let result = try await Subprocess.run(
            .name(name),
            arguments: Arguments(arguments),
            output: .currentStandardOutput,
            error: .currentStandardError
        )
        return result.terminationStatus.isSuccess
    }

    private func archiveLabel(for platform: AppPlatform) -> String {
        switch platform {
        case .iOS:
            "ios"
        case .macOS:
            "mac"
        }
    }

    private func destination(for platform: AppPlatform) -> String {
        switch platform {
        case .iOS:
            "generic/platform=iOS"
        case .macOS:
            "generic/platform=macOS"
        }
    }

    private func dateStamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return formatter.string(from: Date())
    }

    private func elapsedSeconds(since start: Date) -> Int {
        Int(Date().timeIntervalSince(start))
    }
}
