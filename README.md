# miFlicks

A native SwiftUI and AppKit prototype of a macOS video queue. The workspace opens empty. The bundled film and TV examples let you review the interface without importing a video or configuring an account.

## Run on a Mac

1. Open `miFlicks.xcodeproj` in Xcode 16 or newer on macOS 14 or newer.
2. Select the **miFlicks** scheme and **My Mac**.
3. Press **⌘R**. Use **⇧⌘O** to add the F1 sample, or choose **+ → Add TV Sample**.
4. Use **⌘1** through **⌘4** to switch inspector tabs. Use **⌥⌘I** to hide or show the inspector.

No packages, API keys, team selection or media tools are required for local development. The interface uses system glass on macOS 26 when compiled with the corresponding SDK, with a material fallback on earlier systems.

## Review the UI

| Area | How to preview |
| --- | --- |
| Queue | Start with the empty grid, add a sample, watch the brief loading state, click a tile or click the background to deselect. Open **Queue** for the list. |
| Settings | Edit the preset, destination and filename. Try the TV option and open Details. |
| Metadata | Change the title, ratings and cast. Scroll to Sorting and Advanced. |
| Name and Show | Click the magnifier. Edit the highlighted query or choose a preferred language to move matching titles to the top. The blue bars are sample match scores. Use ↑ / ↓ to select a result and **Return** or **OK** to apply it. **Esc** or clicking outside cancels. |
| Artwork | Click the thumbnail or its magnifier. Scroll the three-column gallery and click a still to update the inspector and queue together. Two thumbnails briefly display a simulated loading state. |
| Chapters | Select a row, edit times or names, add or remove a chapter, then try renumbering. The first start time stays fixed. |
| Tracks | Scroll through video, stereo, surround and subtitle sections. Inspect the language, fallback, encoding and forced-track controls. |
| Start | Preview the progress animation and press Stop to cancel. |

**⌘O** or a Finder drop adds a placeholder named after each selected video. These rows have no scanned metadata. Edits live only for the current session. Removing a queue item only removes its in-memory state. The delete-source and TV checkboxes have no side effects.

This milestone excludes video parsing, online lookups, encoding, file writes, source deletion and TV integration. The F1 gallery uses five thumbnails from the supplied references and alternate framings of those stills for private UI review. The TV sample uses SF Symbols. All matches and scores are local demo data.

## Development

- `miFlicks/Application` contains the scene, menu commands, preview setup and two-column layout.
- `miFlicks/Models` owns the queue state, selection and independent drafts.
- `miFlicks/Queue` renders the grid, queue popover and footer.
- `miFlicks/Inspector` contains the four panels and shared form controls.
- `Tests` covers queue transitions, independent edits, track relationships, title searches, artwork resources and layout checks.

Run **⌘U** in Xcode or use the following command on a Mac with Xcode selected.

```sh
xcodebuild -project miFlicks.xcodeproj -scheme miFlicks -configuration Debug -destination 'platform=macOS' test
```

The shared scheme has an optional `--sample` launch argument. Enable it under **Run → Arguments** to open the F1 example directly. You can also pass `--tab settings`, `--tab metadata`, `--tab chapters` or `--tab tracks`. Open the canvas in `WorkspacePreviews.swift` to review the reference states. The canvas in `LookupPopovers.swift` previews both popovers separately.
