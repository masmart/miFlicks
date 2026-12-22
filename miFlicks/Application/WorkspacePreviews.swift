#if DEBUG
import SwiftUI

struct WorkspacePreviews: PreviewProvider {
    static var previews: some View {
        Group {
            make(Workspace()).previewDisplayName("Empty")
            make(loading).previewDisplayName("Loading")
            ForEach(InspectorTab.allCases) { tab in
                make(Workspace.atLaunch(arguments: ["--sample", "--tab", tab.rawValue]))
                    .previewDisplayName(tab.rawValue)
            }
        }
    }

    private static var loading: Workspace {
        let model = Workspace()
        model.insert([.film], loading: true)
        return model
    }

    private static func make(_ session: Workspace) -> some View {
        WorkspaceView(workspace: session)
            .frame(width: Layout.width, height: Layout.height)
            .preferredColorScheme(.light)
    }
}
#endif
