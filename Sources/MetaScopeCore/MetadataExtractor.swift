import Foundation

/// Main entry point for extracting and parsing AI generation metadata from any supported image file or buffer.
public enum MetadataExtractor {
    public static func extract(from url: URL) throws -> ExtractedMetadata {
        let container = try BinaryMetadataReader.read(from: url)
        return analyze(container)
    }

    public static func extract(data: Data, fileName: String = "Clipboard Image", fileURL: URL? = nil) -> ExtractedMetadata {
        let container = BinaryMetadataReader.read(data: data, fileName: fileName, fileURL: fileURL)
        return analyze(container)
    }

    // MARK: - Generator Detection & Routing

    public static func analyze(_ container: RawContainerData) -> ExtractedMetadata {
        let png = container.pngTextChunks
        let exif = container.exifFields
        let xmp = container.xmpFields

        // 1. ComfyUI (PNG `prompt` / `workflow`, or EXIF Make/Model/ImageDescription/UserComment, or JPEG COM, or Stealth)
        if let comfy = detectAndParseComfyUI(container: container) {
            return comfy
        }

        // 2. SwarmUI (`sui_image_params` inside PNG `parameters`, EXIF `UserComment`, or Stealth)
        let candidateTexts = allCandidateMetadataStrings(container: container)
        for (source, text, isStealth) in candidateTexts {
            if let json = JSONValue.parse(text), json["sui_image_params"] != nil {
                let parsed = OtherGeneratorsParser.parseSwarmUI(json)
                return buildMetadata(container: container, parsed: parsed, source: source, isStealth: isStealth)
            }
        }

        // 3. InvokeAI (`invokeai_metadata` or `sd-metadata` PNG chunk)
        if let invokeStr = png["invokeai_metadata"] ?? png["sd-metadata"],
           let json = JSONValue.parse(invokeStr) {
            let parsed = OtherGeneratorsParser.parseInvokeAI(json)
            return buildMetadata(container: container, parsed: parsed, source: "PNG invokeai_metadata", isStealth: false)
        }

        // 4. NovelAI (PNG `Software: NovelAI` + `Comment` JSON, OR Stealth PNG JSON with `uc`/`v4_prompt`/`scale`)
        if let commentStr = png["Comment"],
           let commentJSON = JSONValue.parse(commentStr),
           (png["Software"]?.lowercased().contains("novelai") == true || looksLikeNovelAIJSON(commentJSON)) {
            let parsed = OtherGeneratorsParser.parseNovelAI(
                commentJSON: commentJSON,
                description: png["Description"],
                source: png["Source"],
                software: png["Software"]
            )
            return buildMetadata(container: container, parsed: parsed, source: "PNG Comment", isStealth: false)
        }
        if let stealth = container.stealthPayload, let stealthJSON = JSONValue.parse(stealth) {
            // Stealth PNG from NovelAI wraps `Comment` inside top-level JSON or directly as NovelAI fields
            if let innerCommentStr = stealthJSON["Comment"]?.stringValue,
               let innerJSON = JSONValue.parse(innerCommentStr) {
                let parsed = OtherGeneratorsParser.parseNovelAI(
                    commentJSON: innerJSON,
                    description: stealthJSON["Description"]?.stringValue,
                    source: stealthJSON["Source"]?.stringValue,
                    software: stealthJSON["Software"]?.stringValue
                )
                return buildMetadata(
                    container: container,
                    parsed: parsed,
                    source: "Stealth (\(container.stealthMode ?? "LSB"))",
                    isStealth: true
                )
            } else if looksLikeNovelAIJSON(stealthJSON) {
                let parsed = OtherGeneratorsParser.parseNovelAI(commentJSON: stealthJSON)
                return buildMetadata(
                    container: container,
                    parsed: parsed,
                    source: "Stealth (\(container.stealthMode ?? "LSB"))",
                    isStealth: true
                )
            }
        }

        // 5. Fooocus JSON (PNG `parameters` or `Comment` with `base_model` / `sharpness` / `guidance_scale`)
        for (source, text, isStealth) in candidateTexts {
            if let json = JSONValue.parse(text), looksLikeFooocusJSON(json) {
                let parsed = OtherGeneratorsParser.parseFooocus(json)
                return buildMetadata(container: container, parsed: parsed, source: source, isStealth: isStealth)
            }
        }

        // 6. Draw Things (XMP `dc:description` or EXIF `UserComment` JSON with `c`, `uc`, `model`, `scale`)
        for (source, text, isStealth) in candidateTexts {
            if let json = JSONValue.parse(text), looksLikeDrawThingsJSON(json) {
                let parsed = OtherGeneratorsParser.parseDrawThings(json)
                return buildMetadata(container: container, parsed: parsed, source: source, isStealth: isStealth)
            }
        }

        // 7. AUTOMATIC1111 / Forge / reForge / Civitai (`parameters`, EXIF `UserComment`, JPEG COM, Stealth)
        for (source, text, isStealth) in candidateTexts {
            if A1111Parser.looksLikeA1111(text) {
                let parsed = A1111Parser.parse(text)
                return ExtractedMetadata(
                    fileInfo: container.fileInfo,
                    generator: .automatic1111,
                    generatorDetails: parsed.generatorDetails,
                    extractionSource: source,
                    isStealthMetadata: isStealth,
                    prompts: parsed.prompts,
                    models: parsed.models,
                    parameters: parsed.parameters,
                    extraParameters: parsed.extraParameters,
                    rawEntries: container.rawEntries
                )
            }
        }

        // 8. Midjourney (`Description` PNG chunk or EXIF `ImageDescription` / XMP `dc:description`)
        if let desc = png["Description"] ?? exif["ImageDescription"] ?? xmp["dc:description"],
           OtherGeneratorsParser.looksLikeMidjourney(description: desc, author: png["Author"]) {
            let parsed = OtherGeneratorsParser.parseMidjourney(description: desc, author: png["Author"])
            return buildMetadata(container: container, parsed: parsed, source: "Description", isStealth: false)
        }

        // 9. Generic EXIF / PNG Text Fallback
        if !container.rawEntries.isEmpty {
            let extraParams = container.rawEntries.prefix(30).map {
                MetadataParameter(key: "\($0.source): \($0.key)", value: $0.value, isMonospace: $0.isJSON)
            }
            return ExtractedMetadata(
                fileInfo: container.fileInfo,
                generator: .generic,
                extractionSource: container.rawEntries.first?.source,
                isStealthMetadata: container.stealthPayload != nil,
                extraParameters: extraParams,
                rawEntries: container.rawEntries
            )
        }

        return ExtractedMetadata(
            fileInfo: container.fileInfo,
            generator: .none,
            rawEntries: []
        )
    }

