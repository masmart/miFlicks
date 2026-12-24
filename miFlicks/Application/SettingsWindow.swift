import AppKit
import SwiftUI

private struct SettingsKey: EnvironmentKey {
    static let defaultValue = AppSettings()
}

extension EnvironmentValues {
    var settings: AppSettings {
        get { self[SettingsKey.self] }
        set { self[SettingsKey.self] = newValue }
    }
}

enum FolderPanel {
    @MainActor
    static func choose(_ message: String) -> FolderBookmark? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do { return try FolderBookmark(url) } catch {
            NSAlert(error: error).runModal()
            return nil
        }
    }
}

struct SettingsWindow: View {
    enum Tab: String, CaseIterable { case general, presets, watch, rules, advanced }

    let workspace: Workspace
    @State private var tab: Tab

    init(workspace: Workspace, tab: Tab = .general) {
        self.workspace = workspace
        _tab = State(initialValue: tab)
    }

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings(settings: workspace.settings, connection: workspace.connection)
                .tabItem { Label("General", systemImage: "gearshape") }.tag(Tab.general)
            PresetSettings(settings: workspace.settings)
                .tabItem { Label("Presets", systemImage: "film") }.tag(Tab.presets)
            WatchFolderSettings(settings: workspace.settings)
                .tabItem { Label("Watch Folder", systemImage: "folder.badge.gearshape") }.tag(Tab.watch)
            RuleSettings(settings: workspace.settings)
                .tabItem { Label("Rules", systemImage: "arrow.triangle.branch") }.tag(Tab.rules)
            AdvancedSettings(workspace: workspace)
                .tabItem { Label("Advanced", systemImage: "wrench.and.screwdriver") }.tag(Tab.advanced)
        }
        .frame(width: 640)
        .task { await workspace.connection.restore() }
    }
}

/// The add and remove bar under each list.
struct ListBar<Extra: View>: View {
    let add: () -> Void
    let remove: () -> Void
    let canRemove: Bool
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        HStack(spacing: 4) {
            Button(action: add) { Image(systemName: "plus").frame(width: 22, height: 20) }
                .help("Add").accessibilityLabel("Add")
            Button(action: remove) { Image(systemName: "minus").frame(width: 22, height: 20) }
                .help("Remove").accessibilityLabel("Remove").disabled(!canRemove)
            extra()
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 6).frame(height: 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Divider() }
    }
}

struct ListFrame: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
    }
}

private struct GeneralSettings: View {
    private enum Destination: Hashable { case library, folder, choose }
    private static let countries = ["AU", "AT", "BR", "CA", "DK", "FI", "FR", "DE", "GR", "HU", "IN", "IE", "IT", "JP",
                                    "MX", "NL", "NZ", "NO", "PL", "PT", "RU", "ZA", "KR", "ES", "SE", "TR", "GB", "US"]
        .map { (code: $0, name: Locale(identifier: "en").localizedString(forRegionCode: $0) ?? $0) }
        .sorted { $0.name < $1.name }

    @Bindable var settings: AppSettings
    let connection: CatalogConnection
    @State private var message: String?

    private var destination: Binding<Destination> {
        Binding(get: { settings.values.folder == nil ? .library : .folder }, set: { value in
            switch value {
            case .library: settings.values.folder = nil
            case .folder: break
            case .choose:
                if let folder = FolderPanel.choose("Save exported videos in this folder.") { settings.values.folder = folder }
            }
        })
    }

    private func preference<T>(_ key: WritableKeyPath<CatalogPreferences, T>) -> Binding<T> {
        Binding(get: { connection.catalog.preferences[keyPath: key] }, set: { value in
            var updated = connection.catalog.preferences
            updated[keyPath: key] = value
            Task { @MainActor in
                do {
                    try await connection.save(keys: connection.credentials, preferences: updated)
                    message = nil
                } catch { message = error.localizedDescription }
            }
        })
    }

