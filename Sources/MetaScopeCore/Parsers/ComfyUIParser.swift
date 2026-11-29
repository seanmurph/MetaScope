import Foundation

/// Deep graph-aware parser for ComfyUI API `prompt` JSON and UI `workflow` JSON.
public enum ComfyUIParser {
    public struct ParsedComfyResult: Sendable {
        public var prompts: [PromptSection] = []
        public var models: [ModelReference] = []
        public var parameters: [MetadataParameter] = []
        public var extraParameters: [MetadataParameter] = []
        public var nodes: [ComfyNodeSummary] = []
        public var generatorDetails: String?
    }

    private struct APINode {
        let id: String
        let classType: String
        let title: String?
        let inputs: [String: JSONValue]
    }

    // MARK: - Public Entry Point

    public static func isComfyPromptJSON(_ json: JSONValue) -> Bool {
        guard let dict = json.objectValue, !dict.isEmpty else { return false }
        var matchingNodes = 0
        for (_, value) in dict {
            if let nodeObj = value.objectValue,
               nodeObj["class_type"]?.stringValue != nil,
               nodeObj["inputs"]?.objectValue != nil {
                matchingNodes += 1
                if matchingNodes >= 1 { return true }
            }
        }
        return false
    }

    public static func isComfyWorkflowJSON(_ json: JSONValue) -> Bool {
        guard let dict = json.objectValue else { return false }
        if let nodes = dict["nodes"]?.arrayValue, !nodes.isEmpty,
           dict["links"]?.arrayValue != nil || dict["last_node_id"] != nil {
            return true
        }
        return false
    }

    public static func parse(promptJSON: JSONValue?, workflowJSON: JSONValue?) -> ParsedComfyResult {
        if let promptJSON, isComfyPromptJSON(promptJSON) {
            return parseAPIPrompt(promptJSON, workflowJSON: workflowJSON)
        } else if let workflowJSON, isComfyWorkflowJSON(workflowJSON) {
            return parseUIWorkflowOnly(workflowJSON)
        }
        return ParsedComfyResult()
    }

    // MARK: - API Prompt Graph Parser

