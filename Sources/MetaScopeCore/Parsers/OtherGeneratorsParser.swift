import Foundation

public struct GenericGeneratorResult: Sendable {
    public var generator: GeneratorType
    public var generatorDetails: String?
    public var prompts: [PromptSection] = []
    public var models: [ModelReference] = []
    public var parameters: [MetadataParameter] = []
    public var extraParameters: [MetadataParameter] = []
}

/// Parsers for NovelAI, InvokeAI, SwarmUI, Fooocus, Draw Things, and Midjourney.
public enum OtherGeneratorsParser {

    // MARK: - NovelAI (Standard PNG + V4 Character Prompts + Stealth PNG)

    public static func parseNovelAI(
        commentJSON: JSONValue,
        description: String? = nil,
        source: String? = nil,
        software: String? = nil
    ) -> GenericGeneratorResult {
        var result = GenericGeneratorResult(generator: .novelAI, generatorDetails: source ?? software)

        // Positive Prompt (V4 caption or classic prompt / Description)
        if let v4Prompt = commentJSON["v4_prompt"]?["caption"]?["base_caption"]?.stringValue, !v4Prompt.isEmpty {
            result.prompts.append(PromptSection(kind: .positive, label: "Base Positive Prompt (V4)", text: v4Prompt))
            if let chars = commentJSON["v4_prompt"]?["caption"]?["char_captions"]?.arrayValue {
                for (index, item) in chars.enumerated() {
                    if let caption = item["char_caption"]?.stringValue, !caption.isEmpty {
                        result.prompts.append(
                            PromptSection(kind: .character, label: "Character \(index + 1)", text: caption)
                        )
                    }
                }
            }
        } else if let prompt = commentJSON["prompt"]?.stringValue ?? description, !prompt.isEmpty {
            result.prompts.append(PromptSection(kind: .positive, text: prompt))
        }

        // Negative Prompt (V4 or classic uc)
        if let v4Neg = commentJSON["v4_negative_prompt"]?["caption"]?["base_caption"]?.stringValue, !v4Neg.isEmpty {
            result.prompts.append(PromptSection(kind: .negative, label: "Negative Prompt (V4)", text: v4Neg))
        } else if let uc = commentJSON["uc"]?.stringValue, !uc.isEmpty {
            result.prompts.append(PromptSection(kind: .negative, text: uc))
        }

        // Model / Source
        if let source, !source.isEmpty {
            result.models.append(ModelReference(category: .checkpoint, name: source))
        }

        // Parameters
        let paramMap: [(String, String)] = [
            ("seed", "Seed"),
            ("steps", "Steps"),
            ("scale", "CFG Scale"),
            ("cfg_rescale", "CFG Rescale"),
            ("sampler", "Sampler"),
            ("noise_schedule", "Noise Schedule"),
            ("sm", "SMEA"),
            ("sm_dyn", "SMEA DYN"),
            ("strength", "Strength"),
            ("noise", "Noise"),
            ("request_type", "Request Type")
        ]
        for (jsonKey, label) in paramMap {
            if let val = commentJSON[jsonKey], val != .null {
                result.parameters.append(MetadataParameter(key: label, value: val.displayString))
            }
        }
        if let w = commentJSON["width"]?.intValue, let h = commentJSON["height"]?.intValue {
            result.parameters.append(MetadataParameter(key: "Size", value: "\(w) × \(h)"))
        }

        return result
    }

    // MARK: - InvokeAI (v3/v4 `invokeai_metadata` and legacy `sd-metadata`)