    // MARK: - ComfyUI Multi-Container Detector

    private static func detectAndParseComfyUI(container: RawContainerData) -> ExtractedMetadata? {
        var rawPrompt: String?
        var rawWorkflow: String?
        var sourceLabel = "PNG Chunks"
        var isStealth = false

        // A. Direct PNG chunks (`prompt`, `workflow`, `Prompt`, `Workflow`)
        if let p = container.pngTextChunks["prompt"] ?? container.pngTextChunks["Prompt"] {
            rawPrompt = p
        }
        if let w = container.pngTextChunks["workflow"] ?? container.pngTextChunks["Workflow"] {
            rawWorkflow = w
        }

        // B. EXIF fields (ComfyUI WebP/JPEG save nodes often store `Prompt: {...}` in Make / Model / ImageDescription / UserComment!)
        if rawPrompt == nil && rawWorkflow == nil {
            for (field, val) in container.exifFields {
                let cleaned = stripPrefix(val, prefixes: ["Prompt:", "prompt:", "Workflow:", "workflow:"])
                if let json = JSONValue.parse(cleaned) {
                    if ComfyUIParser.isComfyPromptJSON(json) {
                        rawPrompt = cleaned
                        sourceLabel = "EXIF \(field)"
                    } else if ComfyUIParser.isComfyWorkflowJSON(json) {
                        rawWorkflow = cleaned
                        sourceLabel = "EXIF \(field)"
                    } else if let nestedPrompt = json["prompt"]?.stringValue ?? (json["prompt"] != nil ? extractSubJSON(from: cleaned, key: "prompt") : nil) {
                        rawPrompt = nestedPrompt
                        sourceLabel = "EXIF \(field)"
                    }
                    if let nestedWf = json["workflow"]?.stringValue ?? (json["workflow"] != nil ? extractSubJSON(from: cleaned, key: "workflow") : nil) {
                        rawWorkflow = nestedWf
                    }
                }
            }
        }

        // C. JPEG COM comments
        if rawPrompt == nil && rawWorkflow == nil {
            for comment in container.jpegComments {
                let cleaned = stripPrefix(comment, prefixes: ["Prompt:", "Workflow:"])
                if let json = JSONValue.parse(cleaned) {
                    if ComfyUIParser.isComfyPromptJSON(json) {
                        rawPrompt = cleaned
                        sourceLabel = "JPEG Comment"
                    } else if ComfyUIParser.isComfyWorkflowJSON(json) {
                        rawWorkflow = cleaned
                        sourceLabel = "JPEG Comment"
                    }
                }
            }
        }

        // D. Stealth PNG JSON containing ComfyUI `prompt` or `workflow`
        if rawPrompt == nil && rawWorkflow == nil, let stealth = container.stealthPayload, let json = JSONValue.parse(stealth) {
            if ComfyUIParser.isComfyPromptJSON(json) {
                rawPrompt = stealth
                sourceLabel = "Stealth (\(container.stealthMode ?? "LSB"))"
                isStealth = true
            } else if ComfyUIParser.isComfyWorkflowJSON(json) {
                rawWorkflow = stealth
                sourceLabel = "Stealth (\(container.stealthMode ?? "LSB"))"
                isStealth = true
            } else if json["prompt"] != nil || json["workflow"] != nil {
                if let pStr = json["prompt"]?.stringValue {
                    rawPrompt = pStr
                } else if let pRaw = extractSubJSON(from: stealth, key: "prompt") {
                    rawPrompt = pRaw
                }
                if let wStr = json["workflow"]?.stringValue {
                    rawWorkflow = wStr
                } else if let wRaw = extractSubJSON(from: stealth, key: "workflow") {
                    rawWorkflow = wRaw
                }
                if rawPrompt != nil || rawWorkflow != nil {
                    sourceLabel = "Stealth (\(container.stealthMode ?? "LSB"))"
                    isStealth = true
                }
            }
        }

        let promptJSON = rawPrompt.flatMap(JSONValue.parse)
        let workflowJSON = rawWorkflow.flatMap(JSONValue.parse)

        let hasValidPrompt = promptJSON.map(ComfyUIParser.isComfyPromptJSON) ?? false
        let hasValidWorkflow = workflowJSON.map(ComfyUIParser.isComfyWorkflowJSON) ?? false

        guard hasValidPrompt || hasValidWorkflow else { return nil }

        let parsed = ComfyUIParser.parse(
            promptJSON: hasValidPrompt ? promptJSON : nil,
            workflowJSON: hasValidWorkflow ? workflowJSON : nil
        )

        return ExtractedMetadata(
            fileInfo: container.fileInfo,
            generator: .comfyUI,
            generatorDetails: parsed.generatorDetails,
            extractionSource: sourceLabel,
            isStealthMetadata: isStealth,
            prompts: parsed.prompts,
            models: parsed.models,
            parameters: parsed.parameters,
            extraParameters: parsed.extraParameters,
            comfyNodes: parsed.nodes,
            rawPromptJSON: rawPrompt.map(JSONValue.prettyPrint),
            rawWorkflowJSON: rawWorkflow.map(JSONValue.prettyPrint),
            rawEntries: container.rawEntries
        )
    }

