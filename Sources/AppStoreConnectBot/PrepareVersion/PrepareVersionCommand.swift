import ArgumentParser

struct PrepareVersionCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "prepare-version",
        abstract: "Create or update an App Store version and its metadata."
    )

    @OptionGroup
    var common: CommonOptions

    @Option(name: .long, help: "Platform (iOS, macOS)")
    var platform: AppPlatform

    @Option(name: .long, help: "Version String")
    var version: String

    @Option(name: .long, help: "Copyright. Pass \"\" to clear it.")
    var copyright: String?

    @Option(name: .long, help: "App Name, as locale=text or locale=@file. An empty value clears it.")
    var name: [String] = []

    @Option(name: .long, help: "Subtitle, as locale=text or locale=@file. An empty value clears it.")
    var subtitle: [String] = []

    @Option(name: .long, help: "Privacy Policy URL, as locale=text or locale=@file. An empty value clears it.")
    var privacyPolicyURL: [String] = []

    @Option(name: .long, help: "Privacy Policy Text, as locale=text or locale=@file. An empty value clears it.")
    var privacyPolicyText: [String] = []

    @Option(name: .long, help: "Privacy Choices URL, as locale=text or locale=@file. An empty value clears it.")
    var privacyChoicesURL: [String] = []

    @Option(name: .long, help: "Description, as locale=text or locale=@file. An empty value clears it.")
    var description: [String] = []

    @Option(name: .long, help: "Keywords, as locale=text or locale=@file. An empty value clears it.")
    var keywords: [String] = []

    @Option(name: .long, help: "Promotional Text, as locale=text or locale=@file. An empty value clears it.")
    var promotionalText: [String] = []

    @Option(name: .long, help: "What's New, as locale=text or locale=@file. An empty value clears it.")
    var whatsNew: [String] = []

    @Option(name: .long, help: "Support URL, as locale=text or locale=@file. An empty value clears it.")
    var supportURL: [String] = []

    @Option(name: .long, help: "Marketing URL, as locale=text or locale=@file. An empty value clears it.")
    var marketingURL: [String] = []

    @Option(
        name: .long,
        help: "Screenshot file, as locale/size=@file. Repeat in App Store order. locale/size= clears that size. Sizes are iPhone, iPhoneDuo, iPad, and Mac."
    )
    var screenshot: [String] = []

    @Option(
        name: .long,
        help: "Preview file, as locale/size=@file or locale/size=@file,frame=time. Repeat in App Store order. A size allows at most 3. locale/size= clears that size. Sizes are iPhone, iPhoneDuo, iPad, and Mac."
    )
    var preview: [String] = []

    @Option(name: .long, help: "Review Notes. Text, @file, or \"\" to clear.")
    var reviewNotes: String?

    @Option(name: .long, help: "Demo Account Name. Pass \"\" to clear it.")
    var demoAccountName: String?

    @Option(name: .long, help: "Demo Account Password. Pass \"\" to clear it.")
    var demoAccountPassword: String?

    @Option(name: .long, help: "Demo Account Required (true or false)")
    var demoAccountRequired: Bool?

    @Option(name: .long, help: "Contact First Name. Pass \"\" to clear it.")
    var contactFirstName: String?

    @Option(name: .long, help: "Contact Last Name. Pass \"\" to clear it.")
    var contactLastName: String?

    @Option(name: .long, help: "Contact Phone. Pass \"\" to clear it.")
    var contactPhone: String?

    @Option(name: .long, help: "Contact Email. Pass \"\" to clear it.")
    var contactEmail: String?

    @Option(
        name: .long,
        help: "Review attachment file, as @file. Repeat to replace every attachment. Pass \"\" to clear them."
    )
    var reviewAttachment: [String] = []

    func validate() throws {
        _ = try parsedInput()
    }

    mutating func run() async throws {
        let worker = try PrepareVersionWorker(
            service: common.service(),
            appID: common.appID,
            input: parsedInput()
        )
        try await worker.run()
    }

    private func parsedInput() throws -> PrepareVersionInput {
        try PrepareVersionInput.parse(
            platform: platform,
            version: version,
            copyright: copyright,
            name: name,
            subtitle: subtitle,
            privacyPolicyURL: privacyPolicyURL,
            privacyPolicyText: privacyPolicyText,
            privacyChoicesURL: privacyChoicesURL,
            description: description,
            keywords: keywords,
            promotionalText: promotionalText,
            whatsNew: whatsNew,
            supportURL: supportURL,
            marketingURL: marketingURL,
            screenshot: screenshot,
            preview: preview,
            reviewNotes: reviewNotes,
            demoAccountName: demoAccountName,
            demoAccountPassword: demoAccountPassword,
            demoAccountRequired: demoAccountRequired,
            contactFirstName: contactFirstName,
            contactLastName: contactLastName,
            contactPhone: contactPhone,
            contactEmail: contactEmail,
            reviewAttachment: reviewAttachment
        )
    }
}
