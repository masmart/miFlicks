import AppKit
import SwiftUI

enum Layout {
    static let width: CGFloat = 960
    static let height: CGFloat = 480
    static let toolbar: CGFloat = 52
    static let footer: CGFloat = 44
    static let inspector: CGFloat = 350
    static let thumbnail = CGSize(width: 236, height: 133)
}

struct WorkspaceView: View {
    @Bindable var workspace: Workspace
    @Environment(\.controlActiveState) private var windowState

    var body: some View {
        HStack(spacing: 0) {
            QueueView(workspace: workspace)
                .background(Color.white)
            if workspace.inspectorVisible {
                VStack(spacing: 0) {
                    InspectorToolbar(workspace: workspace)
                        .opacity(windowState == .inactive ? 0.55 : 1)
                    if let item = workspace.selected {
                        // Size the inspector to the viewport. The full height of its
                        // tracks and chapters must not push Start / Stop off screen.
                        GeometryReader { viewport in
                            InspectorContent(item: item, tab: workspace.inspector)
                                .id(item.id)
                                .frame(width: viewport.size.width, height: viewport.size.height)
                                .disabled(workspace.isEncoding || item.sourceTrashed)
                        }
                    } else {
                        Text("No Video selected")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(width: Layout.inspector)
                .background(InspectorMaterial())
                .overlay(alignment: .leading) { Rectangle().fill(.black.opacity(0.055)).frame(width: 1) }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .frame(minWidth: 660, minHeight: 420)
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.18), value: workspace.inspectorVisible)
        .alert("Add Videos", isPresented: Binding(
            get: { workspace.importMessage != nil },
            set: { if !$0 { workspace.importMessage = nil } }
        )) {
            Button("OK") { workspace.importMessage = nil }
        } message: {
            Text(workspace.importMessage ?? "")
        }
        .alert("M4V Export", isPresented: Binding(
            get: { workspace.encodingMessage != nil },
            set: { if !$0 { workspace.encodingMessage = nil } }
        )) {
            Button("OK") { workspace.encodingMessage = nil }
        } message: {
            Text(workspace.encodingMessage ?? "")
        }
    }
}

private struct InspectorMaterial: View {
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        ZStack {
            if solid {
                Color(white: 0.935)
            } else {
                SidebarBlur()
                LinearGradient(colors: [
                    Color(red: 0.78, green: 0.92, blue: 0.89).opacity(0.35),
                    Color.white.opacity(0.13),
                    Color(red: 0.88, green: 0.88, blue: 0.80).opacity(0.26)
                ], startPoint: .topTrailing, endPoint: .bottomLeading)
            }
        }
    }
}

private struct SidebarBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let effect = NSVisualEffectView()
        effect.material = .sidebar
        effect.blendingMode = .behindWindow
        effect.state = .followsWindowActiveState
        return effect
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// Keep the real macOS traffic lights and window actions. Only empty header space drags.
struct WindowDragArea: NSViewRepresentable {
    final class Surface: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.isOpaque = false
            window.backgroundColor = .clear
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) }
            else { window?.performDrag(with: event) }
        }
    }

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ nsView: Surface, context: Context) {}
}

struct ToolbarChrome: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.black.opacity(0.095), lineWidth: 0.7))
            .shadow(color: .black.opacity(0.045), radius: 2, y: 1)
    }
}

struct InspectorToggle: View {
    @Bindable var workspace: Workspace

    var body: some View {
        Button {
            workspace.inspectorVisible.toggle()
        } label: {
            Image(systemName: "sidebar.right")
                .font(.system(size: 16))
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(ToolbarChrome())
        .help(workspace.inspectorVisible ? "Hide Inspector" : "Show Inspector")
        .accessibilityLabel(workspace.inspectorVisible ? "Hide Inspector" : "Show Inspector")
    }
}

private struct InspectorToolbar: View {
    @Bindable var workspace: Workspace
    @State private var hovered: InspectorTab?

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                ForEach(InspectorTab.allCases) { tab in
                    let selected = workspace.inspector == tab
                    Button {
                        workspace.show(tab)
                    } label: {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 16))
                            .frame(width: 40, height: 28)
                            .background(.black.opacity(selected ? 0.10 : hovered == tab ? 0.05 : 0),
                                        in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(tab.rawValue)
                    .accessibilityLabel(tab.rawValue)
                    .accessibilityIdentifier("tab." + tab.rawValue)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .onHover { inside in hovered = inside ? tab : nil }
                }
            }
            .padding(.horizontal, 4)
            .frame(height: 36)
            .modifier(ToolbarChrome())
            Spacer()
            InspectorToggle(workspace: workspace)
        }
        .padding(.horizontal, 8)
        .frame(height: Layout.toolbar)
        .background(WindowDragArea())
    }
}