    public static func parseInvokeAI(_ json: JSONValue) -> GenericGeneratorResult {
        var result = GenericGeneratorResult(generator: .invokeAI)
        if let version = json["app_version"]?.stringValue {
            result.generatorDetails = "v\(version)"
        }

        let pos = json["positive_prompt"]?.stringValue
            ?? json["image"]?["prompt"]?[0]?["prompt"]?.stringValue
            ?? json["prompt"]?.stringValue
        let neg = json["negative_prompt"]?.stringValue
        let stylePos = json["positive_style_prompt"]?.stringValue
        let styleNeg = json["negative_style_prompt"]?.stringValue

        if let pos, !pos.isEmpty {
            result.prompts.append(PromptSection(kind: .positive, text: pos))
        }
        if let stylePos, !stylePos.isEmpty, stylePos != pos {
            result.prompts.append(PromptSection(kind: .style, label: "Positive Style Prompt", text: stylePos))
        }
        if let neg, !neg.isEmpty {
            result.prompts.append(PromptSection(kind: .negative, text: neg))
        }
        if let styleNeg, !styleNeg.isEmpty, styleNeg != neg {
            result.prompts.append(PromptSection(kind: .negative, label: "Negative Style Prompt", text: styleNeg))
        }

        // Model
        if let modelObj = json["model"]?.objectValue {
            let name = modelObj["name"]?.stringValue ?? modelObj["model_name"]?.stringValue ?? ""
            let hash = modelObj["hash"]?.stringValue
            if !name.isEmpty {
                result.models.append(ModelReference(category: .checkpoint, name: name, hash: hash))
            }
        } else if let modelName = json["model_weights"]?.stringValue {
            result.models.append(ModelReference(category: .checkpoint, name: modelName))
        }

        // VAE
        if let vaeName = json["vae"]?["name"]?.stringValue ?? json["vae"]?.stringValue, !vaeName.isEmpty {
            result.models.append(ModelReference(category: .vae, name: vaeName))
        }

        // LoRAs
        if let loras = json["loras"]?.arrayValue {
            for lora in loras {
                let name = lora["model"]?["name"]?.stringValue ?? lora["name"]?.stringValue ?? ""
                let weight = lora["weight"]?.doubleValue
                let hash = lora["model"]?["hash"]?.stringValue
                if !name.isEmpty {
                    result.models.append(ModelReference(category: .lora, name: name, strengthModel: weight, hash: hash))
                }
            }
        }

        // ControlNets
        if let cns = json["controlnets"]?.arrayValue {
            for cn in cns {
                if let name = cn["control_model"]?["name"]?.stringValue {
                    result.models.append(ModelReference(category: .controlNet, name: name, strengthModel: cn["control_weight"]?.doubleValue))
                }
            }
        }

        let keys: [(String, String)] = [
            ("seed", "Seed"),
            ("steps", "Steps"),
            ("cfg_scale", "CFG Scale"),
            ("cfg_rescale_multiplier", "CFG Rescale"),
            ("scheduler", "Scheduler"),
            ("generation_mode", "Mode"),
            ("rand_device", "RNG Device"),
            ("seamless_x", "Seamless X"),
            ("seamless_y", "Seamless Y")
        ]
        for (k, label) in keys {
            if let val = json[k], val != .null {
                result.parameters.append(MetadataParameter(key: label, value: val.displayString))
            }
        }
        if let w = json["width"]?.intValue, let h = json["height"]?.intValue {
            result.parameters.append(MetadataParameter(key: "Size", value: "\(w) × \(h)"))
        }

        return result
    }

    // MARK: - SwarmUI (`sui_image_params`)

