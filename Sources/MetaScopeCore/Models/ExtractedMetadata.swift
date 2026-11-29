import Foundation

// MARK: - Generator Type

public enum GeneratorType: String, Sendable, CaseIterable, Codable {
    case comfyUI = "ComfyUI"
    case automatic1111 = "A1111 / Forge"
    case novelAI = "NovelAI"
    case invokeAI = "InvokeAI"
    case swarmUI = "SwarmUI"
    case fooocus = "Fooocus"
    case drawThings = "Draw Things"
    case midjourney = "Midjourney"
    case generic = "Standard EXIF / Metadata"
    case none = "No Metadata"
}

// MARK: - Prompt Entry

public struct PromptSection: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable, Hashable {
        case positive = "Positive Prompt"
        case negative = "Negative Prompt"
        case character = "Character Prompt"
        case style = "Style / Auxiliary"
    }

    public let id: UUID
    public let kind: Kind
    public let label: String
    public let text: String
    public let sourceNode: String?

    public init(
        id: UUID = UUID(),
        kind: Kind,
        label: String? = nil,
        text: String,
        sourceNode: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.label = label ?? kind.rawValue
        self.text = text
        self.sourceNode = sourceNode
    }
}

// MARK: - Civitai AIR URN Parser

public struct CivitaiAIR: Hashable, Sendable {
    public let ecosystem: String?
    public let resourceType: String?
    public let modelID: Int
    public let versionID: Int?

    /// Parses Civitai AIR URNs such as:
    /// - `urn:air:sdxl:checkpoint:civitai:477851@834838`
    /// - `urn:air:other:upscaler:civitai:147759@164821`
    /// - `urn:air:flux1:lora:civitai:12345`
    /// - `civitai:477851@834838`
    public static func parse(_ input: String) -> CivitaiAIR? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)

        // Full AIR URN: urn:air:<ecosystem>:<type>:civitai:<modelId>[@<versionId>]
        if let regex = try? NSRegularExpression(
            pattern: #"^urn:air:([^:]+):([^:]+):civitai:(\d+)(?:@(\d+))?$"#,
            options: [.caseInsensitive]
        ),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let ecoRange = Range(match.range(at: 1), in: trimmed),
           let typeRange = Range(match.range(at: 2), in: trimmed),
           let modelRange = Range(match.range(at: 3), in: trimmed),
           let modelID = Int(trimmed[modelRange]) {
            let versionID = Range(match.range(at: 4), in: trimmed).flatMap { Int(trimmed[$0]) }
            return CivitaiAIR(
                ecosystem: String(trimmed[ecoRange]),
                resourceType: String(trimmed[typeRange]),
                modelID: modelID,
                versionID: versionID
            )
        }

        // Compact Civitai ref: civitai:<modelId>[@<versionId>]
        if let regex = try? NSRegularExpression(
            pattern: #"^civitai:(\d+)(?:@(\d+))?$"#,
            options: [.caseInsensitive]
        ),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let modelRange = Range(match.range(at: 1), in: trimmed),
           let modelID = Int(trimmed[modelRange]) {
            let versionID = Range(match.range(at: 2), in: trimmed).flatMap { Int(trimmed[$0]) }
            return CivitaiAIR(ecosystem: nil, resourceType: nil, modelID: modelID, versionID: versionID)
        }

        return nil
    }

    public var directURL: URL? {
        if let versionID {
            return URL(string: "https://civitai.com/models/\(modelID)?modelVersionId=\(versionID)")
        }
        return URL(string: "https://civitai.com/models/\(modelID)")
    }
}

// MARK: - Model & Resource References

public struct ModelReference: Identifiable, Hashable, Sendable {
    public enum Category: String, Sendable, CaseIterable, Hashable {
        case checkpoint = "Checkpoint"
        case unet = "UNET / Diffusion"
        case lora = "LoRA"
        case vae = "VAE"
        case clip = "CLIP / Text Encoder"
        case controlNet = "ControlNet"
        case upscaler = "Upscaler"
        case embedding = "Embedding"
        case ipAdapter = "IP-Adapter / Vision"
        case other = "Model"

