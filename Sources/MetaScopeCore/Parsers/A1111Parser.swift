import Foundation

/// Parses AUTOMATIC1111, Forge, reForge, SD.Next, and Civitai Generator `parameters` strings.
public enum A1111Parser {
    public struct ParsedA1111Result: Sendable {
        public var prompts: [PromptSection] = []
        public var models: [ModelReference] = []
        public var parameters: [MetadataParameter] = []
        public var extraParameters: [MetadataParameter] = []
        public var generatorDetails: String?
    }

    public static func looksLikeA1111(_ text: String) -> Bool {
        let indicators = ["Steps:", "Sampler:", "CFG scale:", "Seed:", "Negative prompt:"]
        var hits = 0
        for token in indicators where text.contains(token) {
            hits += 1
        }
        return hits >= 2
    }

    public static func parse(_ rawText: String) -> ParsedA1111Result {
        var result = ParsedA1111Result()
        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalized.isEmpty else { return result }

        // Split into positive prompt, optional negative prompt, and parameter block
        let lines = normalized.components(separatedBy: "\n")
        var paramStartIndex: Int?
        for (idx, line) in lines.enumerated().reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Steps:") || (trimmed.contains("Steps:") && trimmed.contains("Sampler:")) {
                paramStartIndex = idx
                break
            }
        }

        let promptLines: [String]
        let paramBlock: String
        if let pIdx = paramStartIndex {
            promptLines = Array(lines[0..<pIdx])
            paramBlock = lines[pIdx...].joined(separator: "\n")
        } else {
            promptLines = lines
            paramBlock = ""
        }

        let promptBlock = promptLines.joined(separator: "\n")
        let positiveText: String
        let negativeText: String

        if let negRange = promptBlock.range(of: "Negative prompt:") {
            positiveText = String(promptBlock[..<negRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            negativeText = String(promptBlock[negRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            positiveText = promptBlock.trimmingCharacters(in: .whitespacesAndNewlines)
            negativeText = ""
        }

        if !positiveText.isEmpty {
            result.prompts.append(PromptSection(kind: .positive, text: positiveText))
        }
        if !negativeText.isEmpty {
            result.prompts.append(PromptSection(kind: .negative, text: negativeText))
        }

        // Parse comma-separated `Key: Value` pairs respecting quoted strings and nested `{...}` / `[...]`
        let pairs = parseKeyValuePairs(paramBlock)
        var pairMap: [String: String] = [:]
        for (k, v) in pairs {
            pairMap[k] = v
        }

        // Extract primary model, VAE, Hires upscaler
        var models: [ModelReference] = []
        var seenModels: Set<String> = []
        func addModel(_ model: ModelReference) {
            let key = "\(model.category.rawValue)::\(model.name.lowercased())"
            guard !model.name.isEmpty, !seenModels.contains(key) else { return }
            seenModels.insert(key)
            models.append(model)
        }

        if let modelName = pairMap["Model"] {
            addModel(ModelReference(category: .checkpoint, name: modelName, hash: pairMap["Model hash"]))
        }
        if let vaeName = pairMap["VAE"] {
            addModel(ModelReference(category: .vae, name: vaeName, hash: pairMap["VAE hash"]))
        }
        if let upscaler = pairMap["Hires upscaler"] {
            addModel(ModelReference(category: .upscaler, name: upscaler))
        }

        // Extract LoRA hashes map (`name: hash, name2: hash2`)
        var loraHashes: [String: String] = [:]
        if let rawLoraHashes = pairMap["Lora hashes"] {
            for (k, v) in parseKeyValuePairs(unquote(rawLoraHashes)) {
                loraHashes[k.lowercased()] = v
            }
        }
        if let rawHashes = pairMap["Hashes"], let json = JSONValue.parse(rawHashes)?.objectValue {
            for (k, v) in json {
                if let hash = v.stringValue {
                    if k.hasPrefix("lora:") {
                        let name = String(k.dropFirst(5))
                        loraHashes[name.lowercased()] = hash
                    } else if k == "model" && pairMap["Model"] == nil {
                        addModel(ModelReference(category: .checkpoint, name: "Checkpoint", hash: hash))
                    } else if k.hasPrefix("embed:") {
                        let name = String(k.dropFirst(6))
                        addModel(ModelReference(category: .embedding, name: name, hash: hash))
                    }
                }
            }
        }

        // Extract `<lora:name:weight>` and `<lyco:name:weight>` tags from positive prompt
        let loraMatches = extractPromptLoRAs(from: positiveText)
        for item in loraMatches {
            addModel(
                ModelReference(
                    category: .lora,
                    name: item.name,
                    strengthModel: item.strengthModel,
                    strengthClip: item.strengthClip,
                    hash: loraHashes[item.name.lowercased()]
                )
            )
        }

        // Also add any LoRAs from `Lora hashes` not already present in prompt tags
        for (name, hash) in loraHashes.sorted(by: { $0.key < $1.key }) {
            addModel(ModelReference(category: .lora, name: name, hash: hash))
        }

        // Extract Civitai resources JSON if present (supports modelName, air URN, or bare modelVersionId)
        if let civitaiRaw = pairMap["Civitai resources"], let arr = JSONValue.parse(civitaiRaw)?.arrayValue {
            for entry in arr {
                let type = (entry["type"]?.stringValue ?? "").lowercased()
                let air = entry["air"]?.stringValue
                let modelID = entry["modelId"]?.intValue.map(Int.init)
                let versionID = entry["modelVersionId"]?.intValue.map(Int.init)
                let explicitName = entry["modelName"]?.stringValue
                let versionName = entry["modelVersionName"]?.stringValue
                let weight = entry["weight"]?.doubleValue

                let fallbackName: String
                if let explicitName, !explicitName.isEmpty {
                    fallbackName = explicitName
                } else if let air, !air.isEmpty {
                    fallbackName = air
                } else if let versionID {
                    fallbackName = "civitai-version:\(versionID)"
                } else {
                    continue
                }

                let category: ModelReference.Category
                switch type {
                case "checkpoint": category = .checkpoint
                case "lora", "locon", "dora": category = .lora
                case "vae": category = .vae
                case "embed", "textualinversion": category = .embedding
                case "upscaler": category = .upscaler
                default: category = .other
                }
                addModel(
                    ModelReference(
                        category: category,
                        name: fallbackName,
                        strengthModel: weight,
                        civitaiModelID: modelID,
                        civitaiVersionID: versionID,
                        resolvedName: explicitName,
                        resolvedVersionName: versionName
                    )
                )
            }
        }

        // Extract TI hashes (embeddings)
        if let tiRaw = pairMap["TI hashes"] {
            for (k, v) in parseKeyValuePairs(unquote(tiRaw)) {
                addModel(ModelReference(category: .embedding, name: k, hash: v))
            }
        }

        result.models = models.sorted { lhs, rhs in
            if lhs.category.sortOrder != rhs.category.sortOrder {
                return lhs.category.sortOrder < rhs.category.sortOrder
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }

        // Organize primary vs extra parameters
        let primaryKeys = [
            "Seed", "Steps", "CFG scale", "Distilled CFG Scale",
            "Sampler", "Schedule type", "Size", "Clip skip",
            "Denoising strength", "Hires upscale", "Hires steps", "Version"
        ]
        let omittedFromParams: Set<String> = [
            "Model", "Model hash", "VAE", "VAE hash",
            "Lora hashes", "TI hashes", "Hashes", "Civitai resources", "Hires upscaler"
        ]

        var addedKeys: Set<String> = []
        for key in primaryKeys {
            if let val = pairMap[key], !val.isEmpty {
                result.parameters.append(MetadataParameter(key: key, value: unquote(val)))
                addedKeys.insert(key)
            }
        }
        for (key, val) in pairs {
            if !addedKeys.contains(key) && !omittedFromParams.contains(key) && !val.isEmpty {
                result.extraParameters.append(MetadataParameter(key: key, value: unquote(val)))
            }
        }

        if let version = pairMap["Version"] {
            result.generatorDetails = unquote(version)
        }

        return result
    }

    // MARK: - Helpers

    private static func parseKeyValuePairs(_ text: String) -> [(String, String)] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        var braceDepth = 0
        var bracketDepth = 0
        var prevChar: Character?

        for ch in text {
            if ch == "\"" && prevChar != "\\" && braceDepth == 0 && bracketDepth == 0 {
                inQuotes.toggle()
                current.append(ch)
            } else if !inQuotes && ch == "{" {
                braceDepth += 1
                current.append(ch)
            } else if !inQuotes && ch == "}" {
                braceDepth = max(0, braceDepth - 1)
                current.append(ch)
            } else if !inQuotes && ch == "[" {
                bracketDepth += 1
                current.append(ch)
            } else if !inQuotes && ch == "]" {
                bracketDepth = max(0, bracketDepth - 1)
                current.append(ch)
            } else if ch == "," && !inQuotes && braceDepth == 0 && bracketDepth == 0 {
                tokens.append(current)
                current = ""
            } else {
                current.append(ch)
            }
            prevChar = ch
        }
        if !current.isEmpty {
            tokens.append(current)
        }

        var pairs: [(String, String)] = []
        for token in tokens {
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let colonIdx = trimmed.firstIndex(of: ":") else { continue }
            let key = String(trimmed[..<colonIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            let val = String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty {
                pairs.append((key, val))
            }
        }
        return pairs
    }

    private static func extractPromptLoRAs(from prompt: String) -> [(name: String, strengthModel: Double?, strengthClip: Double?)] {
        guard let regex = try? NSRegularExpression(
            pattern: #"<(?:lora|lyco|hypernet):([^:>]+):([+-]?[0-9]*\.?[0-9]+)(?::([+-]?[0-9]*\.?[0-9]+))?(?:[^>]*)>"#,
            options: [.caseInsensitive]
        ) else {
            return []
        }

        let matches = regex.matches(in: prompt, range: NSRange(prompt.startIndex..., in: prompt))
        return matches.compactMap { match in
            guard let nameRange = Range(match.range(at: 1), in: prompt) else { return nil }
            let name = String(prompt[nameRange]).trimmingCharacters(in: .whitespaces)
            let sm = Range(match.range(at: 2), in: prompt).flatMap { Double(prompt[$0]) }
            let sc = Range(match.range(at: 3), in: prompt).flatMap { Double(prompt[$0]) }
            return (name, sm, sc)
        }
    }

    private static func unquote(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= 2 && trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") {
            return String(trimmed.dropFirst().dropLast())
        }
        return trimmed
    }
}