    public static func parseSwarmUI(_ rootJSON: JSONValue) -> GenericGeneratorResult {
        let params = rootJSON["sui_image_params"] ?? rootJSON
        var result = GenericGeneratorResult(
            generator: .swarmUI,
            generatorDetails: params["swarm_version"]?.stringValue
        )

        if let pos = params["prompt"]?.stringValue, !pos.isEmpty {
            result.prompts.append(PromptSection(kind: .positive, text: pos))
        }
        if let neg = params["negativeprompt"]?.stringValue, !neg.isEmpty {
            result.prompts.append(PromptSection(kind: .negative, text: neg))
        }

        if let model = params["model"]?.stringValue, !model.isEmpty {
            result.models.append(ModelReference(category: .checkpoint, name: model))
        }
        if let vae = params["vae"]?.stringValue, !vae.isEmpty, vae.lowercased() != "automatic" {
            result.models.append(ModelReference(category: .vae, name: vae))
        }
        if let loras = params["loras"]?.arrayValue {
            let weights = params["loraweights"]?.arrayValue ?? []
            for (idx, lora) in loras.enumerated() {
                if let name = lora.stringValue, !name.isEmpty {
                    let w = idx < weights.count ? weights[idx].doubleValue : nil
                    result.models.append(ModelReference(category: .lora, name: name, strengthModel: w))
                }
            }
        }

        let keys: [(String, String)] = [
            ("seed", "Seed"),
            ("steps", "Steps"),
            ("cfgscale", "CFG Scale"),
            ("fluxguidancescale", "Flux Guidance"),
            ("sampler", "Sampler"),
            ("scheduler", "Scheduler"),
            ("aspectratio", "Aspect Ratio"),
            ("batchsize", "Batch Size")
        ]
        for (k, label) in keys {
            if let val = params[k], val != .null {
                result.parameters.append(MetadataParameter(key: label, value: val.displayString))
            }
        }
        if let w = params["width"]?.intValue, let h = params["height"]?.intValue {
            result.parameters.append(MetadataParameter(key: "Size", value: "\(w) × \(h)"))
        }

        return result
    }

    // MARK: - Fooocus

    public static func parseFooocus(_ json: JSONValue) -> GenericGeneratorResult {
        var result = GenericGeneratorResult(
            generator: .fooocus,
            generatorDetails: json["version"]?.stringValue
        )

        if let pos = json["prompt"]?.stringValue, !pos.isEmpty {
            result.prompts.append(PromptSection(kind: .positive, text: pos))
        }
        if let neg = json["negative_prompt"]?.stringValue, !neg.isEmpty {
            result.prompts.append(PromptSection(kind: .negative, text: neg))
        }
        if let styles = json["styles"]?.stringValue ?? json["styles"]?.arrayValue?.compactMap(\.stringValue).joined(separator: ", "),
           !styles.isEmpty, styles != "[]" {
            result.prompts.append(PromptSection(kind: .style, label: "Fooocus Styles", text: styles))
        }

        if let base = json["base_model"]?.stringValue, !base.isEmpty {
            result.models.append(ModelReference(category: .checkpoint, name: base, hash: json["base_model_hash"]?.stringValue))
        }
        if let refiner = json["refiner_model"]?.stringValue, !refiner.isEmpty, refiner.lowercased() != "none" {
            result.models.append(ModelReference(category: .checkpoint, name: refiner, hash: json["refiner_model_hash"]?.stringValue))
        }
        if let loras = json["loras"]?.arrayValue {
            for item in loras {
                if let arr = item.arrayValue, arr.count >= 2,
                   let name = arr[0].stringValue, name.lowercased() != "none" {
                    result.models.append(ModelReference(category: .lora, name: name, strengthModel: arr[1].doubleValue))
                }
            }
        }

        let keys: [(String, String)] = [
            ("seed", "Seed"),
            ("steps", "Steps"),
            ("guidance_scale", "Guidance Scale"),
            ("sharpness", "Sharpness"),
            ("sampler", "Sampler"),
            ("scheduler", "Scheduler"),
            ("performance", "Performance"),
            ("resolution", "Resolution"),
            ("refiner_switch", "Refiner Switch")
        ]
        for (k, label) in keys {
            if let val = json[k], val != .null {
                result.parameters.append(MetadataParameter(key: label, value: val.displayString))
            }
        }

        return result
    }

    // MARK: - Draw Things (Popular native Mac AI generator!)

    public static func parseDrawThings(_ json: JSONValue) -> GenericGeneratorResult {
        var result = GenericGeneratorResult(generator: .drawThings)

        if let pos = json["c"]?.stringValue, !pos.isEmpty {
            result.prompts.append(PromptSection(kind: .positive, text: pos))
        }
        if let neg = json["uc"]?.stringValue, !neg.isEmpty {
            result.prompts.append(PromptSection(kind: .negative, text: neg))
        }

        if let model = json["model"]?.stringValue, !model.isEmpty {
            result.models.append(ModelReference(category: .checkpoint, name: model))
        }
        if let loras = json["lora"]?.arrayValue {
            for item in loras {
                if let name = item["model"]?.stringValue ?? item["file"]?.stringValue, !name.isEmpty {
                    result.models.append(ModelReference(category: .lora, name: name, strengthModel: item["weight"]?.doubleValue))
                }
            }
        }

        let keys: [(String, String)] = [
            ("seed", "Seed"),
            ("steps", "Steps"),
            ("scale", "Guidance Scale"),
            ("sampler", "Sampler"),
            ("size", "Size"),
            ("shift", "Shift"),
            ("strength", "Strength"),
            ("clip_skip", "Clip Skip")
        ]
        for (k, label) in keys {
            if let val = json[k], val != .null {
                result.parameters.append(MetadataParameter(key: label, value: val.displayString))
            }
        }

        return result
    }

