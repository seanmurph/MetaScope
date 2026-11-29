import CoreGraphics
import Foundation
import ImageIO
import MetaScopeCore
import Testing
import UniformTypeIdentifiers
import zlib

@Suite("MetaScopeCore Extraction & Parsing Tests")
struct MetaScopeCoreTests {

    // MARK: - 1. ComfyUI Flux Pipeline (PNG tEXt)

    @Test("Extracts ComfyUI Flux SamplerCustomAdvanced + Power Lora Loader from PNG tEXt")
    func testComfyUIFluxPNG() throws {
        let promptJSON = #"""
        {
          "1": {
            "class_type": "UNETLoader",
            "inputs": { "unet_name": "flux1-dev-fp8.safetensors", "weight_dtype": "fp8_e4m3fn" }
          },
          "2": {
            "class_type": "DualCLIPLoader",
            "inputs": { "clip_name1": "t5xxl_fp8_e4m3fn.safetensors", "clip_name2": "clip_l.safetensors", "type": "flux" }
          },
          "3": {
            "class_type": "VAELoader",
            "inputs": { "vae_name": "ae.safetensors" }
          },
          "4": {
            "class_type": "Power Lora Loader (rgthree)",
            "inputs": {
              "model": ["1", 0],
              "clip": ["2", 0],
              "lora_1": { "on": true, "lora": "styles/cinematic_neon_v2.safetensors", "strength": 0.75 },
              "lora_2": { "on": false, "lora": "disabled_lora.safetensors", "strength": 1.0 }
            }
          },
          "5": {
            "class_type": "CLIPTextEncodeFlux",
            "inputs": {
              "clip": ["4", 1],
              "clip_l": "cyberpunk rain alley",
              "t5xxl": "cinematic wide shot of a cyberpunk rain-soaked neon alley in Tokyo at midnight",
              "guidance": 3.5
            }
          },
          "6": {
            "class_type": "FluxGuidance",
            "inputs": { "conditioning": ["5", 0], "guidance": 3.5 }
          },
          "7": {
            "class_type": "BasicGuider",
            "inputs": { "model": ["4", 0], "conditioning": ["6", 0] }
          },
          "8": {
            "class_type": "RandomNoise",
            "inputs": { "noise_seed": 9876543210 }
          },
          "9": {
            "class_type": "KSamplerSelect",
            "inputs": { "sampler_name": "euler" }
          },
          "10": {
            "class_type": "BasicScheduler",
            "inputs": { "model": ["4", 0], "scheduler": "simple", "steps": 28, "denoise": 1.0 }
          },
          "11": {
            "class_type": "EmptySD3LatentImage",
            "inputs": { "width": 1024, "height": 1536, "batch_size": 1 }
          },
          "12": {
            "class_type": "SamplerCustomAdvanced",
            "inputs": {
              "noise": ["8", 0],
              "guider": ["7", 0],
              "sampler": ["9", 0],
              "sigmas": ["10", 0],
              "latent_image": ["11", 0]
            }
          }
        }
        """#

        let pngData = try Self.makeSyntheticPNG(width: 64, height: 64, textChunks: [("prompt", promptJSON)])
        let meta = MetadataExtractor.extract(data: pngData, fileName: "flux_test.png")

        #expect(meta.generator == .comfyUI)
        #expect(meta.comfyNodes.count == 12)
        #expect(meta.prompts.contains { $0.text.contains("cyberpunk rain-soaked neon alley") })
        #expect(meta.prompts.contains { $0.text == "cyberpunk rain alley" })

        #expect(meta.models.contains { $0.category == .unet && $0.displayName == "flux1-dev-fp8.safetensors" })
        #expect(meta.models.contains { $0.category == .lora && $0.displayName == "cinematic_neon_v2.safetensors" && $0.strengthModel == 0.75 })
        #expect(!meta.models.contains { $0.displayName == "disabled_lora.safetensors" })
        #expect(meta.models.contains { $0.category == .vae && $0.displayName == "ae.safetensors" })
        #expect(meta.models.contains { $0.category == .clip && $0.displayName == "t5xxl_fp8_e4m3fn.safetensors" })

        let paramDict = Dictionary(uniqueKeysWithValues: meta.parameters.map { ($0.key, $0.value) })
        #expect(paramDict["Seed"] == "9876543210")
        #expect(paramDict["Steps"] == "28")
        #expect(paramDict["Sampler"] == "euler")
        #expect(paramDict["Scheduler"] == "simple")
        #expect(paramDict["Flux Guidance"] == "3.5")
        #expect(paramDict["Latent Size"] == "1024 × 1536")
    }

    // MARK: - 2. ComfyUI Classic SDXL via Compressed PNG zTXt

    @Test("Extracts ComfyUI KSampler metadata from zlib-compressed PNG zTXt chunk")
    func testComfyUIzTXtPNG() throws {
        let promptJSON = #"""
        {
          "3": {
            "class_type": "KSampler",
            "inputs": {
              "seed": 424242,
              "steps": 30,
              "cfg": 6.5,
              "sampler_name": "dpmpp_2m_sde",
              "scheduler": "karras",
              "denoise": 1.0,
              "model": ["10", 0],
              "positive": ["6", 0],
              "negative": ["7", 0],
              "latent_image": ["5", 0]
            }
          },
          "4": {
            "class_type": "CheckpointLoaderSimple",
            "inputs": { "ckpt_name": "juggernautXL_v9.safetensors" }
          },
          "10": {
            "class_type": "LoraLoader",
            "inputs": {
              "model": ["4", 0],
              "clip": ["4", 1],
              "lora_name": "detail_tweaker_xl.safetensors",
              "strength_model": 0.6,
              "strength_clip": 0.5
            }
          },
          "5": {
            "class_type": "EmptyLatentImage",
            "inputs": { "width": 1024, "height": 1024, "batch_size": 1 }
          },
          "6": {
            "class_type": "CLIPTextEncode",
            "inputs": { "clip": ["10", 1], "text": "moody alpine cabin in winter snow, golden hour, embedding:epiCPhoto" }
          },
          "7": {
            "class_type": "CLIPTextEncode",
            "inputs": { "clip": ["10", 1], "text": "blurry, watermark, lowres" }
          }
        }
        """#

        let pngData = try Self.makeSyntheticPNG(width: 32, height: 32, zTXtChunks: [("prompt", promptJSON)])
        let meta = MetadataExtractor.extract(data: pngData, fileName: "sdxl_ztxt.png")

        #expect(meta.generator == .comfyUI)
        #expect(meta.primaryPositivePrompt?.contains("moody alpine cabin") == true)
        #expect(meta.primaryNegativePrompt == "blurry, watermark, lowres")
        #expect(meta.models.contains { $0.category == .checkpoint && $0.displayName == "juggernautXL_v9.safetensors" })
        #expect(meta.models.contains { $0.category == .lora && $0.displayName == "detail_tweaker_xl.safetensors" && $0.strengthModel == 0.6 && $0.strengthClip == 0.5 })
        #expect(meta.models.contains { $0.category == .embedding && $0.displayName == "epiCPhoto" })
    }

    // MARK: - 3. AUTOMATIC1111 / Forge (PNG iTXt compressed)

    @Test("Extracts AUTOMATIC1111/Forge prompts, LoRAs, hashes, and params from compressed PNG iTXt")
    func testA1111CompressediTXt() throws {
        let params = """
        masterpiece, portrait of an astronaut in a dark obsidian visor, <lora:add_detail:0.8>, <lora:film_grain:0.4:0.3>
        Negative prompt: worst quality, bad hands, cartoon
        Steps: 32, Sampler: DPM++ 2M, Schedule type: Karras, CFG scale: 7, Seed: 1122334455, Size: 896x1152, Model hash: 7f96a1a9ca, Model: realisticVisionV60, VAE: vae-ft-mse-840000.safetensors, Clip skip: 2, Lora hashes: "add_detail: 7c6bad76eb54, film_grain: a1b2c3d4e5f6", Version: f2.0.1v1.10.1-previous-548
        """

        let pngData = try Self.makeSyntheticPNG(width: 32, height: 32, iTXtChunks: [("parameters", params, true)])
        let meta = MetadataExtractor.extract(data: pngData, fileName: "forge.png")

        #expect(meta.generator == .automatic1111)
        #expect(meta.primaryPositivePrompt?.contains("astronaut in a dark obsidian visor") == true)
        #expect(meta.primaryNegativePrompt == "worst quality, bad hands, cartoon")
        #expect(meta.models.contains { $0.category == .checkpoint && $0.name == "realisticVisionV60" && $0.hash == "7f96a1a9ca" })
        #expect(meta.models.contains { $0.category == .vae && $0.name == "vae-ft-mse-840000.safetensors" })
        #expect(meta.models.contains { $0.category == .lora && $0.name == "add_detail" && $0.strengthModel == 0.8 && $0.hash == "7c6bad76eb54" })
        #expect(meta.models.contains { $0.category == .lora && $0.name == "film_grain" && $0.strengthModel == 0.4 && $0.strengthClip == 0.3 })

        let pMap = Dictionary(uniqueKeysWithValues: meta.parameters.map { ($0.key, $0.value) })
        #expect(pMap["Seed"] == "1122334455")
        #expect(pMap["Steps"] == "32")
        #expect(pMap["Clip skip"] == "2")
    }

    // MARK: - 4. NovelAI V4 Stealth Alpha LSB (`stealth_pngcomp`)

    @Test("Extracts gzipped NovelAI V4 stealth metadata from PNG Alpha LSB channel and strips cleanly")
    func testNovelAIStealthPNGAndStrip() throws {
        let novelAIJSON = #"""
        {
          "Software": "NovelAI",
          "Source": "NovelAI Diffusion V4 Full",
          "Comment": "{\"v4_prompt\":{\"caption\":{\"base_caption\":\"starlit observatory interior, painterly lighting\",\"char_captions\":[{\"char_caption\":\"1girl, silver hair, astronomer robe\"}]}},\"v4_negative_prompt\":{\"caption\":{\"base_caption\":\"lowres, bad anatomy\"}},\"steps\":28,\"scale\":5.5,\"seed\":777888,\"sampler\":\"k_euler_ancestral\"}"
        }
        """#

        let stealthPNG = try Self.makeStealthAlphaPNG(width: 128, height: 128, payload: novelAIJSON, compress: true)
        let meta = MetadataExtractor.extract(data: stealthPNG, fileName: "nai_stealth.png")

        #expect(meta.generator == .novelAI)
        #expect(meta.isStealthMetadata == true)
        #expect(meta.prompts.contains { $0.kind == .positive && $0.text.contains("starlit observatory") })
        #expect(meta.prompts.contains { $0.kind == .character && $0.text.contains("silver hair") })
        #expect(meta.prompts.contains { $0.kind == .negative && $0.text == "lowres, bad anatomy" })
        #expect(meta.models.contains { $0.name == "NovelAI Diffusion V4 Full" })

        // Verify MetadataStripper removes stealth metadata cleanly
        let tmpOut = FileManager.default.temporaryDirectory.appendingPathComponent("stripped_\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmpOut) }
        try MetadataStripper.stripMetadata(from: stealthPNG, to: tmpOut, outputType: .png)

        let strippedMeta = try MetadataExtractor.extract(from: tmpOut)
        #expect(strippedMeta.generator == .none)
        #expect(strippedMeta.prompts.isEmpty)
        #expect(strippedMeta.isStealthMetadata == false)
    }

    // MARK: - 5. InvokeAI, SwarmUI, Fooocus, Draw Things, Midjourney

    @Test("Extracts InvokeAI, SwarmUI, Fooocus, Draw Things, and Midjourney formats")
    func testOtherGenerators() throws {
        // InvokeAI
        let invokeJSON = #"""
        {"app_version":"4.2.0","positive_prompt":"emerald forest","negative_prompt":"fog","model":{"name":"sdxl_base","hash":"abc123"},"loras":[{"model":{"name":"nature_lora"},"weight":0.7}],"seed":1234,"steps":25,"cfg_scale":7.0,"scheduler":"dpmpp_2m_k","width":1024,"height":1024}
        """#
        let invokePNG = try Self.makeSyntheticPNG(width: 16, height: 16, textChunks: [("invokeai_metadata", invokeJSON)])
        let invokeMeta = MetadataExtractor.extract(data: invokePNG, fileName: "invoke.png")
        #expect(invokeMeta.generator == .invokeAI)
        #expect(invokeMeta.primaryPositivePrompt == "emerald forest")
        #expect(invokeMeta.models.contains { $0.category == .lora && $0.name == "nature_lora" })

        // SwarmUI
        let swarmJSON = #"""
        {"sui_image_params":{"prompt":"retro synthwave car","negativeprompt":"blurry","model":"flux1-dev","loras":["synth_lora"],"loraweights":[0.85],"steps":20,"cfgscale":1.0,"seed":555,"width":1024,"height":768}}
        """#
        let swarmPNG = try Self.makeSyntheticPNG(width: 16, height: 16, textChunks: [("parameters", swarmJSON)])
        let swarmMeta = MetadataExtractor.extract(data: swarmPNG, fileName: "swarm.png")
        #expect(swarmMeta.generator == .swarmUI)
        #expect(swarmMeta.primaryPositivePrompt == "retro synthwave car")
        #expect(swarmMeta.models.contains { $0.category == .lora && $0.name == "synth_lora" && $0.strengthModel == 0.85 })

        // Draw Things
        let drawThingsJSON = #"""
        {"c":"minimalist ceramic vase on slate table","uc":"plastic, noisy","model":"flux_1_dev_q8p.ckpt","steps":24,"scale":3.5,"seed":9001,"sampler":"Euler A Trailing","size":"1024x1024"}
        """#
        let dtPNG = try Self.makeSyntheticPNG(width: 16, height: 16, textChunks: [("Comment", drawThingsJSON)])
        let dtMeta = MetadataExtractor.extract(data: dtPNG, fileName: "drawthings.png")
        #expect(dtMeta.generator == .drawThings)
        #expect(dtMeta.primaryPositivePrompt == "minimalist ceramic vase on slate table")

        // Midjourney
        let mjDesc = "brutalist concrete museum overlooking stormy ocean --ar 16:9 --v 6.1 --stylize 250 --no people, cars Job ID: 9a8b7c6d-1234"
        let mjPNG = try Self.makeSyntheticPNG(width: 16, height: 16, textChunks: [("Description", mjDesc)])
        let mjMeta = MetadataExtractor.extract(data: mjPNG, fileName: "mj.png")
        #expect(mjMeta.generator == .midjourney)
        #expect(mjMeta.primaryPositivePrompt == "brutalist concrete museum overlooking stormy ocean")
        #expect(mjMeta.primaryNegativePrompt == "people, cars")
    }

    // MARK: - 6. Civitai AIR URN Parsing & API Decoding

    @Test("Parses Civitai AIR URNs and decodes Civitai API model-version and model responses")
    func testCivitaiAIRAndResolutionDecoding() throws {
        let ckpt = ModelReference(category: .checkpoint, name: "urn:air:sdxl:checkpoint:civitai:477851@834838")
        #expect(ckpt.isAIRIdentifier == true)
        #expect(ckpt.civitaiModelID == 477851)
        #expect(ckpt.civitaiVersionID == 834838)
        #expect(ckpt.canResolveOnline == true)
        #expect(ckpt.directCivitaiURL?.absoluteString == "https://civitai.com/models/477851?modelVersionId=834838")

        let lora = ModelReference(category: .lora, name: "urn:air:sdxl:lora:civitai:122213@133046", strengthModel: 1.0)
        #expect(lora.civitaiModelID == 122213)
        #expect(lora.civitaiVersionID == 133046)

        let upscaler = ModelReference(category: .upscaler, name: "urn:air:other:upscaler:civitai:147759@164821")
        #expect(upscaler.civitaiModelID == 147759)
        #expect(upscaler.civitaiVersionID == 164821)

        // Decode sample Civitai /api/v1/model-versions/{id} payload
        let versionPayload = #"""
        {
          "id": 834838,
          "modelId": 477851,
          "name": "v2.0",
          "baseModel": "Pony",
          "model": { "name": "DucHaiten-Pony-Real", "type": "Checkpoint" },
          "files": [
            { "name": "duchaitenPonyReal_v20.safetensors", "primary": true }
          ]
        }
        """#
        let decoded = try #require(CivitaiModelResolver.decodeVersionResponse(Data(versionPayload.utf8)))
        #expect(decoded.modelID == 477851)
        #expect(decoded.versionID == 834838)
        #expect(decoded.modelName == "DucHaiten-Pony-Real")
        #expect(decoded.versionName == "v2.0")
        #expect(decoded.baseModel == "Pony")
        #expect(decoded.fileName == "duchaitenPonyReal_v20.safetensors")

        let resolvedCkpt = ckpt.applyingResolved(
            modelID: decoded.modelID,
            versionID: decoded.versionID,
            name: decoded.modelName,
            versionName: decoded.versionName,
            baseModel: decoded.baseModel,
            fileName: decoded.fileName
        )
        #expect(resolvedCkpt.displayName == "DucHaiten-Pony-Real")
        #expect(resolvedCkpt.copyText.contains("DucHaiten-Pony-Real"))
        #expect(resolvedCkpt.copyText.contains("https://civitai.com/models/477851?modelVersionId=834838"))

        // Verify A1111 Civitai resources with bare modelVersionId (no modelName) are preserved for resolution
        let a1111Text = """
        epic portrait
        Steps: 20, Sampler: Euler, CFG scale: 7, Seed: 42, Civitai resources: [{"type":"checkpoint","modelVersionId":834838},{"type":"lora","modelVersionId":133046,"weight":0.85}]
        """
        let a1111 = A1111Parser.parse(a1111Text)
        #expect(a1111.models.contains { $0.category == .checkpoint && $0.civitaiVersionID == 834838 })
        #expect(a1111.models.contains { $0.category == .lora && $0.civitaiVersionID == 133046 && $0.strengthModel == 0.85 })
    }

    // MARK: - Synthetic Image Builders for Testing

    private static func makeSyntheticPNG(
        width: Int,
        height: Int,
        textChunks: [(String, String)] = [],
        zTXtChunks: [(String, String)] = [],
        iTXtChunks: [(String, String, Bool)] = []
    ) throws -> Data {
        let basePNG = try renderBlankPNG(width: width, height: height, pixels: nil)
        // Insert custom chunks right before IEND (last 12 bytes)
        var out = Data(basePNG.dropLast(12))
        for (k, v) in textChunks {
            var payload = Data(k.utf8)
            payload.append(0)
            payload.append(Data(v.utf8))
            out.append(makePNGChunk(type: "tEXt", payload: payload))
        }
        for (k, v) in zTXtChunks {
            var payload = Data(k.utf8)
            payload.append(0)
            payload.append(0) // zlib compression method
            let compressed = try #require(ZlibHelper.zlibCompress(Data(v.utf8)))
            payload.append(compressed)
            out.append(makePNGChunk(type: "zTXt", payload: payload))
        }
        for (k, v, compress) in iTXtChunks {
            var payload = Data(k.utf8)
            payload.append(0)
            payload.append(compress ? 1 : 0)
            payload.append(0) // compression method
            payload.append(0) // empty language tag
            payload.append(0) // empty translated keyword
            if compress {
                let compressed = try #require(ZlibHelper.zlibCompress(Data(v.utf8)))
                payload.append(compressed)
            } else {
                payload.append(Data(v.utf8))
            }
            out.append(makePNGChunk(type: "iTXt", payload: payload))
        }
        out.append(basePNG.suffix(12)) // IEND
        return out
    }

    private static func makeStealthAlphaPNG(width: Int, height: Int, payload: String, compress: Bool) throws -> Data {
        let sig = compress ? "stealth_pngcomp" : "stealth_pnginfo"
        let rawPayload = Data(payload.utf8)
        let body: Data
        if compress {
            body = try #require(ZlibHelper.gzipCompress(rawPayload))
        } else {
            body = rawPayload
        }

        var bitStream: [UInt8] = []
        func appendBits(_ bytes: [UInt8]) {
            for byte in bytes {
                for shift in (0..<8).reversed() {
                    bitStream.append((byte >> shift) & 1)
                }
            }
        }
        appendBits(Array(sig.utf8))
        let bitLen = UInt32(body.count * 8)
        appendBits([
            UInt8((bitLen >> 24) & 0xFF),
            UInt8((bitLen >> 16) & 0xFF),
            UInt8((bitLen >> 8) & 0xFF),
            UInt8(bitLen & 0xFF)
        ])
        appendBits(Array(body))

        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        var bitIdx = 0
        for x in 0..<width {
            for y in 0..<height {
                let p = (y * width + x) * 4
                rgba[p] = 28
                rgba[p + 1] = 34
                rgba[p + 2] = 52
                if bitIdx < bitStream.count {
                    rgba[p + 3] = (254 & 0xFE) | bitStream[bitIdx]
                    bitIdx += 1
                } else {
                    rgba[p + 3] = 255
                }
            }
        }
        return try renderBlankPNG(width: width, height: height, pixels: rgba)
    }

    private static func renderBlankPNG(width: Int, height: Int, pixels: [UInt8]?) throws -> Data {
        var buffer = pixels ?? [UInt8](repeating: 255, count: width * height * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let provider = try #require(CGDataProvider(data: Data(buffer) as CFData))
        let cgImage = try #require(
            CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
        )
        let mutableData = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cgImage, nil)
        #expect(CGImageDestinationFinalize(dest))
        buffer.removeAll(keepingCapacity: false)
        return mutableData as Data
    }

    private static func makePNGChunk(type: String, payload: Data) -> Data {
        var chunk = Data()
        var len = UInt32(payload.count).bigEndian
        chunk.append(Data(bytes: &len, count: 4))
        let typeData = Data(type.utf8)
        chunk.append(typeData)
        chunk.append(payload)

        var crcInput = typeData
        crcInput.append(payload)
        let crcValue: UInt32 = crcInput.withUnsafeBytes { ptr in
            let base = ptr.bindMemory(to: Bytef.self).baseAddress
            return UInt32(zlib.crc32(0, base, uInt(crcInput.count)))
        }
        var crcBE = crcValue.bigEndian
        chunk.append(Data(bytes: &crcBE, count: 4))
        return chunk
    }
}