    var body: some View {
        Form {
            Picker("Preset:", selection: $settings.values.preset) {
                ForEach(VideoPreset.listed) { Label($0.rawValue, systemImage: $0.symbol).tag($0.rawValue) }
                if !settings.customChoices.isEmpty {
                    Divider()
                    ForEach(settings.customChoices) { Label($0.title, systemImage: $0.symbol).tag($0.id) }
                }
            }
            .frame(maxWidth: 420)
            Toggle("Optimize for Streaming", isOn: $settings.values.optimize)
                .padding(.bottom, 12)

            Picker("Destination:", selection: destination) {
                Text("miFlicks Folder").tag(Destination.library)
                if let folder = settings.values.folder { Text(folder.name).tag(Destination.folder) }
                Divider()
                Text("Choose…").tag(Destination.choose)
            }
            .frame(maxWidth: 340)
            .disabled(settings.values.sendToTV)
            .help(settings.values.folder?.path ?? "~/Movies/miFlicks")
            Toggle("Add to TV app", isOn: $settings.values.sendToTV)
            Toggle("Delete Source Files", isOn: $settings.values.deleteSource)
                .help("Move each original to Trash after its new M4V is saved and verified.")
                .padding(.bottom, 12)

            Group {
                Picker("Database for TV Shows:", selection: preference(\.preferTVDB)) {
                    Text("TheMovieDB").tag(false)
                    Text("TheTVDB").tag(true)
                }
                .frame(maxWidth: 340)
                .disabled(connection.credentials.tvdbKey.isEmpty || connection.credentials.tmdbToken.isEmpty)
                .help("Switching needs both keys under Advanced → Metadata Services.")
                .padding(.bottom, 12)
                Picker("Metadata Language:", selection: preference(\.language)) { LanguageOptions() }
                    .frame(maxWidth: 340)
                    .padding(.bottom, 12)
                Picker("Content Ratings:", selection: preference(\.country)) {
                    ForEach(Self.countries, id: \.code) { Text($0.name).tag($0.code) }
                }
                .frame(maxWidth: 340)
                .help("Ratings come from TheMovieDB. United States ratings are used if a title has none for this country.")
            }
            .disabled(!connection.loaded)
            Text(message ?? connection.errorMessage ?? "Note: These settings apply to videos you add from now on. Most can also be changed using rules.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
        .formStyle(.columns)
        .padding(.horizontal, 40).padding(.vertical, 22)
    }
}

private struct PresetSettings: View {
    @Bindable var settings: AppSettings
    @State private var selection: String? = VideoPreset.metadata.rawValue

    private var custom: Binding<CustomPreset>? {
        guard let index = settings.values.presets.firstIndex(where: { PresetChoice.custom($0).id == selection }) else { return nil }
        let id = settings.values.presets[index].id
        let last = settings.values.presets[index]
        // Look the preset up again. Its position changes when another one is removed.
        return Binding(get: { settings.values.presets.first { $0.id == id } ?? last }, set: { value in
            guard let index = settings.values.presets.firstIndex(where: { $0.id == id }) else { return }
            settings.values.presets[index] = value
        })
    }

    private var shown: CustomPreset {
        selection.flatMap { VideoPreset(rawValue: $0) }?.template ?? CustomPreset(name: "")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 0) {
                ScrollViewReader { reader in
                    List(selection: $selection) {
                        Section("Built-in") {
                            ForEach(VideoPreset.listed) { Text($0.rawValue).lineLimit(1).tag($0.rawValue) }
                        }
                        if !settings.values.presets.isEmpty {
                            Section("Custom") {
                                ForEach(settings.customChoices) { Text($0.title).lineLimit(1).tag($0.id) }
                            }
                        }
                    }
                    .alternatingRowBackgrounds()
                        // A new preset is added at the end, below the visible rows.
                        .onChange(of: settings.values.presets.count) { _, _ in
                            if let selection { DispatchQueue.main.async { reader.scrollTo(selection) } }
                        }
                }
                ListBar(add: add, remove: remove, canRemove: custom != nil) { EmptyView() }
            }
            .frame(width: 215)
            .modifier(ListFrame())
            if let custom {
                PresetForm(preset: custom)
            } else {
                PresetForm(preset: .constant(shown)).disabled(true)
            }
        }
        .padding(20)
        .frame(height: 400)
    }

    private func add() {
        // Start from the selected preset, which is easier than an empty one.
        var copy = custom?.wrappedValue ?? shown
        copy.id = UUID()
        copy.name = (copy.name.nonempty ?? "Preset") + " Copy"
        settings.values.presets.append(copy)
        selection = PresetChoice.custom(copy).id
    }

    private func remove() {
        guard let id = custom?.wrappedValue.id else { return }
        settings.removePreset(id)
        selection = VideoPreset.metadata.rawValue
    }
}

private struct PresetForm: View {
    @Binding var preset: CustomPreset

