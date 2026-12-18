import Foundation

struct PixelBounds: Equatable, Sendable {
    var minWidth: Int
    var maxWidth: Int
    var minHeight: Int
    var maxHeight: Int

    func contains(width: Int, height: Int) -> Bool {
        (minWidth...maxWidth).contains(width) && (minHeight...maxHeight).contains(height)
    }

    var label: String {
        if minWidth == maxWidth, minHeight == maxHeight {
            "\(minWidth)x\(minHeight)"
        } else {
            "\(minWidth)-\(maxWidth)x\(minHeight)-\(maxHeight)"
        }
    }
}

struct AssetLibraryGroup: Sendable {
    var id: String
    var screenshotSizes: [PixelBounds]
}

struct AssetLibraryCatalog: Sendable {
    private var groups: [Group]

    init(_ response: AssetLibraryRefDataResponse) {
        var sizesBySpecID: [String: PixelBounds] = [:]
        var specIDsByGroup: [String: [String]] = [:]
        var profiles: [String: Group] = [:]

        for item in response.data {
            for spec in item.attributes?.imageSpecs ?? [] {
                guard let specID = spec.specId, let bounds = spec.dimensions?.bounds else { continue }

                sizesBySpecID[specID] = bounds
            }
            for placementType in item.attributes?.placementTypes ?? [] where placementType.placementTypeId == "APP_SCREENSHOT" {
                for mapping in placementType.specMappings ?? [] {
                    guard let groupID = mapping.placementGroupId else { continue }

                    specIDsByGroup[groupID, default: []].append(contentsOf: mapping.specs ?? [])
                }
            }
            for profile in item.attributes?.placementProfileGroups ?? [] {
                guard let groupID = profile.placementProfileGroupId else { continue }

                var group = profiles[groupID] ?? Group(id: groupID, displayClassID: nil, platform: nil, screenshotSizes: [])
                group.displayClassID = group.displayClassID ?? profile.displayClassId
                group.platform = group.platform ?? profile.platform
                profiles[groupID] = group
            }
        }

        groups = profiles.values.map { profile in
            var group = profile
            let bounds = (specIDsByGroup[profile.id] ?? []).compactMap { sizesBySpecID[$0] }
            group.screenshotSizes = unique(bounds)
            return group
        }
    }

    func placementGroup(for display: StoreDisplay) throws -> AssetLibraryGroup {
        var candidates = groups.filter { group in
            if let displayClassID = display.displayClassID {
                return group.displayClassID == displayClassID && group.isAppStore
            }
            if let platform = display.placementPlatform {
                return group.platform == platform
            }
            return false
        }
        if candidates.isEmpty {
            throw PrepareVersionError("App Store Connect has no placement group for `\(display.rawValue)`.")
        }

        if let size = display.screenshotSize {
            let matched = candidates.filter { group in
                group.screenshotSizes.contains { bounds in
                    bounds.contains(width: size.width, height: size.height)
                        || bounds.contains(width: size.height, height: size.width)
                }
            }
            if matched.isEmpty {
                let listed = listedSizes(in: candidates)
                throw PrepareVersionError(
                    "`\(display.rawValue)` (\(size.width)x\(size.height)) does not match a placement group. Accepted sizes: \(listed)."
                )
            }
            candidates = matched
        }

        guard candidates.count == 1, let group = candidates.first else {
            throw PrepareVersionError(
                "`\(display.rawValue)` matches \(candidates.count) placement groups: \(candidates.map(\.id).sorted().joined(separator: ", "))."
            )
        }

        return AssetLibraryGroup(id: group.id, screenshotSizes: group.screenshotSizes)
    }

    private func listedSizes(in groups: [Group]) -> String {
        let labels = unique(groups.flatMap(\.screenshotSizes)).map(\.label).sorted()
        if labels.isEmpty {
            return "none listed"
        }
        return labels.joined(separator: ", ")
    }
}

private struct Group: Sendable {
    var id: String
    var displayClassID: String?
    var platform: String?
    var screenshotSizes: [PixelBounds]

    var isAppStore: Bool {
        guard let platform else { return true }

        return platform == "IPHONE_APP_STORE" || platform == "IPAD_APP_STORE" || platform == "MAC_APP_STORE"
    }
}

private func unique(_ bounds: [PixelBounds]) -> [PixelBounds] {
    var seen: [PixelBounds] = []
    for bound in bounds where !seen.contains(bound) {
        seen.append(bound)
    }
    return seen
}

struct AssetLibraryRefDataResponse: Decodable, Sendable {
    struct Item: Decodable, Sendable {
        var attributes: Attributes?
    }

    struct Attributes: Decodable, Sendable {
        var imageSpecs: [ImageSpec]?
        var placementProfileGroups: [Profile]?
        var placementTypes: [PlacementType]?
    }

    struct ImageSpec: Decodable, Sendable {
        var dimensions: Dimensions?
        var specId: String?
    }

    struct Dimensions: Decodable, Sendable {
        var maxHeight: Int?
        var maxWidth: Int?
        var minHeight: Int?
        var minWidth: Int?

        var bounds: PixelBounds? {
            guard let minWidth, let maxWidth, let minHeight, let maxHeight else { return nil }

            return PixelBounds(minWidth: minWidth, maxWidth: maxWidth, minHeight: minHeight, maxHeight: maxHeight)
        }
    }

    struct Profile: Decodable, Sendable {
        var displayClassId: String?
        var placementProfileGroupId: String?
        var platform: String?
    }

    struct PlacementType: Decodable, Sendable {
        var placementTypeId: String?
        var specMappings: [SpecMapping]?
    }

    struct SpecMapping: Decodable, Sendable {
        var placementGroupId: String?
        var specs: [String]?
    }

    var data: [Item]
}
