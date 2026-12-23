import AppKit
import SwiftUI

struct QueueView: View {
    @Bindable var workspace: Workspace
    @State private var showQueue = false
    @State private var isTargeted = false
    @Environment(\.controlActiveState) private var windowState

    var body: some View {
        VStack(spacing: 0) {
            header.opacity(windowState == .inactive ? 0.55 : 1)
            board
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: 12) {
            // Reserve the native title bar buttons, including their macOS 26 padding.
            Color.clear.frame(width: 84).allowsHitTesting(false)
            Button { showQueue.toggle() } label: {
                Text("Queue").font(.system(size: 13))
                    .frame(width: 65, height: 36)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .modifier(ToolbarChrome())
            .popover(isPresented: $showQueue, arrowEdge: .bottom) {
                QueuePopover(workspace: workspace, isPresented: $showQueue)
            }
            Text("miFlicks").font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.black.opacity(0.7)).lineLimit(1)
            Spacer(minLength: 0)
            if !workspace.inspectorVisible {
                InspectorToggle(workspace: workspace).padding(.trailing, 8)
            }
        }
        .frame(height: Layout.toolbar)
        .background(WindowDragArea())
    }

    private var board: some View {
        ScrollViewReader { reader in
            GeometryReader { area in
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 246, maximum: 246), spacing: 20)],
                        alignment: .leading, spacing: 26
                    ) {
                        ForEach(workspace.items) { item in
                            QueueTile(item: item, selected: workspace.selection == item.id,
                                      active: workspace.currentID == item.id, progress: workspace.progress,
                                      stopping: workspace.stopping) {
                                workspace.select(item.id)
                            }
                            .id(item.id)
                        }
                    }
                    .padding(.horizontal, 15)
                    .padding(.top, 15)
                    .padding(.bottom, 24)
                    .frame(minWidth: area.size.width, minHeight: area.size.height, alignment: .topLeading)
                    .background(Color(white: 0.137).onTapGesture { workspace.select(nil) })
                }
                .background(Color(white: 0.137))
                .onChange(of: workspace.selection) { _, id in
                    if let id { withAnimation(.easeOut(duration: 0.18)) { reader.scrollTo(id) } }
                }
                .onChange(of: workspace.currentID) { _, id in
                    if let id { reader.scrollTo(id) }
                }
            }
        }
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(6).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            workspace.accept(urls)
        } isTargeted: { hovering in
            isTargeted = hovering && !workspace.isEncoding
        }
    }

    private var footer: some View {
        HStack(spacing: 0) {
            Menu {
                Button("Add Files…") { workspace.chooseFiles() }
                Divider()
                Button("Add TV Sample") { workspace.stage([.episode]) }
            } label: {
                Image(systemName: "plus").frame(width: 40, height: 30)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .frame(width: 40)
            .accessibilityLabel("Add to queue").help("Add videos, folders or a sample")
            .disabled(workspace.isEncoding)
            IconButton("minus", "Remove from queue") { workspace.removeSelection() }
                .disabled(!workspace.canRemove)
            Spacer(minLength: 8)
            if workspace.isEncoding {
                Text(workspace.stopping ? "Stopping…" : "M4V · \(workspace.position)/\(workspace.batchCount)")
                    .font(.caption).monospacedDigit().lineLimit(1)
                    .foregroundStyle(.secondary).padding(.trailing, 8)
                Spacer(minLength: 0)
            } else if !workspace.items.isEmpty && workspace.items.allSatisfy({ $0.sourceURL == nil }) {
                Text("Add a video to encode").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).padding(.trailing, 10)
            }
            Button { workspace.toggleEncoding() } label: {
                Text(workspace.isEncoding ? "Stop" : "Start")
                    .font(.system(size: 13))
                    .frame(width: 100, height: 24)
                    .background(.black.opacity(0.075), in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!workspace.canToggle)
            .opacity(workspace.canToggle ? 1 : 0.53)
            .help(workspace.isEncoding ? "Stop encoding and remove the unfinished output" : "Encode pending videos as M4V")
        }
        .padding(.leading, 8).padding(.trailing, 12)
        .frame(height: Layout.footer)
    }
}

