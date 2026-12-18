import Foundation
import Bagbutik
import CryptoKit
import ImageIO

struct PrepareVersionError: LocalizedError {
    var errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}

actor PrepareVersionWorker {
    private let service: BagbutikService
    private let appID: String
    private let input: PrepareVersionInput
    private var versionLocalizations: [String: String] = [:]
    private var assetLibraryID: String?
    private var assetCatalog: AssetLibraryCatalog?

    init(service: BagbutikService, appID: String, input: PrepareVersionInput) {
        self.service = service
        self.appID = appID
        self.input = input
    }

    func run() async throws {
        let version = try await findOrCreateVersion()
        try await writeLocalizations(versionID: version.id)
        try await writeScreenshots()
        try await writePreviews()
        try await writeReview(versionID: version.id)
        print("✅  \(input.platform.rawValue) version \(input.version) is prepared.")
    }

    private func findOrCreateVersion() async throws -> AppStoreVersion {
        print("➡️  Find \(input.platform.rawValue) version \(input.version)…")

        let matches = try await requestAll(
            .listAppStoreVersionsForAppV1(
                id: appID,
                filters: [
                    .platform([input.platform.ascPlatform]),
                    .versionString([input.version]),
                ],
                limits: [.limit(10)]
            )
        )
        if matches.count > 1 {
            throw PrepareVersionError("Found more than one \(input.platform.rawValue) version `\(input.version)`.")
        }
        if let version = matches.first {
            guard let state = version.attributes?.appVersionState else {
                throw PrepareVersionError("\(input.platform.rawValue) version `\(input.version)` has no version state.")
            }
            guard isEditable(state) else {
                throw PrepareVersionError(
                    "\(input.platform.rawValue) version `\(input.version)` is \(state.rawValue) and cannot be edited."
                )
            }

            print("✅  Found \(input.platform.rawValue) version \(input.version).")
            if let copyright = input.copyright {
                try await writeCopyright(copyright, versionID: version.id)
            }
            return version
        }

        print("➡️  Create \(input.platform.rawValue) version \(input.version)…")
        let created = try await request(
            .createAppStoreVersionV1(
                requestBody: .init(
                    data: .init(
                        attributes: .init(
                            copyright: input.copyright?.value,
                            platform: input.platform.ascPlatform,
                            versionString: input.version
                        ),
                        relationships: .init(
                            app: .init(data: .init(id: appID))
                        )
                    )
                )
            )
        ).data
        print("✅  Created \(input.platform.rawValue) version \(input.version).")
        return created
    }

    private func isEditable(_ state: AppVersionState) -> Bool {
        switch state {
        case .prepareForSubmission, .developerRejected, .rejected, .metadataRejected, .invalidBinary:
            true
        default:
            false
        }
    }

    private func writeCopyright(_ copyright: TextUpdate, versionID: String) async throws {
        print("➡️  Update copyright…")
        _ = try await request(
            Request<AppStoreVersionResponse, ErrorResponse>(
                path: "/v1/appStoreVersions/\(versionID)",
                method: .patch,
                requestBody: AttributePatch(
                    id: versionID,
                    type: "appStoreVersions",
                    fields: ["copyright": copyright]
                )
            )
        )
    }

    private func writeLocalizations(versionID: String) async throws {
        let existing = try await requestAll(
            .listAppStoreVersionLocalizationsForAppStoreVersionV1(
                id: versionID,
                limits: [.limit(200)]
            )
        )
        for localization in existing {
            if let locale = localization.attributes?.locale {
                versionLocalizations[locale] = localization.id
            }
        }

        let appInfoID = input.writesAppInfo ? try await editableAppInfoID() : nil
        var appInfoLocalizations: [String: String] = [:]
        if let appInfoID {
            let localizations = try await requestAll(
                .listAppInfoLocalizationsForAppInfoV1(id: appInfoID, limit: 200)
            )
            for localization in localizations {
                if let locale = localization.attributes?.locale {
                    appInfoLocalizations[locale] = localization.id
                }
            }
        }

        for locale in localesToWrite() {
            let fields = input.locales[locale] ?? LocaleFields()
            if fields.hasAppInfo, let appInfoID {
                try await writeAppInfo(
                    locale: locale,
                    fields: fields,
                    appInfoID: appInfoID,
                    existingID: appInfoLocalizations[locale]
                )
            }
            if fields.hasVersionText || hasMedia(locale) {
                try await ensureVersionLocalization(
                    locale: locale,
                    fields: fields,
                    versionID: versionID
                )
            }
        }
    }

    private func localesToWrite() -> [String] {
        var order = input.localeOrder
        for locale in input.screenshots.map(\.locale) + input.previews.map(\.locale) where !order.contains(locale) {
            order.append(locale)
        }
        return order
    }

    private func hasMedia(_ locale: String) -> Bool {
        input.screenshots.contains { $0.locale == locale } || input.previews.contains { $0.locale == locale }
    }

    private func editableAppInfoID() async throws -> String {
        let infos = try await requestAll(
            .listAppInfosForAppV1(id: appID, limits: [.limit(20)])
        )
        let ranks: [AppInfo.Attributes.State: Int] = [
            .prepareForSubmission: 0,
            .rejected: 1,
            .developerRejected: 2,
        ]
        let editable = infos.filter { info in
            guard let state = info.attributes?.state else { return false }

            return ranks[state] != nil
        }
        guard let best = editable.compactMap(\.attributes?.state).min(by: { ranks[$0, default: 99] < ranks[$1, default: 99] }) else {
            throw PrepareVersionError("No editable app info for this app. Name and subtitle can only be written on the version being prepared.")
        }

        let chosen = editable.filter { $0.attributes?.state == best }
        guard chosen.count == 1, let info = chosen.first else {
            throw PrepareVersionError("Found more than one editable app info.")
        }

        return info.id
    }

    private func writeAppInfo(
        locale: String,
        fields: LocaleFields,
        appInfoID: String,
        existingID: String?
    ) async throws {
        if let existingID {
            print("➡️  Update \(locale) app info…")
            _ = try await request(
                Request<AppInfoLocalizationResponse, ErrorResponse>(
                    path: "/v1/appInfoLocalizations/\(existingID)",
                    method: .patch,
                    requestBody: AttributePatch(
                        id: existingID,
                        type: "appInfoLocalizations",
                        fields: appInfoFields(fields)
                    )
                )
            )
            return
        }

        guard let name = fields.name?.value else {
            throw PrepareVersionError("A new `\(locale)` app info localization needs `--name`.")
        }

        print("➡️  Create \(locale) app info…")
        _ = try await request(
            .createAppInfoLocalizationV1(
                requestBody: .init(
                    data: .init(
                        attributes: .init(
                            locale: locale,
                            name: name,
                            // swiftformat:disable acronyms
                            privacyChoicesUrl: fields.privacyChoicesURL?.value,
                            privacyPolicyText: fields.privacyPolicyText?.value,
                            privacyPolicyUrl: fields.privacyPolicyURL?.value,
                            // swiftformat:enable acronyms
                            subtitle: fields.subtitle?.value
                        ),
                        relationships: .init(appInfo: .init(data: .init(id: appInfoID)))
                    )
                )
            )
        )
    }

    private func ensureVersionLocalization(
        locale: String,
        fields: LocaleFields,
        versionID: String
    ) async throws {
        let patch = versionFields(fields)
        if let existingID = versionLocalizations[locale] {
            guard !patch.isEmpty else { return }

            print("➡️  Update \(locale) version…")
            _ = try await request(
                Request<AppStoreVersionLocalizationResponse, ErrorResponse>(
                    path: "/v1/appStoreVersionLocalizations/\(existingID)",
                    method: .patch,
                    requestBody: AttributePatch(
                        id: existingID,
                        type: "appStoreVersionLocalizations",
                        fields: patch
                    )
                )
            )
            return
        }

        let hasValue = patch.values.contains { $0.value != nil }
        guard hasValue || hasMedia(locale) else { return }

        print("➡️  Create \(locale) version…")
        let created = try await request(
            .createAppStoreVersionLocalizationV1(
                requestBody: .init(
                    data: .init(
                        attributes: .init(
                            description: fields.description?.value,
                            keywords: fields.keywords?.value,
                            locale: locale,
                            // swiftformat:disable acronyms
                            marketingUrl: fields.marketingURL?.value,
                            promotionalText: fields.promotionalText?.value,
                            supportUrl: fields.supportURL?.value,
                            // swiftformat:enable acronyms
                            whatsNew: fields.whatsNew?.value
                        ),
                        relationships: .init(
                            appStoreVersion: .init(data: .init(id: versionID))
                        )
                    )
                )
            )
        ).data
        versionLocalizations[locale] = created.id
    }

    private func writeScreenshots() async throws {
        for set in input.screenshots {
            let localizationID = try await versionLocalizationID(locale: set.locale)
            try await replaceScreenshots(set, localizationID: localizationID)
        }
    }

    private func writePreviews() async throws {
        for set in input.previews {
            let localizationID = try await versionLocalizationID(locale: set.locale)
            try await replacePreviews(set, localizationID: localizationID)
        }
    }

    private func versionLocalizationID(locale: String) async throws -> String {
        if let id = versionLocalizations[locale] {
            return id
        }
        throw PrepareVersionError("Missing `\(locale)` version localization.")
    }

    private func replaceScreenshots(_ set: MediaSet<URL>, localizationID: String) async throws {
        let label = "\(set.locale) \(set.display.rawValue)"
        let group = try await placementGroup(for: set.display)
        let files = set.files ?? []
        if !files.isEmpty {
            print("➡️  Replace \(label) screenshots…")
        }
        let removedSet = try await deleteLegacyScreenshotSet(set.display, localizationID: localizationID, label: label)
        let removedPlacements = try await deletePlacements(
            localizationID: localizationID,
            groupID: group.id,
            placementType: .appScreenshot
        )
        guard !files.isEmpty else {
            if removedSet || removedPlacements.removed {
                print("➡️  Clear \(label) screenshots…")
            } else {
                print("➡️  \(label) screenshots are already empty.")
            }
            try await deleteUnusedLibraryAssets(removedPlacements.assets, kind: "screenshot")
            return
        }

        let libraryID = try await appAssetLibraryID()
        var placementIDs: [String] = []
        for file in files {
            try await placementIDs.append(
                uploadScreenshot(file: file, libraryID: libraryID, group: group, localizationID: localizationID, label: label)
            )
        }
        try await orderPlacements(placementIDs, groupID: group.id, localizationID: localizationID, label: label, kind: "screenshot")
        try await deleteUnusedLibraryAssets(removedPlacements.assets, kind: "screenshot")
    }

    private func replacePreviews(_ set: MediaSet<PreviewFile>, localizationID: String) async throws {
        let label = "\(set.locale) \(set.display.rawValue)"
        let group = try await placementGroup(for: set.display)
        let files = set.files ?? []
        if !files.isEmpty {
            print("➡️  Replace \(label) previews…")
        }
        let removedSet = try await deleteLegacyPreviewSet(set.display, localizationID: localizationID, label: label)
        let removedPlacements = try await deletePlacements(
            localizationID: localizationID,
            groupID: group.id,
            placementType: .appPreview
        )
        guard !files.isEmpty else {
            if removedSet || removedPlacements.removed {
                print("➡️  Clear \(label) previews…")
            } else {
                print("➡️  \(label) previews are already empty.")
            }
            try await deleteUnusedLibraryAssets(removedPlacements.assets, kind: "preview")
            return
        }

        let libraryID = try await appAssetLibraryID()
        var placementIDs: [String] = []
        for file in files {
            try await placementIDs.append(
                uploadPreview(file: file, libraryID: libraryID, groupID: group.id, localizationID: localizationID)
            )
        }
        try await orderPlacements(placementIDs, groupID: group.id, localizationID: localizationID, label: label, kind: "preview")
        try await deleteUnusedLibraryAssets(removedPlacements.assets, kind: "preview")
    }

    private func placementGroup(for display: StoreDisplay) async throws -> AssetLibraryGroup {
        if assetCatalog == nil {
            let response = try await request(
                Request<AssetLibraryRefDataResponse, ErrorResponse>(
                    path: "/v1/appAssetLibraryRefData",
                    method: .get
                )
            )
            assetCatalog = AssetLibraryCatalog(response)
        }
        guard let assetCatalog else {
            throw PrepareVersionError("App Store Connect did not return asset library reference data.")
        }

        return try assetCatalog.placementGroup(for: display)
    }

    private func appAssetLibraryID() async throws -> String {
        if let assetLibraryID {
            return assetLibraryID
        }

        let id = try await request(.getAssetLibraryForAppV1(id: appID)).data.id
        assetLibraryID = id
        return id
    }

    private struct LibraryAsset: Hashable {
        enum Kind: Hashable {
            case image
            case video
        }

        var kind: Kind
        var id: String
    }

    private struct PlacementRemoval {
        var removed: Bool
        var assets: [LibraryAsset]
    }

    private func deletePlacements(
        localizationID: String,
        groupID: String,
        placementType: AppAssetLibraryPlacementType
    ) async throws -> PlacementRemoval {
        let placements = try await requestAll(
            .listPlacementsForAppStoreVersionLocalizationV1(
                id: localizationID,
                filters: [
                    .placementGroup([groupID]),
                    .placementType([placementType]),
                ],
                limit: 200
            )
        )
        for placement in placements {
            _ = try await request(.deleteAppAssetLibraryPlacementV1(id: placement.id))
        }
        return PlacementRemoval(removed: !placements.isEmpty, assets: libraryAssets(in: placements))
    }

    /// Deletes assets that this replacement unplaced, when nothing else still places them and Apple allows the delete.
    private func deleteUnusedLibraryAssets(_ assets: [LibraryAsset], kind: String) async throws {
        var deleted = 0
        for asset in assets {
            guard try await libraryAssetIsUnused(asset) else { continue }
            guard try await deleteLibraryAsset(asset) else { continue }

            deleted += 1
        }
        guard deleted > 0 else { return }

        let noun = deleted == 1 ? kind : "\(kind)s"
        print("➡️  Delete \(deleted) unused \(noun)…")
    }

    private func libraryAssetIsUnused(_ asset: LibraryAsset) async throws -> Bool {
        let placements: [AppAssetLibraryPlacement] = switch asset.kind {
        case .image:
            try await requestAll(.listPlacementsForAppAssetLibraryImageV1(id: asset.id, limit: 1))
        case .video:
            try await requestAll(.listPlacementsForAppAssetLibraryVideoV1(id: asset.id, limit: 1))
        }
        return placements.isEmpty
    }

    private func deleteLibraryAsset(_ asset: LibraryAsset) async throws -> Bool {
        do {
            switch asset.kind {
            case .image:
                _ = try await service.request(.deleteAppAssetLibraryImageV1(id: asset.id))
            case .video:
                _ = try await service.request(.deleteAppAssetLibraryVideoV1(id: asset.id))
            }
            return true
        } catch let error as ServiceError {
            switch error {
            case .conflict, .notFound:
                return false
            default:
                if let response = error.errorResponse {
                    throw PrepareVersionError(response.prepareVersionMessage)
                }
                throw error
            }
        }
    }

    private func libraryAssets(in placements: [AppAssetLibraryPlacement]) -> [LibraryAsset] {
        var seen = Set<LibraryAsset>()
        var assets: [LibraryAsset] = []
        for placement in placements {
            if let id = placement.relationships?.image?.data?.id {
                let asset = LibraryAsset(kind: .image, id: id)
                if seen.insert(asset).inserted {
                    assets.append(asset)
                }
            }
            if let id = placement.relationships?.video?.data?.id {
                let asset = LibraryAsset(kind: .video, id: id)
                if seen.insert(asset).inserted {
                    assets.append(asset)
                }
            }
        }
        return assets
    }

    private func deleteLegacyScreenshotSet(
        _ display: StoreDisplay,
        localizationID: String,
        label: String
    ) async throws -> Bool {
        guard let displayType = display.legacyScreenshotDisplayType else { return false }

        let existing = try await requestAll(
            .listAppScreenshotSetsForAppStoreVersionLocalizationV1(
                id: localizationID,
                filters: [.screenshotDisplayType([displayType])],
                limits: [.limit(10)]
            )
        )
        if existing.count > 1 {
            throw PrepareVersionError("Found more than one \(label) screenshot set.")
        }
        guard let screenshotSet = existing.first else { return false }

        _ = try await request(.deleteAppScreenshotSetV1(id: screenshotSet.id))
        return true
    }

    private func deleteLegacyPreviewSet(
        _ display: StoreDisplay,
        localizationID: String,
        label: String
    ) async throws -> Bool {
        guard let previewType = display.legacyPreviewType else { return false }

        let existing = try await requestAll(
            .listAppPreviewSetsForAppStoreVersionLocalizationV1(
                id: localizationID,
                filters: [.previewType([previewType])],
                limits: [.limit(10)]
            )
        )
        if existing.count > 1 {
            throw PrepareVersionError("Found more than one \(label) preview set.")
        }
        guard let previewSet = existing.first else { return false }

        _ = try await request(.deleteAppPreviewSetV1(id: previewSet.id))
        return true
    }

    private func orderPlacements(
        _ placementIDs: [String],
        groupID: String,
        localizationID: String,
        label: String,
        kind: String
    ) async throws {
        print("➡️  Set \(label) \(kind) order…")
        _ = try await request(
            .createAppAssetLibraryPlacementOrderingRequestV1(
                requestBody: .init(
                    data: .init(
                        attributes: .init(placementGroup: groupID),
                        relationships: .init(
                            appStoreVersionLocalization: .init(data: .init(id: localizationID)),
                            orderedPlacements: .init(data: placementIDs.map { .init(id: $0) })
                        )
                    )
                )
            )
        )
    }

    private func uploadScreenshot(
        file: URL,
        libraryID: String,
        group: AssetLibraryGroup,
        localizationID: String,
        label: String
    ) async throws -> String {
        let size = try pixelSize(of: file)
        if !group.screenshotSizes.isEmpty,
           !group.screenshotSizes.contains(where: { $0.contains(width: size.width, height: size.height) })
        {
            let accepted = group.screenshotSizes.map(\.label).sorted().joined(separator: ", ")
            throw PrepareVersionError(
                "`\(file.lastPathComponent)` is \(size.width)x\(size.height), which \(label) does not accept. Accepted sizes: \(accepted)."
            )
        }

        let data = try Data(contentsOf: file)
        let fileName = file.lastPathComponent
        print("➡️  Upload \(fileName)…")
        let created = try await request(
            .createAppAssetLibraryImageV1(
                requestBody: .init(
                    data: .init(
                        attributes: .init(
                            category: .appScreenshotsAndPreviews,
                            fileName: fileName,
                            fileSize: data.count
                        ),
                        relationships: .init(assetLibrary: .init(data: .init(id: libraryID)))
                    )
                )
            )
        ).data
        try await upload(data, operations: created.uploadOperations, fileName: fileName)
        _ = try await request(
            .updateAppAssetLibraryImageV1(
                id: created.id,
                requestBody: .init(data: .init(id: created.id, attributes: .init(uploaded: true)))
            )
        )
        return try await request(
            .createAppAssetLibraryPlacementV1(
                requestBody: .init(
                    data: .init(
                        attributes: .init(placementGroup: group.id, placementType: .appScreenshot),
                        relationships: .init(
                            appStoreVersionLocalization: .init(data: .init(id: localizationID)),
                            image: .init(data: .init(id: created.id))
                        )
                    )
                )
            )
        )
        .data
        .id
    }

    private func uploadPreview(
        file: PreviewFile,
        libraryID: String,
        groupID: String,
        localizationID: String
    ) async throws -> String {
        let data = try Data(contentsOf: file.url)
        let fileName = file.url.lastPathComponent
        print("➡️  Upload \(fileName)…")
        let created = try await request(
            .createAppAssetLibraryVideoV1(
                requestBody: .init(
                    data: .init(
                        attributes: .init(
                            category: .appScreenshotsAndPreviews,
                            fileName: fileName,
                            fileSize: data.count,
                            previewFrameTimeCode: file.frame
                        ),
                        relationships: .init(assetLibrary: .init(data: .init(id: libraryID)))
                    )
                )
            )
        ).data
        try await upload(data, operations: created.uploadOperations, fileName: fileName)
        _ = try await request(
            .updateAppAssetLibraryVideoV1(
                id: created.id,
                requestBody: .init(
                    data: .init(
                        id: created.id,
                        attributes: .init(previewFrameTimeCode: file.frame, uploaded: true)
                    )
                )
            )
        )
        return try await request(
            .createAppAssetLibraryPlacementV1(
                requestBody: .init(
                    data: .init(
                        attributes: .init(placementGroup: groupID, placementType: .appPreview),
                        relationships: .init(
                            appStoreVersionLocalization: .init(data: .init(id: localizationID)),
                            video: .init(data: .init(id: created.id))
                        )
                    )
                )
            )
        )
        .data
        .id
    }

    private func writeReview(versionID: String) async throws {
        guard input.review.hasFields || input.review.attachments != nil else { return }

        let detailID = try await reviewDetailID(versionID: versionID)
        if input.review.hasFields {
            print("➡️  Update review details…")
            _ = try await request(
                Request<AppStoreReviewDetailResponse, ErrorResponse>(
                    path: "/v1/appStoreReviewDetails/\(detailID)",
                    method: .patch,
                    requestBody: ReviewDetailPatch(id: detailID, review: input.review)
                )
            )
        }
        if let attachments = input.review.attachments {
            try await replaceAttachments(attachments, detailID: detailID)
        }
    }

    private func reviewDetailID(versionID: String) async throws -> String {
        if let existingID = try await existingReviewDetailID(versionID: versionID) {
            return existingID
        }

        print("➡️  Create review details…")
        return try await request(
            .createAppStoreReviewDetailV1(
                requestBody: .init(
                    data: .init(
                        relationships: .init(
                            appStoreVersion: .init(data: .init(id: versionID))
                        )
                    )
                )
            )
        )
        .data
        .id
    }

    /// A missing to-one relationship is HTTP 200 with `data: null`, not 404.
    private func existingReviewDetailID(versionID: String) async throws -> String? {
        do {
            return try await service.request(
                Request<OptionalResource, ErrorResponse>(
                    path: "/v1/appStoreVersions/\(versionID)/appStoreReviewDetail",
                    method: .get
                )
            )
            .data?
            .id
        } catch let error as ErrorResponse {
            let missing = error.errors?.contains { $0.status == "404" } == true
            guard missing else {
                throw PrepareVersionError(error.prepareVersionMessage)
            }

            return nil
        }
    }

    private func replaceAttachments(_ files: [URL], detailID: String) async throws {
        let existing = try await requestAll(
            .listAppStoreReviewAttachmentsForAppStoreReviewDetailV1(id: detailID, limit: 200)
        )
        if files.isEmpty {
            if existing.isEmpty {
                print("➡️  Review attachments are already empty.")
            } else {
                print("➡️  Clear review attachments…")
                for attachment in existing {
                    _ = try await request(.deleteAppStoreReviewAttachmentV1(id: attachment.id))
                }
            }
            return
        }

        print("➡️  Replace review attachments…")
        for attachment in existing {
            _ = try await request(.deleteAppStoreReviewAttachmentV1(id: attachment.id))
        }
        for file in files {
            try await uploadAttachment(file: file, detailID: detailID)
        }
    }

    private func uploadAttachment(file: URL, detailID: String) async throws {
        let data = try Data(contentsOf: file)
        let fileName = file.lastPathComponent
        print("➡️  Upload \(fileName)…")
        let created = try await request(
            .createAppStoreReviewAttachmentV1(
                requestBody: .init(
                    data: .init(
                        attributes: .init(fileName: fileName, fileSize: data.count),
                        relationships: .init(
                            appStoreReviewDetail: .init(data: .init(id: detailID))
                        )
                    )
                )
            )
        ).data
        try await upload(
            data,
            operations: created.attributes?.uploadOperations ?? [],
            fileName: fileName
        )
        _ = try await request(
            .updateAppStoreReviewAttachmentV1(
                id: created.id,
                requestBody: .init(
                    data: .init(
                        id: created.id,
                        attributes: .init(sourceFileChecksum: md5Hex(data), uploaded: true)
                    )
                )
            )
        )
    }

    private func pixelSize(of file: URL) throws -> (width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as NSDictionary?,
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
        else {
            throw PrepareVersionError("Could not read the pixel size of `\(file.lastPathComponent)`.")
        }

        return (width, height)
    }

    private func upload(_ data: Data, operations: [UploadOperation], fileName: String) async throws {
        if operations.isEmpty {
            throw PrepareVersionError("App Store Connect did not return an upload URL for `\(fileName)`.")
        }
        for operation in operations.sorted(by: { ($0.offset ?? 0) < ($1.offset ?? 0) }) {
            guard let urlString = operation.url, let url = URL(string: urlString) else {
                throw PrepareVersionError("Upload URL for `\(fileName)` is missing.")
            }

            var request = URLRequest(url: url)
            request.httpMethod = operation.method ?? "PUT"
            request.timeoutInterval = 300
            for header in operation.requestHeaders ?? [] {
                if let name = header.name, let value = header.value {
                    request.setValue(value, forHTTPHeaderField: name)
                }
            }
            let offset = operation.offset ?? 0
            let length = operation.length ?? (data.count - offset)
            guard offset >= 0, length >= 0, offset + length <= data.count else {
                throw PrepareVersionError("Upload range for `\(fileName)` is outside the file.")
            }

            request.httpBody = data.subdata(in: offset..<(offset + length))
            let (_, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            guard (200..<300).contains(status) else {
                throw PrepareVersionError("Upload of `\(fileName)` failed with status \(status).")
            }
        }
    }

    private func md5Hex(_ data: Data) -> String {
        Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func appInfoFields(_ fields: LocaleFields) -> [String: TextUpdate] {
        var patch: [String: TextUpdate] = [:]
        if let name = fields.name {
            patch["name"] = name
        }
        if let subtitle = fields.subtitle {
            patch["subtitle"] = subtitle
        }
        if let privacyPolicyURL = fields.privacyPolicyURL {
            patch["privacyPolicyUrl"] = privacyPolicyURL
        }
        if let privacyPolicyText = fields.privacyPolicyText {
            patch["privacyPolicyText"] = privacyPolicyText
        }
        if let privacyChoicesURL = fields.privacyChoicesURL {
            patch["privacyChoicesUrl"] = privacyChoicesURL
        }
        return patch
    }

    private func versionFields(_ fields: LocaleFields) -> [String: TextUpdate] {
        var patch: [String: TextUpdate] = [:]
        if let description = fields.description {
            patch["description"] = description
        }
        if let keywords = fields.keywords {
            patch["keywords"] = keywords
        }
        if let marketingURL = fields.marketingURL {
            patch["marketingUrl"] = marketingURL
        }
        if let promotionalText = fields.promotionalText {
            patch["promotionalText"] = promotionalText
        }
        if let supportURL = fields.supportURL {
            patch["supportUrl"] = supportURL
        }
        if let whatsNew = fields.whatsNew {
            patch["whatsNew"] = whatsNew
        }
        return patch
    }

    private func request<Response: Decodable & Sendable>(
        _ request: Request<Response, ErrorResponse>
    ) async throws -> Response {
        do {
            return try await service.request(request)
        } catch let error as ErrorResponse {
            throw PrepareVersionError(error.prepareVersionMessage)
        }
    }

    private func requestAll<Response: Decodable & PagedResponse & Sendable>(
        _ request: Request<Response, ErrorResponse>
    ) async throws -> [Response.Data] where Response.Data: Sendable {
        do {
            return try await service.requestAllPages(request).data
        } catch let error as ErrorResponse {
            throw PrepareVersionError(error.prepareVersionMessage)
        }
    }
}

private struct OptionalResource: Decodable, Sendable {
    struct Resource: Decodable, Sendable {
        var id: String
    }

    var data: Resource?
}

private struct AttributePatch: Encodable, RequestBody {
    var id: String
    var type: String
    var fields: [String: TextUpdate]

    func encode(to encoder: any Encoder) throws {
        var root = encoder.container(keyedBy: DynamicCodingKey.self)
        var data = root.nestedContainer(keyedBy: DynamicCodingKey.self, forKey: DynamicCodingKey("data"))
        try data.encode(id, forKey: DynamicCodingKey("id"))
        try data.encode(type, forKey: DynamicCodingKey("type"))
        var attributes = data.nestedContainer(keyedBy: DynamicCodingKey.self, forKey: DynamicCodingKey("attributes"))
        for (name, update) in fields {
            let key = DynamicCodingKey(name)
            switch update {
            case .value(let value):
                try attributes.encode(value, forKey: key)
            case .clear:
                try attributes.encodeNil(forKey: key)
            }
        }
    }
}

private struct ReviewDetailPatch: Encodable, RequestBody {
    var id: String
    var review: ReviewInput

    func encode(to encoder: any Encoder) throws {
        var root = encoder.container(keyedBy: DynamicCodingKey.self)
        var data = root.nestedContainer(keyedBy: DynamicCodingKey.self, forKey: DynamicCodingKey("data"))
        try data.encode(id, forKey: DynamicCodingKey("id"))
        try data.encode("appStoreReviewDetails", forKey: DynamicCodingKey("type"))
        var attributes = data.nestedContainer(keyedBy: DynamicCodingKey.self, forKey: DynamicCodingKey("attributes"))
        try encode(review.notes, name: "notes", into: &attributes)
        try encode(review.contactEmail, name: "contactEmail", into: &attributes)
        try encode(review.contactFirstName, name: "contactFirstName", into: &attributes)
        try encode(review.contactLastName, name: "contactLastName", into: &attributes)
        try encode(review.contactPhone, name: "contactPhone", into: &attributes)
        try encode(review.demoAccountName, name: "demoAccountName", into: &attributes)
        try encode(review.demoAccountPassword, name: "demoAccountPassword", into: &attributes)
        if let required = review.demoAccountRequired {
            try attributes.encode(required, forKey: DynamicCodingKey("demoAccountRequired"))
        }
    }

    private func encode(
        _ update: TextUpdate?,
        name: String,
        into attributes: inout KeyedEncodingContainer<DynamicCodingKey>
    ) throws {
        guard let update else { return }

        switch update {
        case .value(let value):
            try attributes.encode(value, forKey: DynamicCodingKey(name))
        case .clear:
            try attributes.encodeNil(forKey: DynamicCodingKey(name))
        }
    }
}

private struct DynamicCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int? {
        nil
    }

    init(_ stringValue: String) {
        self.stringValue = stringValue
    }

    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue _: Int) {
        nil
    }
}

extension AppAssetLibraryImage {
    fileprivate var uploadOperations: [UploadOperation] {
        switch attributes {
        case .appAssetLibraryImageAwaitingUploadAttributes(let attributes):
            attributes.uploadOperations ?? []
        default:
            []
        }
    }
}

extension AppAssetLibraryVideo {
    fileprivate var uploadOperations: [UploadOperation] {
        switch attributes {
        case .appAssetLibraryVideoAwaitingUploadAttributes(let attributes):
            attributes.uploadOperations ?? []
        default:
            []
        }
    }
}

extension ErrorResponse {
    fileprivate var prepareVersionMessage: String {
        let parts = errors?.map { error -> String in
            if let detail = error.detail, !detail.isEmpty {
                return detail
            }
            return error.title
        } ?? []
        if parts.isEmpty {
            return "App Store Connect request failed."
        }
        return parts.joined(separator: "\n")
    }
}