    private static func parseAPIPrompt(_ promptJSON: JSONValue, workflowJSON: JSONValue?) -> ParsedComfyResult {
        guard let dict = promptJSON.objectValue else { return ParsedComfyResult() }

        // Optional title lookup from UI workflow JSON
        var workflowTitles: [String: String] = [:]
        if let wfNodes = workflowJSON?["nodes"]?.arrayValue {
            for node in wfNodes {
                if let idNum = node["id"]?.intValue,
                   let title = node["title"]?.stringValue, !title.isEmpty {
                    workflowTitles[String(idNum)] = title
                }
            }
        }

        // Build node map
        var nodesById: [String: APINode] = [:]
        for (id, value) in dict {
            guard let obj = value.objectValue,
                  let classType = obj["class_type"]?.stringValue,
                  let inputs = obj["inputs"]?.objectValue else {
                continue
            }
            let metaTitle = obj["_meta"]?["title"]?.stringValue ?? workflowTitles[id]
            nodesById[id] = APINode(id: id, classType: classType, title: metaTitle, inputs: inputs)
        }

        let sortedNodes = nodesById.values.sorted { lhs, rhs in
            if let l = Int(lhs.id), let r = Int(rhs.id) { return l < r }
            return lhs.id < rhs.id
        }

        var result = ParsedComfyResult()
        result.generatorDetails = "\(sortedNodes.count) nodes"

        // 1. Build node summaries for Workflow/Nodes tab
        result.nodes = sortedNodes.map { node in
            let params = node.inputs.keys.sorted().compactMap { key -> MetadataParameter? in
                guard let val = node.inputs[key] else { return nil }
                return MetadataParameter(key: key, value: val.displayString, isMonospace: true)
            }
            return ComfyNodeSummary(id: node.id, classType: node.classType, title: node.title, inputs: params)
        }

        // 2. Find samplers and trace positive / negative prompts + sampling parameters
        let samplerNodes = sortedNodes.filter { isSamplerNode($0.classType) }
        var seenPromptKeys: Set<String> = []
        var positiveCandidates: [PromptSection] = []
        var negativeCandidates: [PromptSection] = []

        var extractedParams: [(String, String)] = []
        var seenParamKeys: Set<String> = []
        func addParam(_ key: String, _ value: String?) {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty,
                  !seenParamKeys.contains(key) else { return }
            seenParamKeys.insert(key)
            extractedParams.append((key, value))
        }

        for sampler in samplerNodes {
            // Positive conditioning
            for posKey in ["positive", "conditioning", "guider"] {
                if let val = sampler.inputs[posKey] {
                    var visited: Set<String> = [sampler.id]
                    let texts = collectPromptTexts(
                        from: val,
                        nodes: nodesById,
                        visited: &visited,
                        preferredPolarity: .positive
                    )
                    for (text, label, src) in texts {
                        let dedupKey = "pos::\(text)"
                        if !seenPromptKeys.contains(dedupKey) {
                            seenPromptKeys.insert(dedupKey)
                            positiveCandidates.append(
                                PromptSection(kind: .positive, label: label ?? "Positive Prompt", text: text, sourceNode: src)
                            )
                        }
                    }
                }
            }

            // Negative conditioning
            for negKey in ["negative"] {
                if let val = sampler.inputs[negKey] {
                    var visited: Set<String> = [sampler.id]
                    let texts = collectPromptTexts(
                        from: val,
                        nodes: nodesById,
                        visited: &visited,
                        preferredPolarity: .negative
                    )
                    for (text, label, src) in texts {
                        let dedupKey = "neg::\(text)"
                        if !seenPromptKeys.contains(dedupKey) {
                            seenPromptKeys.insert(dedupKey)
                            negativeCandidates.append(
                                PromptSection(kind: .negative, label: label ?? "Negative Prompt", text: text, sourceNode: src)
                            )
                        }
                    }
                }
            }

            // Guider can hold BOTH positive and negative (e.g., CFGGuider -> SamplerCustomAdvanced)
            if let guiderVal = sampler.inputs["guider"], let guiderId = linkedNodeId(guiderVal), let guiderNode = nodesById[guiderId] {
                if let negVal = guiderNode.inputs["negative"] {
                    var visited: Set<String> = [sampler.id, guiderId]
                    let texts = collectPromptTexts(from: negVal, nodes: nodesById, visited: &visited, preferredPolarity: .negative)
                    for (text, label, src) in texts {
                        let dedupKey = "neg::\(text)"
                        if !seenPromptKeys.contains(dedupKey) {
                            seenPromptKeys.insert(dedupKey)
                            negativeCandidates.append(
                                PromptSection(kind: .negative, label: label ?? "Negative Prompt", text: text, sourceNode: src)
                            )
                        }
                    }
                }
                if let cfgVal = resolveScalar(guiderNode.inputs["cfg"], nodes: nodesById) {
                    addParam("CFG Scale", cfgVal)
                }
            }

            // Sampling parameters directly on sampler or linked upstream (SamplerCustomAdvanced!)
            if let seed = resolveScalar(sampler.inputs["seed"] ?? sampler.inputs["noise_seed"], nodes: nodesById) {
                addParam("Seed", seed)
            } else if let noiseVal = sampler.inputs["noise"], let noiseId = linkedNodeId(noiseVal), let noiseNode = nodesById[noiseId] {
                if let seed = resolveScalar(noiseNode.inputs["noise_seed"] ?? noiseNode.inputs["seed"], nodes: nodesById) {
                    addParam("Seed", seed)
                }
            }

            if let steps = resolveScalar(sampler.inputs["steps"], nodes: nodesById) {
                addParam("Steps", steps)
            } else if let sigmasVal = sampler.inputs["sigmas"], let sigId = linkedNodeId(sigmasVal), let sigNode = nodesById[sigId] {
                if let steps = resolveScalar(sigNode.inputs["steps"], nodes: nodesById) {
                    addParam("Steps", steps)
                }
                if let sched = resolveScalar(sigNode.inputs["scheduler"], nodes: nodesById) {
                    addParam("Scheduler", sched)
                }
                if let denoise = resolveScalar(sigNode.inputs["denoise"], nodes: nodesById) {
                    addParam("Denoise", denoise)
                }
            }

            if let cfg = resolveScalar(sampler.inputs["cfg"], nodes: nodesById) {
                addParam("CFG Scale", cfg)
            }
            if let samplerName = resolveScalar(sampler.inputs["sampler_name"], nodes: nodesById) {
                addParam("Sampler", samplerName)
            } else if let sampVal = sampler.inputs["sampler"], let sampId = linkedNodeId(sampVal), let sampNode = nodesById[sampId] {
                if let samplerName = resolveScalar(sampNode.inputs["sampler_name"], nodes: nodesById) {
                    addParam("Sampler", samplerName)
                }
            }

            if let scheduler = resolveScalar(sampler.inputs["scheduler"], nodes: nodesById) {
                addParam("Scheduler", scheduler)
            }
            if let denoise = resolveScalar(sampler.inputs["denoise"], nodes: nodesById) {
                addParam("Denoise", denoise)
            }
        }

        // Check FluxGuidance / ModelSamplingFlux / ModelSamplingAuraFlow / Seed / Latent Size nodes
        for node in sortedNodes {
            let lowerType = node.classType.lowercased()
            if lowerType.contains("fluxguidance") {
                if let guidance = resolveScalar(node.inputs["guidance"], nodes: nodesById) {
                    addParam("Flux Guidance", guidance)
                }
            }
            if lowerType.contains("modelsamplingflux") || lowerType.contains("modelsamplingauraflow") || lowerType.contains("modelsamplingsd3") {
                if let shift = resolveScalar(node.inputs["shift"] ?? node.inputs["max_shift"], nodes: nodesById) {
                    addParam("Shift", shift)
                }
            }
            if lowerType.contains("emptylatent") || lowerType.contains("emptysd3latent") || lowerType.contains("emptyflux") || lowerType.contains("sdxl empty latent") {
                if let w = resolveScalar(node.inputs["width"], nodes: nodesById),
                   let h = resolveScalar(node.inputs["height"], nodes: nodesById) {
                    addParam("Latent Size", "\(w) × \(h)")
                }
                if let batch = resolveScalar(node.inputs["batch_size"], nodes: nodesById), batch != "1" {
                    addParam("Batch Size", batch)
                }
            }
            if lowerType.contains("clipsetlastlayer") {
                if let stop = resolveScalar(node.inputs["stop_at_clip_layer"], nodes: nodesById) {
                    let clipSkip = stop.hasPrefix("-") ? String(stop.dropFirst()) : stop
                    addParam("Clip Skip", clipSkip)
                }
            }
            if seenParamKeys.contains("Seed") == false && (lowerType.contains("randomnoise") || lowerType.contains("seed")) {
                if let seed = resolveScalar(node.inputs["noise_seed"] ?? node.inputs["seed"], nodes: nodesById) {
                    addParam("Seed", seed)
                }
            }
        }

        // Fallback prompt scan if graph tracing from samplers didn't find prompts (e.g. custom pipelines)
        if positiveCandidates.isEmpty && negativeCandidates.isEmpty {
            for node in sortedNodes {
                let lowerType = node.classType.lowercased()
                let lowerTitle = (node.title ?? "").lowercased()
                if lowerType.contains("cliptextencode") || lowerType.contains("prompt") || lowerType.contains("textencode") {
                    let isNeg = lowerTitle.contains("negative") || lowerTitle.contains("neg")
                    for key in ["text", "prompt", "t5xxl", "clip_l", "text_g", "text_l", "positive", "negative"] {
                        if let text = resolveString(node.inputs[key], nodes: nodesById)?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !text.isEmpty {
                            let kind: PromptSection.Kind = (key == "negative" || isNeg) ? .negative : .positive
                            let dedupKey = "\(kind.rawValue)::\(text)"
                            if !seenPromptKeys.contains(dedupKey) {
                                seenPromptKeys.insert(dedupKey)
                                let label: String
                                if key == "t5xxl" { label = "Positive Prompt (T5-XXL)" }
                                else if key == "clip_l" { label = "Positive Prompt (CLIP-L)" }
                                else if key == "text_g" { label = "Positive Prompt (CLIP-G)" }
                                else if key == "text_l" { label = "Positive Prompt (CLIP-L)" }
                                else { label = kind.rawValue }
                                let section = PromptSection(kind: kind, label: label, text: text, sourceNode: "#\(node.id) \(node.classType)")
                                if kind == .negative { negativeCandidates.append(section) } else { positiveCandidates.append(section) }
                            }
                        }
                    }
                }
            }
        }

        result.prompts = positiveCandidates + negativeCandidates

        // 3. Extract all models, LoRAs, VAEs, CLIPs, ControlNets, Upscalers, IPAdapters, and Embeddings
        var models: [ModelReference] = []
        var seenModels: Set<String> = []
        func addModel(_ model: ModelReference) {
            let trimmedName = model.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty, trimmedName.lowercased() != "none", trimmedName.lowercased() != "baked vae" else {
                return
            }
            let dedupKey = "\(model.category.rawValue)::\(trimmedName)::\(model.strengthModel ?? -999)"
            guard !seenModels.contains(dedupKey) else { return }
            seenModels.insert(dedupKey)
            models.append(model)
        }

        for node in sortedNodes {
            extractModels(from: node, nodes: nodesById, addModel: addModel)
        }

        // Extract `embedding:name` references from prompts
        for prompt in result.prompts {
            for emb in extractEmbeddingReferences(from: prompt.text) {
                addModel(ModelReference(category: .embedding, name: emb, sourceNode: prompt.sourceNode))
            }
        }

        result.models = models.sorted { lhs, rhs in
            if lhs.category.sortOrder != rhs.category.sortOrder {
                return lhs.category.sortOrder < rhs.category.sortOrder
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }

        result.parameters = extractedParams.map { MetadataParameter(key: $0.0, value: $0.1) }
        return result
    }

    // MARK: - Recursive Prompt Tracer

    private enum Polarity {
        case positive
        case negative
    }

    private static func collectPromptTexts(
        from value: JSONValue,
        nodes: [String: APINode],
        visited: inout Set<String>,
        preferredPolarity: Polarity
    ) -> [(text: String, label: String?, source: String?)] {
        if let str = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
            return [(str, nil, nil)]
        }
        guard let nodeId = linkedNodeId(value), !visited.contains(nodeId), let node = nodes[nodeId] else {
            return []
        }
        visited.insert(nodeId)

        let lowerType = node.classType.lowercased()
        let srcLabel = "#\(node.id) \(node.title ?? node.classType)"

        // Flux dual encoder: CLIPTextEncodeFlux (clip_l + t5xxl)
        if lowerType.contains("cliptextencodeflux") {
            var collected: [(String, String?, String?)] = []
            let t5 = resolveString(node.inputs["t5xxl"], nodes: nodes)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let clipL = resolveString(node.inputs["clip_l"], nodes: nodes)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !t5.isEmpty && t5 == clipL {
                collected.append((t5, preferredPolarity == .negative ? "Negative Prompt" : "Positive Prompt", srcLabel))
            } else {
                if !t5.isEmpty {
                    collected.append((t5, "Positive Prompt (T5-XXL)", srcLabel))
                }
                if !clipL.isEmpty {
                    collected.append((clipL, "Positive Prompt (CLIP-L)", srcLabel))
                }
            }
            return collected
        }

        // SDXL dual encoder: CLIPTextEncodeSDXL (text_g + text_l)
        if lowerType.contains("cliptextencodesdxl") {
            var collected: [(String, String?, String?)] = []
            let textG = resolveString(node.inputs["text_g"], nodes: nodes)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let textL = resolveString(node.inputs["text_l"], nodes: nodes)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !textG.isEmpty && textG == textL {
                collected.append((textG, nil, srcLabel))
            } else {
                if !textG.isEmpty {
                    collected.append((textG, preferredPolarity == .negative ? "Negative (CLIP-G)" : "Positive (CLIP-G)", srcLabel))
                }
                if !textL.isEmpty {
                    collected.append((textL, preferredPolarity == .negative ? "Negative (CLIP-L)" : "Positive (CLIP-L)", srcLabel))
                }
            }
            return collected
        }

        // Standard CLIPTextEncode / Prompt / String nodes
        let directTextKeys = ["text", "prompt", "populated_text", "wildcard_text", "string", "text_positive", "text_negative"]
        if lowerType.contains("cliptextencode") || lowerType.contains("textencode") || lowerType.contains("prompt") || lowerType.contains("wildcard") {
            // Handle nodes with both positive & negative inputs (like Efficient Loader or PromptStyler)
            if preferredPolarity == .positive, let posVal = node.inputs["positive"] ?? node.inputs["text_positive"] {
                if let resolved = resolveString(posVal, nodes: nodes)?.trimmingCharacters(in: .whitespacesAndNewlines), !resolved.isEmpty {
                    return [(resolved, nil, srcLabel)]
                }
            }
            if preferredPolarity == .negative, let negVal = node.inputs["negative"] ?? node.inputs["text_negative"] {
                if let resolved = resolveString(negVal, nodes: nodes)?.trimmingCharacters(in: .whitespacesAndNewlines), !resolved.isEmpty {
                    return [(resolved, nil, srcLabel)]
                }
            }
            for key in directTextKeys {
                if let inputVal = node.inputs[key],
                   let resolved = resolveString(inputVal, nodes: nodes)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !resolved.isEmpty {
                    return [(resolved, nil, srcLabel)]
                }
            }
        }

        // Conditioning pass-through / combiners / guiders / ControlNetApply / FluxGuidance / Reroute
        let passthroughKeys = [
            "conditioning", "conditioning_1", "conditioning_2",
            "conditioning_to", "conditioning_from",
            "positive", "base_conditioning", "input", "value"
        ]
        var results: [(String, String?, String?)] = []
        for key in passthroughKeys {
            if key == "positive" && preferredPolarity == .negative { continue }
            if let nextVal = node.inputs[key] {
                results.append(contentsOf: collectPromptTexts(
                    from: nextVal,
                    nodes: nodes,
                    visited: &visited,
                    preferredPolarity: preferredPolarity
                ))
            }
        }
        if preferredPolarity == .negative, let negVal = node.inputs["negative"] {
            results.append(contentsOf: collectPromptTexts(
                from: negVal,
                nodes: nodes,
                visited: &visited,
                preferredPolarity: .negative
            ))
        }

        return results
    }

