import ArgumentParser

enum ICloudContainerEnvironment: String, CaseIterable, ExpressibleByArgument {
    case development = "Development"
    case production = "Production"
}