        public var sortOrder: Int {
            switch self {
            case .checkpoint: return 0
            case .unet: return 1
            case .lora: return 2
            case .vae: return 3
            case .clip: return 4
            case .controlNet: return 5
            case .upscaler: return 6
            case .ipAdapter: return 7
            case .embedding: return 8
            case .other: return 9
            }
        }
    }

    public let id: UUID
    public let category: Category
    public let name: String
    public let strengthModel: Double?
    public let strengthClip: Double?
    public let hash: String?
    public let sourceNode: String?

    // Civitai identifiers & resolved metadata
    public let civitaiModelID: Int?
    public let civitaiVersionID: Int?
    public let resolvedName: String?
    public let resolvedVersionName: String?
    public let resolvedBaseModel: String?
    public let resolvedFileName: String?

    public init(
        id: UUID = UUID(),
        category: Category,
        name: String,
        strengthModel: Double? = nil,
        strengthClip: Double? = nil,
        hash: String? = nil,
        sourceNode: String? = nil,
        civitaiModelID: Int? = nil,
        civitaiVersionID: Int? = nil,
        resolvedName: String? = nil,
        resolvedVersionName: String? = nil,
        resolvedBaseModel: String? = nil,
        resolvedFileName: String? = nil
    ) {
        self.id = id
        self.category = category
        self.name = name
        self.strengthModel = strengthModel
        self.strengthClip = strengthClip
        self.hash = hash
        self.sourceNode = sourceNode

        let parsedAIR = CivitaiAIR.parse(name)
        self.civitaiModelID = civitaiModelID ?? parsedAIR?.modelID
        self.civitaiVersionID = civitaiVersionID ?? parsedAIR?.versionID
        self.resolvedName = resolvedName
        self.resolvedVersionName = resolvedVersionName
        self.resolvedBaseModel = resolvedBaseModel
        self.resolvedFileName = resolvedFileName
    }

    public var isAIRIdentifier: Bool {
        CivitaiAIR.parse(name) != nil
    }

    public var displayName: String {
        if let resolvedName, !resolvedName.isEmpty {
            return resolvedName
        }
        return rawDisplayName
    }

    public var rawDisplayName: String {
        let components = name.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        return components.last.map(String.init) ?? name
    }

    public var directCivitaiURL: URL? {
        if let modelID = civitaiModelID {
            if let versionID = civitaiVersionID {
                return URL(string: "https://civitai.com/models/\(modelID)?modelVersionId=\(versionID)")
            }
            return URL(string: "https://civitai.com/models/\(modelID)")
        }
        return nil
    }

    public var canResolveOnline: Bool {
        civitaiVersionID != nil || civitaiModelID != nil || (hash?.isEmpty == false)
    }

    public var weightDescription: String? {
        guard let sm = strengthModel else { return nil }
        let formattedSM = Self.formatNumber(sm)
        if let sc = strengthClip, abs(sc - sm) > 0.0001 {
            return "\(formattedSM) / clip \(Self.formatNumber(sc))"
        }
        return formattedSM
    }

    public var copyText: String {
        var parts = [displayName]
        if let version = resolvedVersionName, !version.isEmpty,
           !displayName.localizedCaseInsensitiveContains(version) {
            parts.append("(\(version))")
        }
        if let weight = weightDescription {
            parts.append("[weight: \(weight)]")
        }
        if let url = directCivitaiURL {
            parts.append("— \(url.absoluteString)")
        } else if let hash, !hash.isEmpty {
            parts.append("[\(hash)]")
        }
        return parts.joined(separator: " ")
    }

