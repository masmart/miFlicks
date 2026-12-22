import AppKit
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

extension CatalogCredentials {
    static func openProfile(_ data: Data, code: String) throws -> CatalogCredentials {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard data.count <= 8192, let key = Data(base64Encoded: trimmed), key.count == 16 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let box = try AES.GCM.SealedBox(combined: data)
        let clear = try AES.GCM.open(box, using: SymmetricKey(data: key))
        let credentials = try JSONDecoder().decode(CatalogCredentials.self, from: clear)
        guard !credentials.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return credentials
    }
}

private struct CatalogKey: EnvironmentKey {
    static let defaultValue = Catalog()
}

extension EnvironmentValues {
    var catalog: Catalog {
        get { self[CatalogKey.self] }
        set { self[CatalogKey.self] = newValue }
    }
}

struct MetadataSettings: View {
    let connection: CatalogConnection
    @State private var keys = CatalogCredentials()
    @State private var preferences = CatalogPreferences()
    @State private var message: String?
    @State private var busy = false
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    private var cleaned: CatalogCredentials {
        var value = keys
        value.tmdbToken = keys.tmdbToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.tmdbToken.lowercased().hasPrefix("bearer ") { value.tmdbToken.removeFirst(7) }
        value.tvdbKey = keys.tvdbKey.trimmingCharacters(in: .whitespacesAndNewlines)
        value.tvdbPIN = value.tvdbKey.isEmpty ? "" : keys.tvdbPIN.trimmingCharacters(in: .whitespacesAndNewlines)
        return value
    }

    var body: some View {
        VStack(spacing: 0) {
            if let error = connection.errorMessage {
                Text(error).foregroundStyle(.red).padding()
                Button("Try Again") { Task { await load() } }
            } else if !connection.loaded {
                ProgressView().frame(maxHeight: .infinity)
            } else {
                Form {
                    Section {
                        SecureField("API Read Access Token", text: $keys.tmdbToken, prompt: Text("Bearer token"))
                        Link("Get a TMDB token", destination: URL(string: "https://www.themoviedb.org/settings/api")!)
                    } header: {
                        Text("TMDB · Movies and TV shows")
                    } footer: {
                        Text("One TMDB token covers movies, shows, episodes, credits and artwork.")
                    }
                    Section("TheTVDB · Optional TV provider") {
                        SecureField("v4 API key", text: $keys.tvdbKey)
                        SecureField("Subscriber PIN", text: $keys.tvdbPIN, prompt: Text("If required by your key"))
                            .disabled(keys.tvdbKey.isEmpty)
                        Link("TheTVDB API access", destination: URL(string: "https://thetvdb.com/api-information")!)
                    }
                    Section {
                        if cleaned.isEmpty {
                            Toggle("Search Apple TV titles without a key (US store)", isOn: $preferences.useApple)
                            Text(preferences.useApple ? "English titles and episode names. Connect TMDB for artwork and additional languages." : "Offline demo using local samples.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !cleaned.tvdbKey.isEmpty && !cleaned.tmdbToken.isEmpty {
                            Picker("TV provider", selection: $preferences.preferTVDB) {
                                Text("TMDB").tag(false)
                                Text("TheTVDB").tag(true)
                            }
                        }
                        Picker("Metadata language", selection: $preferences.language) {
                            ForEach(CatalogLanguage.allCases, id: \.self) { language in
                                Text(language.rawValue).tag(language)
                            }
                        }
                        .disabled(cleaned.isEmpty && preferences.useApple)
                        Toggle("Identify videos when added", isOn: $preferences.automatic)
                            .disabled(cleaned.isEmpty && !preferences.useApple)
                    } header: {
                        Text("Search")
                    } footer: {
                        Text("Automatic lookup sends a cleaned title and episode information to the selected service. Your video and folder path stay on your Mac. Credentials are stored in Keychain.")
                    }
                    Section("Credits") {
                        HStack(spacing: 12) {
                            Link(destination: MetadataSource.tmdb.website) {
                                Image("TMDBLogo").resizable().scaledToFit().frame(width: 90)
                                    .accessibilityLabel("TMDB")
                            }
                            Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
                                .font(.caption).fixedSize(horizontal: false, vertical: true)
                        }
                        Link("TV metadata provided by TheTVDB", destination: MetadataSource.tvdb.website)
                    }
                }
                .formStyle(.grouped)
                .disabled(busy)
                Divider()
                HStack(spacing: 12) {
                    Button("Import Keys…") { importKeys() }
                    Button("Test Connection") { run(test: true) }.disabled(cleaned.isEmpty && !preferences.useApple)
                    if busy { ProgressView().controlSize(.small) }
                    if let message {
                        Text(message).font(.caption).foregroundStyle(failed ? Color.red : Color.secondary)
                            .lineLimit(3)
                    }
                    Spacer(minLength: 0)
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Save") { run(test: false) }.keyboardShortcut(.defaultAction)
                }
                .disabled(busy).padding(16)
            }
        }
        .frame(width: 550, height: 610)
        .task { await load() }
        .onChange(of: keys) { _, _ in message = nil }
    }

    @MainActor private func load() async {
        await connection.restore()
        keys = connection.credentials
        preferences = connection.catalog.preferences
        message = nil
    }

    @MainActor private func importKeys() {
        let panel = NSOpenPanel()
        panel.title = "Import Keys"
        panel.message = "Select the .miflickskeys file and enter its unlock code. Click Save in Settings to store the keys in Keychain."
        panel.allowedContentTypes = [UTType(filenameExtension: "miflickskeys") ?? .data]
        panel.prompt = "Unlock"
        let code = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        code.placeholderString = "Unlock code"
        panel.accessoryView = code
        panel.isAccessoryViewDisclosed = true
        defer { code.stringValue = "" }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let data = try file.read(upToCount: 8193) ?? Data()
            keys = try CatalogCredentials.openProfile(data, code: code.stringValue)
            message = nil
        } catch {
            failed = true
            message = "Check the file and unlock code."
        }
    }

    private func run(test: Bool) {
        busy = true
        message = nil
        let value = cleaned
        var options = preferences
        if !connection.credentials.isEmpty && value.isEmpty { options.automatic = false }
        Task { @MainActor in
            defer { busy = false }
            do {
                if test {
                    try await Catalog(credentials: value, preferences: options).testConnections()
                    failed = false
                    message = "Connected"
                } else {
                    try await connection.save(keys: value, preferences: options)
                    dismiss()
                }
            } catch {
                failed = true
                message = error.localizedDescription
            }
        }
    }
}