    // MARK: - Helpers

    private static func buildMetadata(
        container: RawContainerData,
        parsed: GenericGeneratorResult,
        source: String,
        isStealth: Bool
    ) -> ExtractedMetadata {
        ExtractedMetadata(
            fileInfo: container.fileInfo,
            generator: parsed.generator,
            generatorDetails: parsed.generatorDetails,
            extractionSource: source,
            isStealthMetadata: isStealth,
            prompts: parsed.prompts,
            models: parsed.models,
            parameters: parsed.parameters,
            extraParameters: parsed.extraParameters,
            rawEntries: container.rawEntries
        )
    }

    private static func allCandidateMetadataStrings(container: RawContainerData) -> [(source: String, text: String, isStealth: Bool)] {
        var list: [(String, String, Bool)] = []
        if let p = container.pngTextChunks["parameters"] { list.append(("PNG parameters", p, false)) }
        if let c = container.pngTextChunks["Comment"] { list.append(("PNG Comment", c, false)) }
        if let d = container.pngTextChunks["Description"] { list.append(("PNG Description", d, false)) }
        if let uc = container.exifFields["UserComment"] { list.append(("EXIF UserComment", uc, false)) }
        if let xp = container.exifFields["XPComment"] { list.append(("EXIF XPComment", xp, false)) }
        if let desc = container.exifFields["ImageDescription"] { list.append(("EXIF ImageDescription", desc, false)) }
        if let xmpDesc = container.xmpFields["dc:description"] { list.append(("XMP dc:description", xmpDesc, false)) }
        if let xmpUC = container.xmpFields["exif:UserComment"] { list.append(("XMP UserComment", xmpUC, false)) }
        for comment in container.jpegComments {
            list.append(("JPEG Comment", comment, false))
        }
        if let stealth = container.stealthPayload {
            list.append(("Stealth (\(container.stealthMode ?? "LSB"))", stealth, true))
        }
        return list
    }

    private static func looksLikeNovelAIJSON(_ json: JSONValue) -> Bool {
        if json["c"]?.stringValue != nil && json["model"]?.stringValue != nil {
            return false // Draw Things uses `c` + `uc` + `model`
        }
        return json["v4_prompt"] != nil
            || (json["uc"] != nil && json["scale"] != nil && json["steps"] != nil)
            || (json["sm"] != nil && json["sm_dyn"] != nil)
    }

    private static func looksLikeFooocusJSON(_ json: JSONValue) -> Bool {
        json["base_model"] != nil && (json["sharpness"] != nil || json["guidance_scale"] != nil || json["adm_scaler_positive"] != nil)
    }

    private static func looksLikeDrawThingsJSON(_ json: JSONValue) -> Bool {
        json["c"]?.stringValue != nil && (json["model"]?.stringValue != nil || json["scale"] != nil) && json["steps"] != nil
    }

    private static func stripPrefix(_ input: String, prefixes: [String]) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in prefixes where trimmed.hasPrefix(prefix) {
            return String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    private static func extractSubJSON(from jsonString: String, key: String) -> String? {
        guard let data = jsonString.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sub = dict[key],
              JSONSerialization.isValidJSONObject(sub),
              let subData = try? JSONSerialization.data(withJSONObject: sub, options: [.sortedKeys]),
              let subStr = String(data: subData, encoding: .utf8) else {
            return nil
        }
        return subStr
    }
}