    public func applyingResolved(
        modelID: Int?,
        versionID: Int?,
        name: String?,
        versionName: String?,
        baseModel: String?,
        fileName: String?
    ) -> ModelReference {
        ModelReference(
            id: id,
            category: category,
            name: self.name,
            strengthModel: strengthModel,
            strengthClip: strengthClip,
            hash: hash,
            sourceNode: sourceNode,
            civitaiModelID: modelID ?? civitaiModelID,
            civitaiVersionID: versionID ?? civitaiVersionID,
            resolvedName: name ?? resolvedName,
            resolvedVersionName: versionName ?? resolvedVersionName,
            resolvedBaseModel: baseModel ?? resolvedBaseModel,
            resolvedFileName: fileName ?? resolvedFileName
        )
    }

    private static func formatNumber(_ value: Double) -> String {
        let rounded = (value * 1000).rounded() / 1000
        if rounded == rounded.rounded() {
            return String(format: "%.1f", rounded)
        }
        return String(format: "%g", rounded)
    }
}

// MARK: - Key-Value Parameter

public struct MetadataParameter: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let key: String
    public let value: String
    public let isMonospace: Bool

    public init(
        id: UUID = UUID(),
        key: String,
        value: String,
        isMonospace: Bool = true
    ) {
        self.id = id
        self.key = key
        self.value = value
        self.isMonospace = isMonospace
    }
}

// MARK: - ComfyUI Node Summary

public struct ComfyNodeSummary: Identifiable, Hashable, Sendable {
    public let id: String
    public let classType: String
    public let title: String?
    public let inputs: [MetadataParameter]

    public init(
        id: String,
        classType: String,
        title: String? = nil,
        inputs: [MetadataParameter]
    ) {
        self.id = id
        self.classType = classType
        self.title = title
        self.inputs = inputs
    }

    public var displayTitle: String {
        if let title, !title.isEmpty, title != classType {
            return "\(title) (\(classType))"
        }
        return classType
    }
}

// MARK: - Raw Metadata Entry

public struct RawMetadataEntry: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let source: String
    public let key: String
    public let value: String
    public let isJSON: Bool

    public init(
        id: UUID = UUID(),
        source: String,
        key: String,
        value: String,
        isJSON: Bool = false
    ) {
        self.id = id
        self.source = source
        self.key = key
        self.value = value
        self.isJSON = isJSON
    }
}

// MARK: - Image File Info

public struct ImageFileInfo: Hashable, Sendable {
    public let fileName: String
    public let fileURL: URL?
    public let format: String
    public let width: Int
    public let height: Int
    public let fileSizeBytes: Int64
    public let colorSpace: String?
    public let bitDepth: Int?
    public let hasAlpha: Bool
    public let createdAt: Date?
    public let modifiedAt: Date?

    public init(
        fileName: String,
        fileURL: URL? = nil,
        format: String,
        width: Int,
        height: Int,
        fileSizeBytes: Int64,
        colorSpace: String? = nil,
        bitDepth: Int? = nil,
        hasAlpha: Bool = false,
        createdAt: Date? = nil,
        modifiedAt: Date? = nil
    ) {
        self.fileName = fileName
        self.fileURL = fileURL
        self.format = format
        self.width = width
        self.height = height
        self.fileSizeBytes = fileSizeBytes
        self.colorSpace = colorSpace
        self.bitDepth = bitDepth
        self.hasAlpha = hasAlpha
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }

    public var resolutionString: String {
        guard width > 0 && height > 0 else { return "Unknown" }
        return "\(width) × \(height)"
    }

    public var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    public var aspectRatioString: String? {
        guard width > 0 && height > 0 else { return nil }
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let d = gcd(width, height)
        let rw = width / d
        let rh = height / d
        if rw <= 32 && rh <= 32 {
            return "\(rw):\(rh)"
        }
        let ratio = Double(width) / Double(height)
        return String(format: "%.2f:1", ratio)
    }
}

// MARK: - Complete Extracted Result

public struct ExtractedMetadata: Identifiable, Sendable {
    public let id: UUID
    public let fileInfo: ImageFileInfo
    public let generator: GeneratorType
    public let generatorDetails: String?
    public let extractionSource: String?
    public let isStealthMetadata: Bool
    public let prompts: [PromptSection]
    public let models: [ModelReference]
    public let parameters: [MetadataParameter]
    public let extraParameters: [MetadataParameter]
    public let comfyNodes: [ComfyNodeSummary]
    public let rawPromptJSON: String?
    public let rawWorkflowJSON: String?
    public let rawEntries: [RawMetadataEntry]