    private static func resolveString(_ value: JSONValue?, nodes: [String: APINode], depth: Int = 0) -> String? {
        guard let value, depth < 12 else { return nil }
        if let str = value.stringValue {
            return str
        }
        guard let nodeId = linkedNodeId(value), let node = nodes[nodeId] else {
            return nil
        }

        let lowerType = node.classType.lowercased()

        // String concatenation nodes
        if lowerType.contains("concat") || lowerType.contains("join") {
            let delimiter = node.inputs["delimiter"]?.stringValue ?? node.inputs["separator"]?.stringValue ?? ", "
            let candidateKeys = ["string_a", "string_b", "text_a", "text_b", "text1", "text2", "text3", "text4", "a", "b", "str1", "str2"]
            var parts: [String] = []
            for k in candidateKeys {
                if let s = resolveString(node.inputs[k], nodes: nodes, depth: depth + 1)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !s.isEmpty {
                    parts.append(s)
                }
            }
            if !parts.isEmpty {
                return parts.joined(separator: delimiter)
            }
        }

        // Standard string-producing nodes (Primitive, Text Multiline, ShowText, Wildcard, Reroute)
        for key in ["populated_text", "text", "string", "value", "prompt", "text_0", "input"] {
            if let s = resolveString(node.inputs[key], nodes: nodes, depth: depth + 1) {
                return s
            }
        }
        return nil
    }