private struct QueueTile: View {
    let item: QueueItem
    let selected: Bool
    let active: Bool
    let progress: Double?
    let stopping: Bool
    let select: () -> Void
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 5) {
            tile
            exportStatus
        }
    }

    private var tile: some View {
        Button(action: select) {
            VStack(spacing: 0) {
                cover
                    .overlay(alignment: .bottom) {
                        if active {
                            EncodingOverlay(progress: progress, stopping: stopping)
                                .allowsHitTesting(false)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .padding(5)
                    .background(.white.opacity(selected ? 0.32 : hovered ? 0.12 : 0),
                                in: RoundedRectangle(cornerRadius: 9))
                    .frame(width: 246, height: 187)
                Text(item.queueTitle)
                    .font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                    .frame(width: 236, height: 15).padding(.top, 4)
                Text(item.metadata.year)
                    .font(.system(size: 10)).frame(height: 13).padding(.top, 3)
            }
            .foregroundStyle(.white.opacity(0.59))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .allowsHitTesting(!item.loading)
        .help(item.original.sourceName)
        .accessibilityLabel(item.queueTitle + " " + item.metadata.year)
        .accessibilityValue(active ? (stopping ? "Stopping" : progress?.formatted(.percent) ?? "Encoding") : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var exportStatus: some View {
        Group {
            switch item.exportState {
            case .pending:
                EmptyView()
            case .encoding:
                EmptyView()
            case .cancelled:
                Label("Stopped", systemImage: "stop.circle")
            case .failed(let reason):
                Label("Failed · " + reason, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).help(reason)
                    .contextMenu {
                        Button("Copy Error") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(reason, forType: .string)
                        }
                    }
            case .completed(let result):
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([result.url])
                } label: {
                    Label(result.url.lastPathComponent,
                          systemImage: result.warnings.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle")
                }
                .buttonStyle(.plain)
                .help((["Show in Finder", result.url.path]
                       + (result.addedToTV ? ["Added to TV library"] : [])
                       + (result.sourceTrashed ? ["Original moved to Trash"] : [])
                       + result.warnings).joined(separator: "\n"))
                .accessibilityHint("Show in Finder")
            }
        }
        .lineLimit(1).truncationMode(.middle).font(.caption)
        .foregroundStyle(.white.opacity(0.85)).frame(maxWidth: 232)
    }

    // Apply the highlight to the image's fitted bounds, not to the full grid cell.
    @ViewBuilder private var cover: some View {
        if item.loading && !item.original.isFile {
            Color.black.frame(width: Layout.thumbnail.width, height: 100)
                .overlay(alignment: .topTrailing) {
                    ProgressView().controlSize(.large).colorScheme(.dark).padding(10)
                }
        } else if case let .remote(url) = item.metadata.artwork {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().interpolation(.high).scaledToFit()
                case .empty:
                    placeholder.overlay { ProgressView().controlSize(.small) }
                default:
                    placeholder.help("Couldn’t load the cover. Choose another image in Metadata.")
                }
            }
            .id(url)
        } else if item.metadata.artwork == .none {
            placeholder.overlay(alignment: .topTrailing) {
                if item.loading || item.identifying {
                    ProgressView().controlSize(.small).padding(8)
                }
            }
        } else {
            ArtworkView(artwork: item.metadata.artwork)
                .frame(width: Layout.thumbnail.width, height: Layout.thumbnail.height)
        }
    }

    private var placeholder: some View {
        Color(white: 0.57)
            .frame(width: 118, height: 177)
            .overlay {
                Image(systemName: "film")
                    .font(.system(size: 54, weight: .medium))
                    .foregroundStyle(.black.opacity(0.26))
                    .accessibilityHidden(true)
            }
    }
}

private struct EncodingOverlay: View {
    let progress: Double?
    let stopping: Bool

    var body: some View {
        HStack(spacing: 7) {
            if let progress, !stopping {
                ProgressView(value: progress).progressViewStyle(.linear)
                    .tint(.white).controlSize(.small)
                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit().fixedSize()
            } else {
                ProgressView().controlSize(.small)
                Text(stopping ? "Stopping…" : "Encoding…")
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.white).colorScheme(.dark)
        .padding(.horizontal, 9).padding(.bottom, 8)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .bottom)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.82)],
                                   startPoint: .top, endPoint: .bottom))
    }
}