    public init(
        id: UUID = UUID(),
        fileInfo: ImageFileInfo,
        generator: GeneratorType,
        generatorDetails: String? = nil,
        extractionSource: String? = nil,
        isStealthMetadata: Bool = false,
        prompts: [PromptSection] = [],
        models: [ModelReference] = [],
        parameters: [MetadataParameter] = [],
        extraParameters: [MetadataParameter] = [],
        comfyNodes: [ComfyNodeSummary] = [],
        rawPromptJSON: String? = nil,
        rawWorkflowJSON: String? = nil,
        rawEntries: [RawMetadataEntry] = []
    ) {
        self.id = id
        self.fileInfo = fileInfo
        self.generator = generator
        self.generatorDetails = generatorDetails
        self.extractionSource = extractionSource
        self.isStealthMetadata = isStealthMetadata
        self.prompts = prompts
        self.models = models
        self.parameters = parameters
        self.extraParameters = extraParameters
        self.comfyNodes = comfyNodes
        self.rawPromptJSON = rawPromptJSON
        self.rawWorkflowJSON = rawWorkflowJSON
        self.rawEntries = rawEntries
    }

    public func withResolvedModels(_ updatedModels: [ModelReference]) -> ExtractedMetadata {
        ExtractedMetadata(
            id: id,
            fileInfo: fileInfo,
            generator: generator,
            generatorDetails: generatorDetails,
            extractionSource: extractionSource,
            isStealthMetadata: isStealthMetadata,
            prompts: prompts,
            models: updatedModels,
            parameters: parameters,
            extraParameters: extraParameters,
            comfyNodes: comfyNodes,
            rawPromptJSON: rawPromptJSON,
            rawWorkflowJSON: rawWorkflowJSON,
            rawEntries: rawEntries
        )
    }

    public var positivePrompts: [PromptSection] {
        prompts.filter { $0.kind == .positive || $0.kind == .character || $0.kind == .style }
    }

    public var negativePrompts: [PromptSection] {
        prompts.filter { $0.kind == .negative }
    }

    public var primaryPositivePrompt: String? {
        prompts.first(where: { $0.kind == .positive })?.text
    }

    public var primaryNegativePrompt: String? {
        prompts.first(where: { $0.kind == .negative })?.text
    }

    public var hasGenerationData: Bool {
        !prompts.isEmpty || !models.isEmpty || !parameters.isEmpty || rawWorkflowJSON != nil || rawPromptJSON != nil
    }

    public var modelsCopyText: String {
        models.map { "[\($0.category.rawValue)] \($0.copyText)" }.joined(separator: "\n")
    }

    public var parametersCopyText: String {
        (parameters + extraParameters)
            .map { "\($0.key): \($0.value)" }
            .joined(separator: "\n")
    }

    public var allPromptsCopyText: String {
        prompts.map { section in
            "\(section.label):\n\(section.text)"
        }.joined(separator: "\n\n")
    }

    public var fullSummaryCopyText: String {
        var blocks: [String] = []
        blocks.append("File: \(fileInfo.fileName) (\(fileInfo.resolutionString), \(fileInfo.format))")
        var genLine = "Generator: \(generator.rawValue)"
        if let details = generatorDetails, !details.isEmpty {
            genLine += " — \(details)"
        }
        if isStealthMetadata {
            genLine += " [Stealth PNG]"
        }
        blocks.append(genLine)

        if !prompts.isEmpty {
            blocks.append(allPromptsCopyText)
        }
        if !models.isEmpty {
            blocks.append("Models:\n" + modelsCopyText)
        }
        if !parameters.isEmpty || !extraParameters.isEmpty {
            blocks.append("Parameters:\n" + parametersCopyText)
        }
        return blocks.joined(separator: "\n\n")
    }
}