    // MARK: - Midjourney

    public static func looksLikeMidjourney(description: String, author: String? = nil) -> Bool {
        if description.contains("Job ID:") { return true }
        let flags = ["--ar ", "--v ", "--stylize ", "--s ", "--chaos ", "--weird ", "--style ", "--niji "]
        let hitCount = flags.filter { description.contains($0) }.count
        return hitCount >= 2 || (hitCount >= 1 && (author != nil || description.contains("--v ")))
    }

    public static func parseMidjourney(description: String, author: String? = nil) -> GenericGeneratorResult {
        var result = GenericGeneratorResult(generator: .midjourney)
        var working = description.trimmingCharacters(in: .whitespacesAndNewlines)

        // Extract Job ID if present
        if let range = working.range(of: "Job ID:") {
            let jobId = String(working[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !jobId.isEmpty {
                result.parameters.append(MetadataParameter(key: "Job ID", value: jobId))
            }
            working = String(working[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Extract --no negative prompt and --flags
        let flagRegex = try? NSRegularExpression(pattern: #"(?:--|—)([a-zA-Z0-9]+)(?:\s+([^—\-\n][^\-\n]*?))?(?=\s+(?:--|—)|$)"#)
        var promptText = working
        var negativeText: String?

        if let regex = flagRegex {
            let matches = regex.matches(in: working, range: NSRange(working.startIndex..., in: working))
            if let first = matches.first, let firstRange = Range(first.range, in: working) {
                promptText = String(working[..<firstRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            for match in matches {
                guard let flagRange = Range(match.range(at: 1), in: working) else { continue }
                let flag = String(working[flagRange]).lowercased()
                let value = Range(match.range(at: 2), in: working).map {
                    String(working[$0]).trimmingCharacters(in: .whitespacesAndNewlines)
                } ?? "true"

                switch flag {
                case "no":
                    negativeText = value
                case "v", "version":
                    result.parameters.append(MetadataParameter(key: "Version", value: value))
                    result.generatorDetails = "v\(value)"
                case "niji":
                    result.parameters.append(MetadataParameter(key: "Niji Version", value: value))
                    result.generatorDetails = "Niji \(value)"
                case "ar", "aspect":
                    result.parameters.append(MetadataParameter(key: "Aspect Ratio", value: value))
                case "s", "stylize":
                    result.parameters.append(MetadataParameter(key: "Stylize", value: value))
                case "c", "chaos":
                    result.parameters.append(MetadataParameter(key: "Chaos", value: value))
                case "w", "weird":
                    result.parameters.append(MetadataParameter(key: "Weird", value: value))
                case "q", "quality":
                    result.parameters.append(MetadataParameter(key: "Quality", value: value))
                case "seed":
                    result.parameters.append(MetadataParameter(key: "Seed", value: value))
                case "style":
                    result.parameters.append(MetadataParameter(key: "Style", value: value))
                default:
                    result.extraParameters.append(MetadataParameter(key: "--\(flag)", value: value))
                }
            }
        }

        if !promptText.isEmpty {
            result.prompts.append(PromptSection(kind: .positive, text: promptText))
        }
        if let negativeText, !negativeText.isEmpty {
            result.prompts.append(PromptSection(kind: .negative, text: negativeText))
        }
        if let author, !author.isEmpty {
            result.extraParameters.append(MetadataParameter(key: "Author", value: author))
        }

        return result
    }
}
