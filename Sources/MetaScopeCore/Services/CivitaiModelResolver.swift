import Foundation

public struct CivitaiResolvedInfo: Codable, Hashable, Sendable {
    public let modelID: Int
    public let versionID: Int?
    public let modelName: String
    public let versionName: String?
    public let baseModel: String?
    public let fileName: String?

    public init(
        modelID: Int,
        versionID: Int? = nil,
        modelName: String,
        versionName: String? = nil,
        baseModel: String? = nil,
        fileName: String? = nil
    ) {
        self.modelID = modelID
        self.versionID = versionID
        self.modelName = modelName
        self.versionName = versionName
        self.baseModel = baseModel
        self.fileName = fileName
    }
}

/// Resolves Civitai AIR URNs (`urn:air:...:civitai:<modelId>@<versionId>`), model version IDs,
/// and model file hashes into human-readable model titles, version names, and direct Civitai links.
public actor CivitaiModelResolver {
    public static let shared = CivitaiModelResolver()

    private var memoryCache: [String: CivitaiResolvedInfo] = [:]
    private var negativeCache: Set<String> = []
    private let cacheFileURL: URL?
    private let session: URLSession
    private var didLoadDiskCache = false

    public init(cacheFileURL: URL? = CivitaiModelResolver.defaultCacheURL(), session: URLSession? = nil) {
        self.cacheFileURL = cacheFileURL
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 8
            config.timeoutIntervalForResource = 12
            config.httpAdditionalHeaders = [
                "Accept": "application/json",
                "User-Agent": "MetaScope/1.0 (macOS)"
            ]
            self.session = URLSession(configuration: config)
        }
    }

    public static func defaultCacheURL() -> URL? {
        guard let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = cachesDir.appendingPathComponent("com.murph.metascope", isDirectory: true)
        return dir.appendingPathComponent("civitai-model-cache.json")
    }

    /// Resolves all eligible models in parallel and returns the updated array preserving order.
    public func resolveModels(_ models: [ModelReference]) async -> [ModelReference] {
        loadDiskCacheIfNeeded()

        var indexedResults: [Int: ModelReference] = [:]
        await withTaskGroup(of: (Int, ModelReference).self) { group in
            for (index, model) in models.enumerated() {
                group.addTask {
                    let resolved = await self.resolve(model)
                    return (index, resolved)
                }
            }
            for await (index, updated) in group {
                indexedResults[index] = updated
            }
        }

        saveDiskCache()
        return models.indices.map { indexedResults[$0] ?? models[$0] }
    }

    public func resolve(_ model: ModelReference) async -> ModelReference {
        loadDiskCacheIfNeeded()

        // 1. Prefer version ID lookup (gives exact model name + version name + primary filename)
        if let versionID = model.civitaiVersionID {
            let key = "v:\(versionID)"
            if let cached = memoryCache[key] {
                return apply(cached, to: model)
            }
            if !negativeCache.contains(key) {
                if let info = await fetchByVersionID(versionID, fallbackModelID: model.civitaiModelID) {
                    memoryCache[key] = info
                    return apply(info, to: model)
                } else {
                    negativeCache.insert(key)
                }
            }
        }

        // 2. Fallback to model ID lookup (if version lookup failed or only modelID is present)
        if let modelID = model.civitaiModelID {
            let key = "m:\(modelID)"
            if let cached = memoryCache[key] {
                return apply(cached, to: model)
            }
            if !negativeCache.contains(key) {
                if let info = await fetchByModelID(modelID, versionID: model.civitaiVersionID) {
                    memoryCache[key] = info
                    return apply(info, to: model)
                } else {
                    negativeCache.insert(key)
                }
            }
        }

        // 3. Fallback to hash lookup (AutoV2 / SHA-256 hash from A1111/Forge/InvokeAI)
        if let hash = model.hash?.trimmingCharacters(in: .whitespacesAndNewlines), hash.count >= 8 {
            let key = "h:\(hash.lowercased())"
            if let cached = memoryCache[key] {
                return apply(cached, to: model)
            }
            if !negativeCache.contains(key) {
                if let info = await fetchByHash(hash) {
                    memoryCache[key] = info
                    return apply(info, to: model)
                } else {
                    negativeCache.insert(key)
                }
            }
        }

        return model
    }

    // MARK: - API Fetching

    private func fetchByVersionID(_ versionID: Int, fallbackModelID: Int?) async -> CivitaiResolvedInfo? {
        guard let url = URL(string: "https://civitai.com/api/v1/model-versions/\(versionID)") else { return nil }
        guard let data = await performGET(url) else { return nil }
        return Self.decodeVersionResponse(data, fallbackModelID: fallbackModelID)
    }

    private func fetchByModelID(_ modelID: Int, versionID: Int?) async -> CivitaiResolvedInfo? {
        guard let url = URL(string: "https://civitai.com/api/v1/models/\(modelID)") else { return nil }
        guard let data = await performGET(url) else { return nil }
        return Self.decodeModelResponse(data, requestedVersionID: versionID)
    }

    private func fetchByHash(_ hash: String) async -> CivitaiResolvedInfo? {
        guard let encoded = hash.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://civitai.com/api/v1/model-versions/by-hash/\(encoded)") else {
            return nil
        }
        guard let data = await performGET(url) else { return nil }
        return Self.decodeVersionResponse(data, fallbackModelID: nil)
    }

    private func performGET(_ url: URL) async -> Data? {
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return data
        } catch {
            return nil
        }
    }

    // MARK: - Pure Decoders (Unit-Testable Offline)

    public static func decodeVersionResponse(_ data: Data, fallbackModelID: Int? = nil) -> CivitaiResolvedInfo? {
        guard let json = JSONValue.parse(data), let obj = json.objectValue else { return nil }
        let versionID = obj["id"]?.intValue.map(Int.init)
        let modelID = obj["modelId"]?.intValue.map(Int.init) ?? fallbackModelID
        let modelName = obj["model"]?["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let versionName = obj["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseModel = obj["baseModel"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)

        let files = obj["files"]?.arrayValue ?? []
        let primaryFile = files.first(where: { $0["primary"]?.boolValue == true }) ?? files.first
        let fileName = primaryFile?["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let resolvedModelID = modelID,
              let resolvedName = (modelName?.isEmpty == false ? modelName : versionName),
              !resolvedName.isEmpty else {
            return nil
        }

        return CivitaiResolvedInfo(
            modelID: resolvedModelID,
            versionID: versionID,
            modelName: resolvedName,
            versionName: versionName,
            baseModel: baseModel,
            fileName: fileName
        )
    }

    public static func decodeModelResponse(_ data: Data, requestedVersionID: Int? = nil) -> CivitaiResolvedInfo? {
        guard let json = JSONValue.parse(data), let obj = json.objectValue else { return nil }
        guard let modelID = obj["id"]?.intValue.map(Int.init),
              let modelName = obj["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !modelName.isEmpty else {
            return nil
        }

        var matchedVersionName: String?
        var matchedBaseModel: String?
        var matchedFileName: String?

        if let versions = obj["modelVersions"]?.arrayValue {
            let match = versions.first(where: { v in
                if let req = requestedVersionID {
                    return v["id"]?.intValue.map(Int.init) == req
                }
                return true
            })
            matchedVersionName = match?["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            matchedBaseModel = match?["baseModel"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            let files = match?["files"]?.arrayValue ?? []
            let primaryFile = files.first(where: { $0["primary"]?.boolValue == true }) ?? files.first
            matchedFileName = primaryFile?["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return CivitaiResolvedInfo(
            modelID: modelID,
            versionID: requestedVersionID,
            modelName: modelName,
            versionName: matchedVersionName,
            baseModel: matchedBaseModel,
            fileName: matchedFileName
        )
    }

    // MARK: - Helpers & Disk Cache

    private func apply(_ info: CivitaiResolvedInfo, to model: ModelReference) -> ModelReference {
        model.applyingResolved(
            modelID: info.modelID,
            versionID: info.versionID,
            name: info.modelName,
            versionName: info.versionName,
            baseModel: info.baseModel,
            fileName: info.fileName
        )
    }

    private func loadDiskCacheIfNeeded() {
        guard !didLoadDiskCache else { return }
        didLoadDiskCache = true
        guard let url = cacheFileURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: CivitaiResolvedInfo].self, from: data) else {
            return
        }
        memoryCache = decoded
    }

    private func saveDiskCache() {
        guard let url = cacheFileURL, !memoryCache.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(memoryCache)
            try data.write(to: url, options: .atomic)
        } catch {
            // Non-fatal cache write failure
        }
    }
}
