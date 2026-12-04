import ArgumentParser
import Bagbutik

enum AppPlatform: String, CaseIterable, ExpressibleByArgument {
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