    var body: some View {
        Form {
            TextField("Name:", text: $preset.name)
            TextField("Description:", text: $preset.details)
            Divider().padding(.vertical, 8)
            Picker("Video resolution:", selection: $preset.heightLimit) {
                Text(CustomPreset.resolution(nil)).tag(Int?.none)
                ForEach(CustomPreset.heights, id: \.self) { Text(CustomPreset.resolution($0)).tag(Int?.some($0)) }
            }
            Picker("Codec:", selection: $preset.codec) {
                ForEach(CustomPreset.Codec.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Slider(value: $preset.quality, in: 0...1) { Text("Quality:") }
                .help("Higher quality makes larger files and takes longer.")
            Toggle("Allow Passthrough", isOn: $preset.passthrough)
                .help("Copy video that already fits this preset instead of converting it.")
            Divider().padding(.vertical, 8)
            Picker("Audio bitrate:", selection: $preset.audioBitrate) {
                ForEach(CustomPreset.bitrates, id: \.self) { Text(String($0)).tag($0) }
            }
            Toggle("Allow Surround Audio", isOn: $preset.surround)
                .help("When off, surround tracks are mixed down to stereo.")
        }
        .formStyle(.columns)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct WatchFolderSettings: View {
    @Bindable var settings: AppSettings
    @State private var selection: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Folders to watch for new Video files:")
            VStack(spacing: 0) {
                Table(settings.values.watchFolders, selection: $selection) {
                    TableColumn("Start") { entry in
                        Toggle("Start", isOn: start(entry.id)).labelsHidden()
                            .help("Encode new videos from this folder automatically.")
                    }
                    .width(46)
                    TableColumn("Folder") { entry in
                        Text(entry.folder.path).lineLimit(1).truncationMode(.middle).help(entry.folder.path)
                    }
                }
                .alternatingRowBackgrounds()
                ListBar(add: add, remove: remove, canRemove: selection != nil) { EmptyView() }
            }
            .modifier(ListFrame())
            Text("New videos are added while miFlicks is open, even if its window is closed. Videos already in a folder are skipped. You can use rules to customize handling of video files in watch folders.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(height: 400)
    }

    private func start(_ id: UUID) -> Binding<Bool> {
        Binding(get: { settings.values.watchFolders.first { $0.id == id }?.start ?? false }, set: { value in
            guard let index = settings.values.watchFolders.firstIndex(where: { $0.id == id }) else { return }
            settings.values.watchFolders[index].start = value
        })
    }

    private func add() {
        guard let folder = FolderPanel.choose("Watch this folder and its subfolders for new videos."),
              !settings.values.watchFolders.contains(where: { $0.folder.path == folder.path }) else { return }
        let entry = WatchFolder(folder: folder)
        settings.values.watchFolders.append(entry)
        selection = entry.id
    }

    private func remove() {
        guard let selection else { return }
        settings.values.watchFolders.removeAll { $0.id == selection }
        settings.history[selection.uuidString] = nil
        self.selection = nil
    }
}

private struct AdvancedSettings: View {
    let workspace: Workspace
    @State private var services = false
    @State private var confirmReset = false
    @State private var message: String?

    var body: some View {
        Form {
            LabeledContent("Metadata Services:") { Button("Keys and Lookup…") { services = true } }
                .padding(.bottom, 12)
            LabeledContent("Logs:") {
                VStack(alignment: .leading, spacing: 8) {
                    Button("Export miFlicks Logs…") { export(.app) }
                    Button("Export Watch Folder Logs…") { export(.watch) }
                }
            }
            .padding(.bottom, 12)
            LabeledContent("Cache:") {
                Button("Clear Cache") { clearCache() }.disabled(workspace.isEncoding)
                    .help("Remove downloaded artwork and temporary files.")
            }
            .padding(.bottom, 12)
            LabeledContent("Sandbox:") {
                Button("Reset stored Sandbox Permissions") { confirmReset = true }.disabled(workspace.isEncoding)
                    .confirmationDialog("Reset stored folder permissions?", isPresented: $confirmReset) {
                        Button("Reset", role: .destructive) {
                            workspace.settings.resetFolders()
                            message = "Watch folders and the custom destination were removed."
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This removes all watch folders and sets the destination to the miFlicks folder. Your files stay in place.")
                    }
            }
            Text(message ?? " ").font(.callout).foregroundStyle(.secondary).padding(.top, 6)
        }
        .formStyle(.columns)
        .padding(.horizontal, 40).padding(.vertical, 22)
        .sheet(isPresented: $services) { MetadataSettings(connection: workspace.connection) }
    }

    private func export(_ log: ActivityLog) {
        do { try log.export() } catch { message = error.localizedDescription }
    }

    private func clearCache() {
        URLCache.shared.removeAllCachedResponses()
        let manager = FileManager.default
        let folder = manager.temporaryDirectory
        for name in (try? manager.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix("miFlicks-") {
            try? manager.removeItem(at: folder.appendingPathComponent(name))
        }
        message = "Cache cleared."
    }
}