    private static func resolveScalar(_ value: JSONValue?, nodes: [String: APINode], depth: Int = 0) -> String? {
        guard let value, depth < 8 else { return nil }
        switch value {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d):
            let rounded = (d * 10000).rounded() / 10000
            if rounded == rounded.rounded() {
                return String(format: "%g", rounded)
            }
            return String(format: "%g", rounded)
        case .bool(let b): return b ? "true" : "false"
        case .array:
            guard let nodeId = linkedNodeId(value), let node = nodes[nodeId] else { return nil }
            for key in ["seed", "noise_seed", "value", "int", "float", "number", "steps", "cfg", "sampler_name", "scheduler", "text", "input"] {
                if let resolved = resolveScalar(node.inputs[key], nodes: nodes, depth: depth + 1) {
                    return resolved
                }
            }
            return nil
        default:
            return nil
        }
    }

    private static func linkedNodeId(_ value: JSONValue) -> String? {
        guard let arr = value.arrayValue, arr.count == 2 else { return nil }
        if let s = arr[0].stringValue { return s }
        if let i = arr[0].intValue { return String(i) }
        return nil
    }

    // MARK: - Model & LoRA Extraction

    private static func extractModels(
        from node: APINode,
        nodes: [String: APINode],
        addModel: (ModelReference) -> Void
    ) {
        let lowerType = node.classType.lowercased()
        let src = "#\(node.id) \(node.title ?? node.classType)"

        // 1. Power Lora Loader (rgthree): inputs have keys like "lora_1": { "on": true, "lora": "...", "strength": 0.8 }
        if lowerType.contains("power lora loader") || lowerType.contains("rgthree") {
            for (key, val) in node.inputs.sorted(by: { $0.key < $1.key }) {
                if key.lowercased().hasPrefix("lora"), let dict = val.objectValue {
                    let isOn = dict["on"]?.boolValue ?? true
                    if isOn, let name = dict["lora"]?.stringValue {
                        let sm = dict["strength"]?.doubleValue ?? dict["strength_model"]?.doubleValue
                        let sc = dict["strengthTwo"]?.doubleValue ?? dict["strength_clip"]?.doubleValue
                        addModel(ModelReference(category: .lora, name: name, strengthModel: sm, strengthClip: sc, sourceNode: src))
                    }
                }
            }
        }

        // 2. LoRA Stackers (CR LoRA Stack, Efficient LoRA Stacker, Impact, etc.): lora_name_1 / lora_wt_1 / switch_1
        for i in 1...12 {
            let nameKeys = ["lora_name_\(i)", "lora_\(i)", "lora_name\(i)"]
            for nk in nameKeys {
                if let name = node.inputs[nk]?.stringValue, !name.isEmpty, name.lowercased() != "none" {
                    let switchKey = "switch_\(i)"
                    if let sw = node.inputs[switchKey]?.stringValue?.lowercased(), sw == "off" { continue }
                    if let swBool = node.inputs[switchKey]?.boolValue, !swBool { continue }
                    let sm = node.inputs["model_weight_\(i)"]?.doubleValue
                        ?? node.inputs["lora_wt_\(i)"]?.doubleValue
                        ?? node.inputs["strength_\(i)"]?.doubleValue
                        ?? node.inputs["strength_model_\(i)"]?.doubleValue
                    let sc = node.inputs["clip_weight_\(i)"]?.doubleValue
                        ?? node.inputs["strength_clip_\(i)"]?.doubleValue
                    addModel(ModelReference(category: .lora, name: name, strengthModel: sm, strengthClip: sc, sourceNode: src))
                }
            }
        }

        // 3. Standard single LoRA loader nodes
        if let loraName = node.inputs["lora_name"]?.stringValue {
            let sm = node.inputs["strength_model"]?.doubleValue ?? node.inputs["strength"]?.doubleValue ?? node.inputs["lora_wt"]?.doubleValue
            let sc = node.inputs["strength_clip"]?.doubleValue
            addModel(ModelReference(category: .lora, name: loraName, strengthModel: sm, strengthClip: sc, sourceNode: src))
        }

        // 4. Checkpoints
        for key in ["ckpt_name", "checkpoint_name", "checkpoint", "base_ckpt_name", "refiner_ckpt_name"] {
            if let ckpt = node.inputs[key]?.stringValue {
                addModel(ModelReference(category: .checkpoint, name: ckpt, sourceNode: src))
            }
        }

        // 5. UNET / Diffusion models (Flux, SD3, Wan, Hunyuan, GGUF, NF4)
        for key in ["unet_name", "diffusion_model", "model_name"] {
            if let name = node.inputs[key]?.stringValue {
                if lowerType.contains("upscale") {
                    addModel(ModelReference(category: .upscaler, name: name, sourceNode: src))
                } else if lowerType.contains("unet") || lowerType.contains("diffusion") || lowerType.contains("gguf") || lowerType.contains("wan") || lowerType.contains("hunyuan") {
                    addModel(ModelReference(category: .unet, name: name, sourceNode: src))
                } else if lowerType.contains("ipadapter") || lowerType.contains("pulid") || lowerType.contains("instantid") {
                    addModel(ModelReference(category: .ipAdapter, name: name, sourceNode: src))
                } else if key == "unet_name" || key == "diffusion_model" {
                    addModel(ModelReference(category: .unet, name: name, sourceNode: src))
                }
            }
        }

        // 6. VAE
        if let vae = node.inputs["vae_name"]?.stringValue {
            addModel(ModelReference(category: .vae, name: vae, sourceNode: src))
        }

        // 7. CLIP / Text Encoders
        for key in ["clip_name", "clip_name1", "clip_name2", "clip_name3", "t5_name", "text_encoder"] {
            if let clip = node.inputs[key]?.stringValue {
                addModel(ModelReference(category: .clip, name: clip, sourceNode: src))
            }
        }

        // 8. ControlNet
        if let cn = node.inputs["control_net_name"]?.stringValue {
            let strength = node.inputs["strength"]?.doubleValue
            addModel(ModelReference(category: .controlNet, name: cn, strengthModel: strength, sourceNode: src))
        }

        // 9. Upscaler
        if let up = node.inputs["upscale_model"]?.stringValue {
            addModel(ModelReference(category: .upscaler, name: up, sourceNode: src))
        }

        // 10. IP-Adapter / CLIP Vision / Style Models
        for key in ["ipadapter_file", "style_model_name"] {
            if let name = node.inputs[key]?.stringValue {
                addModel(ModelReference(category: .ipAdapter, name: name, sourceNode: src))
            }
        }
        if lowerType.contains("clipvision") || lowerType.contains("clip_vision"),
           let name = node.inputs["clip_name"]?.stringValue {
            addModel(ModelReference(category: .ipAdapter, name: name, sourceNode: src))
        }
    }

    // MARK: - UI Workflow Fallback (when only `workflow` JSON is present without `prompt`)

    private static func parseUIWorkflowOnly(_ workflowJSON: JSONValue) -> ParsedComfyResult {
        guard let nodesArr = workflowJSON["nodes"]?.arrayValue else { return ParsedComfyResult() }
        var result = ParsedComfyResult()
        result.generatorDetails = "\(nodesArr.count) workflow nodes"

        var summaries: [ComfyNodeSummary] = []
        var prompts: [PromptSection] = []
        var models: [ModelReference] = []
        var params: [MetadataParameter] = []
        var seenPrompts: Set<String> = []
        var seenModels: Set<String> = []

        for node in nodesArr {
            let id = node["id"]?.intValue.map(String.init) ?? "?"
            let type = node["type"]?.stringValue ?? "Unknown"
            let title = node["title"]?.stringValue
            let widgets = node["widgets_values"]?.arrayValue ?? []
            let lowerType = type.lowercased()

            let widgetParams = widgets.enumerated().map { idx, val in
                MetadataParameter(key: "widget[\(idx)]", value: val.displayString)
            }
            summaries.append(ComfyNodeSummary(id: id, classType: type, title: title, inputs: widgetParams))

            if lowerType.contains("cliptextencode") || lowerType.contains("prompt") {
                let isNeg = (title ?? "").lowercased().contains("neg")
                for w in widgets {
                    if let s = w.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), s.count >= 2 {
                        let key = "\(isNeg)::\(s)"
                        if !seenPrompts.contains(key) {
                            seenPrompts.insert(key)
                            prompts.append(PromptSection(kind: isNeg ? .negative : .positive, text: s, sourceNode: "#\(id) \(type)"))
                        }
                    }
                }
            }

            if lowerType.contains("checkpointloader") || lowerType.contains("unetloader") || lowerType.contains("loraloader") || lowerType.contains("vaeloader") {
                if let first = widgets.first?.stringValue, !first.isEmpty, !seenModels.contains(first) {
                    seenModels.insert(first)
                    let cat: ModelReference.Category
                    if lowerType.contains("lora") { cat = .lora }
                    else if lowerType.contains("vae") { cat = .vae }
                    else if lowerType.contains("unet") { cat = .unet }
                    else { cat = .checkpoint }
                    let sm = cat == .lora && widgets.count > 1 ? widgets[1].doubleValue : nil
                    let sc = cat == .lora && widgets.count > 2 ? widgets[2].doubleValue : nil
                    models.append(ModelReference(category: cat, name: first, strengthModel: sm, strengthClip: sc, sourceNode: "#\(id) \(type)"))
                }
            }

            if isSamplerNode(type) && widgets.count >= 6 {
                if params.isEmpty {
                    if let seed = widgets[0].intValue { params.append(MetadataParameter(key: "Seed", value: String(seed))) }
                    // KSampler widget order: [seed, control_after_generate, steps, cfg, sampler_name, scheduler, denoise]
                    let offset = widgets.count >= 7 && widgets[1].stringValue != nil ? 1 : 0
                    if widgets.count > 1 + offset { params.append(MetadataParameter(key: "Steps", value: widgets[1 + offset].displayString)) }
                    if widgets.count > 2 + offset { params.append(MetadataParameter(key: "CFG Scale", value: widgets[2 + offset].displayString)) }
                    if widgets.count > 3 + offset { params.append(MetadataParameter(key: "Sampler", value: widgets[3 + offset].displayString)) }
                    if widgets.count > 4 + offset { params.append(MetadataParameter(key: "Scheduler", value: widgets[4 + offset].displayString)) }
                    if widgets.count > 5 + offset { params.append(MetadataParameter(key: "Denoise", value: widgets[5 + offset].displayString)) }
                }
            }
        }

        result.nodes = summaries
        result.prompts = prompts
        result.models = models
        result.parameters = params
        return result
    }

    // MARK: - Helpers

    private static func isSamplerNode(_ classType: String) -> Bool {
        let lower = classType.lowercased()
        let exactOrContains = [
            "ksampler",
            "samplercustom",
            "samplercustomadvanced",
            "facedetailer",
            "ultimatesdupscale",
            "clownsharksampler",
            "tiledksampler",
            "detailerfor",
            "samplerlcmupscale"
        ]
        if lower == "ksamplerselect" { return false }
        return exactOrContains.contains(where: { lower.contains($0) })
    }

    private static func extractEmbeddingReferences(from text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"embedding:([A-Za-z0-9_\-./\\]+)"#, options: [.caseInsensitive]) else {
            return []
        }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        return matches.compactMap { match -> String? in
            guard let range = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[range])
        }
    }
}
