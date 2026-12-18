import Foundation
import Bagbutik

private struct DeleteUnusedAssetsError: LocalizedError {
    var errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}

actor DeleteUnusedAssetsWorker {
    private let service: BagbutikService
    private let appID: String

    init(service: BagbutikService, appID: String) {
        self.service = service
        self.appID = appID
    }

    func run() async throws {
        print("➡️  Find asset library…")
        let libraryID = try await request(.getAssetLibraryForAppV1(id: appID)).data.id

        print("➡️  List images and videos…")
        let images = try await requestAll(
            .listImagesForAppAssetLibraryV1(id: libraryID, limits: [.limit(200)])
        )
        let videos = try await requestAll(
            .listVideosForAppAssetLibraryV1(id: libraryID, limits: [.limit(200)])
        )
        if images.isEmpty, videos.isEmpty {
            print("✅  No unused assets.")
            return
        }

        if let listed = joinedCount(images.count, videos.count, unused: false) {
            print("➡️  Check \(listed)…")
        }

        let deletedImages = try await deleteUnused(images.map(LibraryAsset.init))
        let deletedVideos = try await deleteUnused(videos.map(LibraryAsset.init))
        report(images: deletedImages, videos: deletedVideos)
    }

    private func deleteUnused(_ assets: [LibraryAsset]) async throws -> AssetCounts {
        var counts = AssetCounts()
        for asset in assets {
            guard try await assetIsUnused(asset) else { continue }

            switch try await delete(asset) {
            case .deleted:
                counts.deleted += 1
                print("➡️  Delete unused \(asset.kind.noun) \(asset.label)…")
            case .refused:
                counts.refused += 1
                print("⚠️  Leave \(asset.kind.noun) \(asset.label). App Store Connect would not delete it.")
            case .missing:
                break
            }
        }
        return counts
    }

    private func assetIsUnused(_ asset: LibraryAsset) async throws -> Bool {
        let placements: [AppAssetLibraryPlacement] = switch asset.kind {
        case .image:
            try await requestAll(.listPlacementsForAppAssetLibraryImageV1(id: asset.id, limit: 1))
        case .video:
            try await requestAll(.listPlacementsForAppAssetLibraryVideoV1(id: asset.id, limit: 1))
        }
        return placements.isEmpty
    }

    private func delete(_ asset: LibraryAsset) async throws -> DeleteResult {
        do {
            switch asset.kind {
            case .image:
                _ = try await service.request(.deleteAppAssetLibraryImageV1(id: asset.id))
            case .video:
                _ = try await service.request(.deleteAppAssetLibraryVideoV1(id: asset.id))
            }
            return .deleted
        } catch let error as ServiceError {
            switch error {
            case .conflict:
                return .refused
            case .notFound:
                return .missing
            default:
                throw DeleteUnusedAssetsError(error.message)
            }
        }
    }

    private func report(images: AssetCounts, videos: AssetCounts) {
        if images.deleted == 0, videos.deleted == 0, images.refused == 0, videos.refused == 0 {
            print("✅  No unused assets.")
            return
        }
        if let deleted = joinedCount(images.deleted, videos.deleted, unused: true) {
            print("✅  Deleted \(deleted).")
        }
        if let refused = joinedCount(images.refused, videos.refused, unused: false) {
            print("⚠️  Left \(refused).")
        }
    }

    private func joinedCount(_ images: Int, _ videos: Int, unused: Bool) -> String? {
        let parts = [
            countText(images, singular: "image", unused: unused),
            countText(videos, singular: "video", unused: unused),
        ].compactMap(\.self)
        switch parts.count {
        case 0:
            return nil
        case 1:
            return parts[0]
        default:
            return "\(parts[0]) and \(parts[1])"
        }
    }

    private func countText(_ count: Int, singular: String, unused: Bool = false) -> String? {
        guard count > 0 else { return nil }

        let noun = count == 1 ? singular : "\(singular)s"
        if unused {
            return "\(count) unused \(noun)"
        }
        return "\(count) \(noun)"
    }

    private func request<Response: Decodable & Sendable>(
        _ request: Request<Response, ErrorResponse>
    ) async throws -> Response {
        do {
            return try await service.request(request)
        } catch let error as ServiceError {
            throw DeleteUnusedAssetsError(error.message)
        }
    }

    private func requestAll<Response: Decodable & PagedResponse & Sendable>(
        _ request: Request<Response, ErrorResponse>
    ) async throws -> [Response.Data] where Response.Data: Sendable {
        do {
            return try await service.requestAllPages(request).data
        } catch let error as ServiceError {
            throw DeleteUnusedAssetsError(error.message)
        }
    }
}

private struct AssetCounts {
    var deleted = 0
    var refused = 0
}

private enum DeleteResult {
    case deleted
    case refused
    case missing
}

private struct LibraryAsset {
    enum Kind {
        case image
        case video

        var noun: String {
            switch self {
            case .image:
                "image"
            case .video:
                "video"
            }
        }
    }

    var kind: Kind
    var id: String
    var fileName: String?

    var label: String {
        if let fileName, !fileName.isEmpty {
            return fileName
        }
        return id
    }

    init(_ image: AppAssetLibraryImage) {
        kind = .image
        id = image.id
        fileName = image.fileName
    }

    init(_ video: AppAssetLibraryVideo) {
        kind = .video
        id = video.id
        fileName = video.fileName
    }
}

extension AppAssetLibraryImage {
    fileprivate var fileName: String? {
        switch attributes {
        case .appAssetLibraryImageAcceptedAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryImageApprovedAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryImageArchivedAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryImageAwaitingUploadAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryImageCommonAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryImageFailedAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryImageInReviewAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryImageReadyForReviewAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryImageRejectedAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryImageUploadCompleteAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryImageWaitingForReviewAttributes(let attributes):
            attributes.fileName
        case nil:
            nil
        }
    }
}

extension AppAssetLibraryVideo {
    fileprivate var fileName: String? {
        switch attributes {
        case .appAssetLibraryVideoAcceptedAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryVideoApprovedAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryVideoArchivedAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryVideoAwaitingUploadAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryVideoCommonAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryVideoFailedAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryVideoInReviewAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryVideoReadyForReviewAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryVideoRejectedAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryVideoUploadCompleteAttributes(let attributes):
            attributes.fileName
        case .appAssetLibraryVideoWaitingForReviewAttributes(let attributes):
            attributes.fileName
        case nil:
            nil
        }
    }
}

extension ServiceError {
    fileprivate var message: String {
        if let response = errorResponse {
            return response.message
        }
        return description ?? "App Store Connect request failed."
    }
}

extension ErrorResponse {
    fileprivate var message: String {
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
