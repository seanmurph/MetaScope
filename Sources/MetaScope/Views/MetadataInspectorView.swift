import AppKit
import MetaScopeCore
import SwiftUI

struct MetadataInspectorView: View {
    @Environment(\.fontScale) private var fontScale
    let metadata: ExtractedMetadata
    @Bindable var appState: AppState

    @State private var searchQuery: String = ""
    @State private var expandedNodeIDs: Set<String> = []
    @State private var showExtraParams: Bool = false

    private var availableTabs: [InspectorTab] {
        if !metadata.comfyNodes.isEmpty {
            return [.overview, .nodes, .raw]
        }
        return [.overview, .raw]
    }

    var body: some View {
        VStack(spacing: 0) {
            // Segmented Tab Header
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(availableTabs) { tab in
                        tabButton(tab)
                    }
                }
                .padding(3)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))

                Spacer()

                if appState.activeTab != .overview {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .scaledFont(size: 11)
                            .foregroundStyle(Theme.textMuted)
                        TextField(
                            appState.activeTab == .nodes ? "Filter nodes or inputs…" : "Filter raw metadata…",
                            text: $searchQuery
                        )
                        .textFieldStyle(.plain)
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 175)

                        if !searchQuery.isEmpty {
                            Button {
                                searchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .scaledFont(size: 11)
                                    .foregroundStyle(Theme.textMuted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Theme.sidebar)

            Divider().overlay(Theme.border)

            // Active Tab Content
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    switch effectiveTab {
                    case .overview:
                        overviewContent
                    case .nodes:
                        nodesContent
                    case .raw:
                        rawContent
                    }
                }
                .padding(16)
            }
            .background(Theme.canvas)
        }
        .onChange(of: metadata.id) { _, _ in
            searchQuery = ""
            expandedNodeIDs.removeAll()
            if appState.activeTab == .nodes && metadata.comfyNodes.isEmpty {
                appState.activeTab = .overview
            }
        }
    }

    private var effectiveTab: InspectorTab {
        if appState.activeTab == .nodes && metadata.comfyNodes.isEmpty {
            return .overview
        }
        return appState.activeTab
    }

    private func tabButton(_ tab: InspectorTab) -> some View {
        let isSelected = effectiveTab == tab
        let badgeCount: Int? = {
            switch tab {
            case .overview: return nil
            case .nodes: return metadata.comfyNodes.count
            case .raw: return metadata.rawEntries.count
            }
        }()

        return Button {
            withAnimation(.easeOut(duration: 0.15)) {
                appState.activeTab = tab
            }
        } label: {
            HStack(spacing: 5) {
                Text(tab.rawValue)
                    .scaledFont(size: 12, weight: isSelected ? .semibold : .medium)
                if let count = badgeCount, count > 0 {
                    Text("\(count)")
                        .scaledFont(size: 10, weight: .semibold, design: .monospaced)
                        .foregroundStyle(isSelected ? Theme.accentBright : Theme.textMuted)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            isSelected ? Theme.accent.opacity(0.22) : Color.white.opacity(0.06),
                            in: Capsule()
                        )
                }
            }
            .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                isSelected ? Theme.surfaceElevated : .clear,
                in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Overview Tab

    @ViewBuilder
    private var overviewContent: some View {
        if !metadata.hasGenerationData && metadata.rawEntries.isEmpty {
            noMetadataCard
        } else {
            // 1. Prompts Section
            if !metadata.prompts.isEmpty {
                if metadata.prompts.count > 1 {
                    HStack {
                        Text("PROMPTS")
                            .scaledFont(size: 10.5, weight: .semibold)
                            .tracking(1.0)
                            .foregroundStyle(Theme.textMuted)
                        Spacer()
                        CopyActionButton("Copy All Prompts") {
                            appState.copy(metadata.allPromptsCopyText, label: "All Prompts")
                        }
                    }
                    .padding(.horizontal, 2)
                    .padding(.bottom, -4)
                }

                ForEach(metadata.prompts) { prompt in
                    promptCard(prompt)
                }
            }

            // 2. Models & LoRAs Section
            if !metadata.models.isEmpty {
                modelsCard
            }

            // 3. Generation Parameters Grid
            if !metadata.parameters.isEmpty {
                parametersCard
            }

            // 4. ComfyUI Workflow Quick Actions
            if metadata.rawPromptJSON != nil || metadata.rawWorkflowJSON != nil {
                comfyWorkflowCard
            }

            // 5. Extra Parameters (Collapsible)
            if !metadata.extraParameters.isEmpty {
                extraParametersCard
            }
        }
    }

    private func promptCard(_ prompt: PromptSection) -> some View {
        let color = Theme.color(for: prompt.kind)
        let wordCount = prompt.text.split(whereSeparator: \.isWhitespace).count
        let subtitle: String = {
            if let src = prompt.sourceNode {
                return "\(src) · \(wordCount) words"
            }
            return "\(wordCount) words · \(prompt.text.count) chars"
        }()

        return DarkCard(
            title: prompt.label,
            subtitle: subtitle,
            icon: prompt.kind == .negative ? "minus.circle.fill" : "text.quote",
            accentColor: color
        ) {
            CopyActionButton("Copy") {
                appState.copy(prompt.text, label: prompt.label)
            }
        } content: {
            Text(prompt.text)
                .scaledFont(size: 13, weight: .regular)
                .foregroundStyle(Theme.textPrimary)
                .lineSpacing(4 * fontScale)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var modelsCard: some View {
        let isResolving = appState.resolvingImageIDs.contains(metadata.id)
        return DarkCard(
            title: "Models & Resources",
            subtitle: "\(metadata.models.count) detected — click any item to copy",
            icon: "cube.transparent.fill",
            accentColor: Theme.sky
        ) {
            HStack(spacing: 8) {
                if isResolving {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Resolving…")
                            .scaledFont(size: 10.5, weight: .medium)
                            .foregroundStyle(Theme.textMuted)
                    }
                }
                CopyActionButton("Copy All") {
                    appState.copy(metadata.modelsCopyText, label: "Models List")
                }
            }
        } content: {
            VStack(spacing: 7) {
                ForEach(metadata.models) { model in
                    ModelRowView(model: model, isResolving: isResolving && model.canResolveOnline && model.resolvedName == nil, appState: appState)
                }
            }
        }
    }

    private var parametersCard: some View {
        let minColWidth = max(145, 145 * fontScale)
        let maxColWidth = max(240, 240 * fontScale)

        return DarkCard(
            title: "Generation Parameters",
            subtitle: "Click any parameter to copy its value",
            icon: "slider.horizontal.3",
            accentColor: Theme.accent
        ) {
            CopyActionButton("Copy All") {
                appState.copy(metadata.parametersCopyText, label: "Parameters")
            }
        } content: {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: minColWidth, maximum: maxColWidth), spacing: 8)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(metadata.parameters) { param in
                    ParameterChipView(param: param, appState: appState)
                }
            }
        }
    }

    private var comfyWorkflowCard: some View {
        DarkCard(
            title: "ComfyUI Graph & JSON",
            subtitle: "\(metadata.comfyNodes.count) nodes embedded",
            icon: "point.3.connected.trianglepath.dotted",
            accentColor: Theme.accent
        ) {
            EmptyView()
        } content: {
            FlowLayout(spacing: 8) {
                if let promptJSON = metadata.rawPromptJSON {
                    CopyActionButton("Copy Prompt JSON") {
                        appState.copy(promptJSON, label: "ComfyUI Prompt JSON")
                    }
                }
                if let workflowJSON = metadata.rawWorkflowJSON {
                    CopyActionButton("Copy Workflow JSON") {
                        appState.copy(workflowJSON, label: "ComfyUI Workflow JSON")
                    }
                }
                Button {
                    appState.exportComfyWorkflowJSON()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.down")
                            .scaledFont(size: 11, weight: .semibold)
                        Text("Export .json File")
                            .scaledFont(size: 11, weight: .medium)
                    }
                    .foregroundStyle(Theme.accentBright)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Theme.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.accent.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)

                if !metadata.comfyNodes.isEmpty {
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            appState.activeTab = .nodes
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "list.bullet.indent")
                                .scaledFont(size: 11, weight: .semibold)
                            Text("Inspect \(metadata.comfyNodes.count) Nodes")
                                .scaledFont(size: 11, weight: .medium)
                        }
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var extraParametersCard: some View {
        DarkCard(
            title: "Additional Metadata",
            subtitle: "\(metadata.extraParameters.count) fields",
            icon: "list.bullet.rectangle",
            accentColor: Theme.textSecondary
        ) {
            HStack(spacing: 6) {
                CopyActionButton("Copy") {
                    let text = metadata.extraParameters.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
                    appState.copy(text, label: "Additional Metadata")
                }
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        showExtraParams.toggle()
                    }
                } label: {
                    Image(systemName: showExtraParams ? "chevron.up" : "chevron.down")
                        .scaledFont(size: 11, weight: .semibold)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 24, height: 24)
                        .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
        } content: {
            if showExtraParams || metadata.parameters.isEmpty {
                VStack(spacing: 6) {
                    ForEach(metadata.extraParameters) { param in
                        HStack(alignment: .top, spacing: 10) {
                            Text(param.key)
                                .scaledFont(size: 11.5, weight: .medium, design: .monospaced)
                                .foregroundStyle(Theme.textSecondary)
                                .frame(minWidth: 110 * fontScale, alignment: .leading)
                            Text(param.value)
                                .scaledFont(size: 11.5, design: param.isMonospace ? .monospaced : .default)
                                .foregroundStyle(Theme.textPrimary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            CopyActionButton(compact: true) {
                                appState.copy(param.value, label: param.key)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            } else {
                Text("Click chevron to expand \(metadata.extraParameters.count) additional fields.")
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.18)) { showExtraParams = true }
                    }
            }
        }
    }

    private var noMetadataCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.text.magnifyingglass")
                .scaledFont(size: 30)
                .foregroundStyle(Theme.textMuted)
            Text("No AI Generation Metadata Found")
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(Theme.textPrimary)
            Text("This image does not contain embedded ComfyUI, A1111, NovelAI, InvokeAI, SwarmUI, EXIF, XMP, or Stealth PNG metadata. Many websites and messaging apps strip metadata on upload.")
                .scaledFont(size: 12.5)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 52)
        .padding(.horizontal, 24)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
    }

    // MARK: - Nodes Tab (ComfyUI)

    @ViewBuilder
    private var nodesContent: some View {
        let filteredNodes = filteredComfyNodes
        if filteredNodes.isEmpty {
            Text("No nodes matching “\(searchQuery)”")
                .scaledFont(size: 13)
                .foregroundStyle(Theme.textMuted)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 40)
        } else {
            HStack {
                Text("\(filteredNodes.count) OF \(metadata.comfyNodes.count) NODES")
                    .scaledFont(size: 10.5, weight: .semibold)
                    .tracking(0.8)
                    .foregroundStyle(Theme.textMuted)
                Spacer()
                Button(expandedNodeIDs.count == filteredNodes.count ? "Collapse All" : "Expand All") {
                    withAnimation(.easeOut(duration: 0.18)) {
                        if expandedNodeIDs.count == filteredNodes.count {
                            expandedNodeIDs.removeAll()
                        } else {
                            expandedNodeIDs = Set(filteredNodes.map(\.id))
                        }
                    }
                }
                .buttonStyle(.plain)
                .scaledFont(size: 11.5, weight: .medium)
                .foregroundStyle(Theme.accentBright)
            }
            .padding(.horizontal, 2)

            ForEach(filteredNodes) { node in
                let isExpanded = expandedNodeIDs.contains(node.id) || !searchQuery.isEmpty
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            if expandedNodeIDs.contains(node.id) {
                                expandedNodeIDs.remove(node.id)
                            } else {
                                expandedNodeIDs.insert(node.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text("#\(node.id)")
                                .scaledFont(size: 11, weight: .bold, design: .monospaced)
                                .foregroundStyle(Theme.accentBright)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(Theme.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 5))

                            Text(node.displayTitle)
                                .scaledFont(size: 12.5, weight: .semibold)
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)

                            Spacer()

                            Text("\(node.inputs.count) inputs")
                                .scaledFont(size: 10.5, design: .monospaced)
                                .foregroundStyle(Theme.textMuted)

                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .scaledFont(size: 10.5, weight: .semibold)
                                .foregroundStyle(Theme.textMuted)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if isExpanded && !node.inputs.isEmpty {
                        Divider().overlay(Theme.border)
                        VStack(spacing: 6) {
                            ForEach(node.inputs) { input in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(input.key)
                                        .scaledFont(size: 11, weight: .medium, design: .monospaced)
                                        .foregroundStyle(Theme.textSecondary)
                                        .frame(minWidth: 115 * fontScale, alignment: .leading)
                                    Text(input.value)
                                        .scaledFont(size: 11, design: .monospaced)
                                        .foregroundStyle(Theme.textPrimary)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    CopyActionButton(compact: true) {
                                        appState.copy(input.value, label: "\(node.classType).\(input.key)")
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .padding(12)
                        .background(Theme.codeBackground.opacity(0.55))
                    }
                }
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
            }
        }
    }

    private var filteredComfyNodes: [ComfyNodeSummary] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return metadata.comfyNodes }
        return metadata.comfyNodes.filter { node in
            node.id.lowercased().contains(q)
                || node.classType.lowercased().contains(q)
                || (node.title?.lowercased().contains(q) ?? false)
                || node.inputs.contains { $0.key.lowercased().contains(q) || $0.value.lowercased().contains(q) }
        }
    }

    // MARK: - Raw Metadata Tab

    @ViewBuilder
    private var rawContent: some View {
        let entries = filteredRawEntries
        if entries.isEmpty {
            Text(searchQuery.isEmpty ? "No raw metadata chunks present." : "No raw fields matching “\(searchQuery)”")
                .scaledFont(size: 13)
                .foregroundStyle(Theme.textMuted)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 40)
        } else {
            ForEach(entries) { entry in
                let displayValue = entry.isJSON ? JSONValue.prettyPrint(entry.value) : entry.value
                DarkCard(
                    title: entry.key,
                    subtitle: "\(entry.source) · \(displayValue.count) chars",
                    icon: entry.isJSON ? "curlybraces" : "doc.plaintext",
                    accentColor: entry.isJSON ? Theme.accent : Theme.sky
                ) {
                    CopyActionButton("Copy") {
                        appState.copy(displayValue, label: entry.key)
                    }
                } content: {
                    ScrollView(.horizontal, showsIndicators: true) {
                        Text(displayValue.prefix(40_000))
                            .scaledFont(size: 11.5, design: .monospaced)
                            .foregroundStyle(Theme.textPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 280 * max(1.0, fontScale * 0.9))
                    .padding(10)
                    .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                }
            }
        }
    }

    private var filteredRawEntries: [RawMetadataEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return metadata.rawEntries }
        return metadata.rawEntries.filter {
            $0.key.lowercased().contains(q)
                || $0.source.lowercased().contains(q)
                || $0.value.lowercased().contains(q)
        }
    }
}