struct ArtworkView: View {
    let artwork: Metadata.Artwork
    private static let images: [String: NSImage] = {
        var images: [String: NSImage] = [:]
        for name in Set(Metadata.Artwork.samples.compactMap(\.imageName)) {
            if let url = Bundle.main.url(forResource: name, withExtension: "jpg") {
                images[name] = NSImage(contentsOf: url)
            }
        }
        return images
    }()

    // Alternate framings of the supplied stills, shared by every preview size.
    private var framing: (zoom: CGFloat, anchor: UnitPoint) {
        switch artwork {
        case .portrait: return (1.55, .topLeading)
        case .cockpit: return (1.65, .leading)
        case .track: return (1.5, .bottomLeading)
        case .closeup: return (1.75, .topTrailing)
        default: return (1, .center)
        }
    }

    var body: some View {
        if case let .remote(url) = artwork {
            AsyncImage(url: url) { phase in
                switch phase {
                case .empty:
                    ProgressView().controlSize(.small)
                case .success(let image):
                    image.resizable().interpolation(.high).scaledToFit()
                case .failure:
                    Image(systemName: "photo.badge.exclamationmark")
                        .foregroundStyle(.secondary)
                        .help("Couldn’t load this image. Reopen the gallery to retry.")
                @unknown default:
                    placeholder
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel("Artwork")
        } else if let name = artwork.imageName, let image = Self.images[name] {
            Image(nsImage: image).resizable().interpolation(.high)
                .scaleEffect(framing.zoom, anchor: framing.anchor)
                .clipped()
                .accessibilityLabel(artwork.rawValue)
        } else if artwork == .tv {
            ZStack {
                LinearGradient(colors: [Color(red: 0.04, green: 0.08, blue: 0.2),
                                         Color(red: 0.21, green: 0.43, blue: 0.54)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 6) {
                    Image(systemName: "moon.stars").font(.title2)
                    Text("THE NIGHT SHIFT").font(.caption2.weight(.semibold)).tracking(1.3).lineLimit(1)
                }
                .foregroundStyle(.white)
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            Color(white: 0.08)
            Image(systemName: "film").font(.title2).foregroundStyle(.white.opacity(0.42))
        }
    }
}

private struct QueuePopover: View {
    @Bindable var workspace: Workspace
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Queue").font(.headline)
                Spacer()
                Text("\(workspace.items.count)").foregroundStyle(.secondary).monospacedDigit()
            }
            if workspace.items.isEmpty {
                Text("No videos in queue").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 16)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(workspace.items) { item in
                            Button {
                                workspace.select(item.id)
                                isPresented = false
                            } label: {
                                HStack(spacing: 8) {
                                    ArtworkView(artwork: item.metadata.artwork)
                                        .frame(width: 52, height: 30)
                                        .clipped().clipShape(RoundedRectangle(cornerRadius: 3))
                                    Text(item.displayName).lineLimit(1)
                                    Spacer()
                                    if item.id == workspace.currentID, let progress = workspace.progress {
                                        Text(progress, format: .percent.precision(.fractionLength(0)))
                                            .font(.caption).monospacedDigit()
                                    } else if item.loading || item.identifying || item.id == workspace.currentID {
                                        ProgressView().controlSize(.small)
                                    } else if item.id == workspace.selection {
                                        Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                    }
                                }
                                .padding(3).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).disabled(item.loading)
                        }
                    }
                }
                .frame(height: min(220, CGFloat(workspace.items.count) * 40))
            }
            Divider()
            HStack {
                Spacer()
                Button("Clear Queue") {
                    workspace.clear()
                    isPresented = false
                }
                .disabled(workspace.items.isEmpty)
            }
            .disabled(workspace.isEncoding)
        }
        .padding(14).frame(width: 270)
    }
}