// MARK: - Model Row (Click to Copy + Direct Civitai Link & Resolution)

private struct ModelRowView: View {
    @Environment(\.fontScale) private var fontScale
    let model: ModelReference
    let isResolving: Bool
    let appState: AppState

    @State private var isHovering = false
    @State private var copied = false

    private var hasResolvedName: Bool {
        if let resolved = model.resolvedName, !resolved.isEmpty {
            return true
        }
        return false
    }

    private var subtitleParts: [String] {
        var parts: [String] = []
        if hasResolvedName {
            if let fileName = model.resolvedFileName, !fileName.isEmpty {
                parts.append(fileName)
            }
            if model.isAIRIdentifier || model.rawDisplayName.lowercased() != model.displayName.lowercased() {
                parts.append(model.name)
            }
        } else if model.name != model.rawDisplayName {
            parts.append(model.name)
        }
        return parts
    }

    var body: some View {
        let badgeColor = Theme.color(for: model.category)

        HStack(spacing: 10) {
            Text(model.category.rawValue)
                .scaledFont(size: 10, weight: .semibold)
                .foregroundStyle(badgeColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .frame(minWidth: max(78, 78 * fontScale))
                .background(badgeColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(badgeColor.opacity(0.3), lineWidth: 1))

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(model.displayName)
                        .scaledFont(
                            size: hasResolvedName ? 12.5 : 12,
                            weight: hasResolvedName ? .semibold : .medium,
                            design: hasResolvedName ? .default : .monospaced
                        )
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let version = model.resolvedVersionName, !version.isEmpty,
                       !model.displayName.localizedCaseInsensitiveContains(version) {
                        Text(version)
                            .scaledFont(size: 9.5, weight: .medium)
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                            .lineLimit(1)
                    }

                    if let base = model.resolvedBaseModel, !base.isEmpty {
                        Text(base)
                            .scaledFont(size: 9.5, weight: .medium)
                            .foregroundStyle(Theme.accentBright.opacity(0.9))
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                            .lineLimit(1)
                    }

                    if isResolving {
                        ProgressView()
                            .controlSize(.mini)
                    }
                }

                if !subtitleParts.isEmpty || model.hash != nil {
                    HStack(spacing: 6) {
                        if let firstSub = subtitleParts.first {
                            Text(firstSub)
                                .scaledFont(size: 10, design: .monospaced)
                                .foregroundStyle(Theme.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        if let hash = model.hash, !hash.isEmpty {
                            Text("#\(hash)")
                                .scaledFont(size: 10, design: .monospaced)
                                .foregroundStyle(Theme.sky.opacity(0.85))
                        }
                    }
                }
            }

            Spacer(minLength: 6)

            if let weight = model.weightDescription {
                Text(weight)
                    .scaledFont(size: 11, weight: .semibold, design: .monospaced)
                    .foregroundStyle(Theme.amber)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Theme.amber.opacity(0.14), in: Capsule())
            }

            // Direct Civitai model link (or search fallback)
            Button {
                openCivitai(for: model)
            } label: {
                Image(systemName: "arrow.up.right.square")
                    .scaledFont(size: 11.5)
                    .foregroundStyle(model.directCivitaiURL != nil ? Theme.sky : Theme.textMuted)
                    .frame(width: 24, height: 24)
                    .background(
                        model.directCivitaiURL != nil ? Theme.sky.opacity(0.12) : Theme.surface,
                        in: RoundedRectangle(cornerRadius: 6)
                    )
            }
            .buttonStyle(.plain)
            .help(
                model.directCivitaiURL != nil
                    ? "Open “\(model.displayName)” on Civitai"
                    : "Search “\(model.displayName)” on Civitai"
            )

            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .scaledFont(size: 11, weight: .semibold)
                .foregroundStyle(copied ? Theme.emerald : (isHovering ? Theme.textPrimary : Theme.textMuted))
                .frame(width: 22)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            (copied ? Theme.emerald.opacity(0.12) : (isHovering ? Theme.surfaceHover : Theme.surfaceElevated)),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(copied ? Theme.emerald.opacity(0.4) : Theme.border, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture {
            appState.copy(model.displayName, label: model.displayName)
            withAnimation(.spring(response: 0.2, dampingFraction: 0.75)) { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                withAnimation(.easeOut(duration: 0.2)) { copied = false }
            }
        }
        .contextMenu {
            Button("Copy Model Name") {
                appState.copy(model.displayName, label: model.displayName)
            }
            if let fileName = model.resolvedFileName, !fileName.isEmpty {
                Button("Copy Exact Filename") {
                    appState.copy(fileName, label: fileName)
                }
            }
            if model.name != model.displayName {
                Button("Copy Raw Identifier") {
                    appState.copy(model.name, label: "Identifier")
                }
            }
            if let url = model.directCivitaiURL {
                Divider()
                Button("Copy Civitai URL") {
                    appState.copy(url.absoluteString, label: "Civitai URL")
                }
                Button("Open on Civitai") {
                    NSWorkspace.shared.open(url)
                }
            } else {
                Divider()
                Button("Search on Civitai") {
                    openCivitai(for: model)
                }
            }
        }
        .help("Click to copy model name · Right-click for more options")
    }

    private func openCivitai(for model: ModelReference) {
        if let direct = model.directCivitaiURL {
            NSWorkspace.shared.open(direct)
            return
        }
        let baseName = URL(fileURLWithPath: model.displayName).deletingPathExtension().lastPathComponent
        let query = (model.hash?.isEmpty == false ? model.hash! : baseName)
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://civitai.com/models?query=\(encoded)") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}

// MARK: - Click-to-Copy Parameter Chip

private struct ParameterChipView: View {
    let param: MetadataParameter
    let appState: AppState

    @State private var isHovering = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(param.key.uppercased())
                    .scaledFont(size: 9.5, weight: .semibold)
                    .tracking(0.6)
                    .foregroundStyle(copied ? Theme.emerald : Theme.textMuted)
                Spacer()
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .scaledFont(size: 9.5, weight: .semibold)
                    .foregroundStyle(copied ? Theme.emerald : Theme.textMuted)
                    .opacity(copied || isHovering ? 1 : 0)
            }

            Text(param.value)
                .scaledFont(size: 12.5, weight: .medium, design: param.isMonospace ? .monospaced : .default)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            (copied ? Theme.emerald.opacity(0.12) : (isHovering ? Theme.surfaceHover : Theme.surfaceElevated)),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(copied ? Theme.emerald.opacity(0.45) : Theme.border, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture {
            appState.copy(param.value, label: param.key)
            withAnimation(.spring(response: 0.2, dampingFraction: 0.75)) { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                withAnimation(.easeOut(duration: 0.2)) { copied = false }
            }
        }
        .help("Click to copy \(param.key): \(param.value)")
    }
}
