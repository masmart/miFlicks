# miFlicks

Native SwiftUI and AppKit video queue for macOS. Identify movies and episodes, edit tags and chapters, and export a new M4V for each video.

## Run

A normal Git clone includes the encoder for both Apple Silicon and Intel Macs. Xcode can build and run the encoder offline. No separate FFmpeg installation, Homebrew, package manager or first-launch download is required. Online catalog and artwork requests still use the network.

1. Open `miFlicks.xcodeproj` in Xcode 16 or later on macOS 14 or later. Select **miFlicks → My Mac** and press **⌘R**.
2. Drop a video into the queue or use **⌘O**. Open **Metadata** with **⌘2**. The Name and Show magnifiers use the configured providers. With no keys configured, the US Apple catalog is available in English.
3. For posters, cast, credits and additional languages, open **miFlicks → Settings…** with **⌘,**, choose **Advanced → Keys and Lookup…** and paste your **API Read Access Token** from [TMDB API settings](https://www.themoviedb.org/settings/api). Use the long read token. The short v3 API key is a different credential.
4. Choose your preferred language under **General**. Automatic lookup is on for fresh installations. Existing preferences are preserved. If upgrading, check **Identify videos when added** before importing. Click **Test Connection**, then **Save**.

## Import a file

Choosing videos with **⌘O** and dropping them from Finder use the same import path. Folders work too: every video inside is added, including subfolders. Hidden files, packages, links and short clips named “sample” are skipped. Local details appear as soon as the file scan finishes. The catalog search then uses the file’s duration. You can edit tracks and chapters while the title search runs. Editing metadata before a response arrives keeps your edits and skips that response.

- **Settings → Details** lists duration, the first video stream, resolution, chapter count and audio and subtitle languages. Hover over a truncated value to see it in full.
- **Metadata** combines the catalog record with local video definition, comment and technical tags when available. Name always starts from the filename, cleaned of release tags. An embedded title is ignored on import and remains available through **Load Metadata from File**. Reset restores this initial state. A missing match leaves these values available for manual search.
- **Chapters** reads the source timestamps and titles. Untitled chapters receive a number. Restore Original Chapters keeps the original labels. Empty files without chapter markers get no invented markers.
- **Tracks** shows individual embedded audio and subtitle streams, their language tags, codec, channel count, sample rate and forced subtitle flags where exposed. A track language alone cannot distinguish a dub from commentary. Missing language tags appear as Unknown. External subtitles are outside this scan.

MKV and WebM use a bounded, seek-based Swift reader for the first segment and default visible chapter edition. It skips media payloads. Unknown-sized clusters can hide later metadata. MP4, M4V, MOV and other supported files use AVFoundation. Coverage of older containers and unusual codecs depends on the system. An unsupported or damaged file can still be searched by name. Import and catalog lookup work independently of the encoder.

For a quick check, import either file in `Tests/Fixtures`. These two-second black clips contain silent audio tracks tagged English and Persian, a Persian subtitle, and chapters at 0 and 1.250 seconds. Their filenames exercise Dune (2021) lookup. The embedded title is “Local title”. Name shows Dune from the filename instead.

## Encode to M4V

1. Add real video files and wait for inspection and any automatic lookup to finish. The F1 and TV demo entries have no source video and are skipped.
2. Choose a preset under **Settings** (⌘1). The filename previews the movie title and estimated output quality. Edit just the title, or clear it to follow metadata again. The destination follows **Add to TV app**. Ordinary exports go to `~/Movies/miFlicks/`, which the app creates, or to the folder chosen under **Destination**.
3. Review **Metadata**, **Chapters** and **Tracks**. Click **Start** or press **⌘Return** to encode pending videos in order. The active cover shows progress and the percentage based on output timestamps. An unknown duration shows a spinner on the cover. **Stop** cancels the current conversion and leaves later items pending.
4. Click the completed filename under a poster to reveal the M4V in Finder. A failed video shows a reason, and the next video still runs. Start again to retry unfinished videos. Editing a completed entry marks it pending again. Entries whose source was moved to Trash are read-only.

All presets create a separate Apple-branded M4V with H.264 or HEVC video. The final name uses the actual encoded dimensions, for example `American Sniper (1080p HD).m4v`. A cropped 1920-wide film is still 1080p HD. For episodes the title includes the show and episode number when available. Existing files are never overwritten. Collisions produce `American Sniper (1080p HD) (2).m4v` and so on. The app checks the container brand and video track before publishing the finished file. Allow enough space on the startup disk for one temporary output and on the destination for each completed video.

- **Apple compatible** automatically remuxes compatible H.264 and HEVC video. With the source’s own profile and level selected, the compressed video is copied without a quality change. Standard presets can also copy matching video when no resizing is needed. A smaller output size, a different codec, a profile or level change, HQ or a legacy preset triggers video encoding. **Tracks** shows “Copy” for a planned video copy. HEVC uses the hvc1 tag. When video is converted, HEVC keeps 10-bit color and HDR10 or HLG. H.264 is 8-bit, so HDR is tone-mapped to SDR and the export shows a warning. Dolby Vision data is only kept when the video is copied. **Update Metadata** and **Update Metadata and Rename** require compatible video and audio. The first keeps the original filename, the second names the file from its title.
- Audio is handled per track. A multichannel source appears as **Surround Audio** plus a **Stereo Audio** mix, unless the file already has stereo audio in that language. AC-3 and E-AC-3 surround pass through and other surround formats become 640 kbps AC-3. Stereo AAC passes through and other stereo audio becomes AAC. Presets without surround audio export the stereo mix only. Metadata-only presets copy each source track once. **Fallback Track**, **Subtitle Track** and **Forced Track** are written as QuickTime track references. Selected text subtitles become MPEG-4 Timed Text. **Text Encoding** converts older SubRip and ASS text, such as Windows-1256 Persian and Arabic, to Unicode. Bitmap subtitles are skipped with a warning. Styling and sample-level forcing do not transfer. If local inspection fails, the bundled helper probes the codecs and includes the first video and all audio. Review subtitles and chapters in this case.
- Output tags include title, genre, date, synopsis, season description, show and episode numbers when present. Selected online JPEG/PNG artwork is embedded when available. A missing poster produces a warning. Chapter edits must use increasing times within the video. The M4V stores the app name and version in **Encoding Tool**, unless you edit that field, and embeds cast, directors, screenwriters, producers and studio in the Apple `iTunMOVI` tag when available. Provider IDs stay in the queue.
- **Optimize for Web Streaming** moves the movie index to the front. Disabling **Large File Size Support** rejects outputs over the 32-bit file size limit.

### After a successful export

Both options are off by default and apply to the selected video. The file is saved under its final name before either action runs.

- **Add to TV app** sends the M4V to TV once, without creating a copy in `~/Movies/miFlicks/`. On first use, grant permission to control TV in **System Settings → Privacy & Security → Automation**. miFlicks retries the location lookup on the returned track while TV finishes importing. It removes the staging file only after verifying that TV’s separate copy matches the entire export byte for byte. If TV references the file in place, keep it in `~/Movies/TV/miFlicks Imports/` for playback. If verification fails, miFlicks keeps both the M4V and the original and reports the reason. Check the track in TV before importing it again. The app sandbox includes an Apple Events exception for TV alone, because TV’s scripting dictionary assigns no access group to a file’s location.
- **Delete Source Files** moves the original to Trash after verifying the exported file in its destination. If TV import is selected, the app must also confirm the TV file before moving the original. An encode or save failure, cancellation before cleanup, a changed source, or another queue entry using the source prevents removal. If Trash is unavailable, the original is kept.
- Hover over a completed filename to see the actions performed and any warnings.

## Settings

Open **miFlicks → Settings…** with **⌘,**. Defaults apply to videos added afterwards. Queued videos keep their own options.

- **General** sets the default preset, streaming optimization, destination, TV import, source deletion, TV database, metadata language and the country used for content ratings. If a title has no rating for that country, the United States rating is used. Ratings are shown in the app and can be used in rules. They are not written to the M4V.
- **Presets** lists the built-in presets. **+** copies the selected one into an editable preset with its own resolution limit, codec, quality, passthrough, stereo bitrate and surround handling. Without surround audio, those tracks are mixed down to stereo.
- **Watch Folder** imports new videos from the listed folders and subfolders while the app is open, including after its window is closed. Videos already present when a folder is added are skipped. A file is imported once its size and date stop changing. **Start** encodes only the videos from that folder. New files wait while an encode is running. Exports saved in a watched folder are not imported again.
- **Rules** run when a file loads, after a catalog match, or after an export. Each rule combines conditions and actions. Filenames and subfolders accept placeholders such as `{name}`, `{year}`, `{show}`, `{season}` and `{episode}`. The HD tag and wide artwork are default rules, so turning them off removes the tag or prefers portrait posters. **…** duplicates, reorders or restores rules.
- **Advanced** holds the metadata service keys, log exports, cache removal and stored folder permissions. Logs stay on this Mac, list file paths and results, and never contain keys.

## Inspector and queue

- **Posters.** Imported items start with a portrait placeholder. The cover is the best-ranked landscape image, or a poster if there is none. TMDB images are ranked by user votes, with a preference for artwork that shows the title in the chosen language. TheTVDB images use its own score. Episodes use the show’s cover, and their stills come next in the gallery. The queue fits either shape without cropping.
- **Presets.** Open **Settings** with **⌘1** and choose a per-item preset. Presets created in Settings are listed last. Alongside Apple compatible, there are 13 resolution and quality variants and five legacy device presets. The three additional commands keep metadata-only, H.264 and HEVC outputs available. The **Tracks** tab (**⌘4**) shows the source and planned output. H.264 outputs have independent profile and level controls. A different preset resets those overrides. Dimensions fit the original aspect ratio inside the preset and never upscale. Source H.264 profile and level come from the AVC configuration record when present.
- **Languages.** The Settings and lookup menus offer 41 languages with English and Persian first. The popover changes only that search. Provider coverage varies. Apple uses the US store.
- **Sorting.** Expand this section in **Metadata** to edit album, artist, composer, studio, network, sort keys, disc and track fields, DVD numbers and absolute episode number. DVD order uses its alternate pair in the queue and in manual TheTVDB episode lookup. The regular season and episode remain available when switching it off. TMDB and Apple continue to use regular numbering. **Advanced → Genre ID** shows 28 movie genres by name and retains their numeric store IDs.
- **Quit protection.** Quitting with pending work or an active encode triggers a warning. **Don’t Quit** is the default. Confirming quit during encoding waits for the helper to stop and removes the unfinished file.

### Metadata menu

Use **Metadata → …** to apply the following actions to one item. The original video, chapter edits, track changes and output settings stay intact.

| Action | Behavior |
| --- | --- |
| Load Metadata from Filename | Replace editable metadata with the parsed filename and keep the detected resolution. |
| Merge Metadata from Filename | Fill missing fields using the same parsed name. |
| Load Metadata from File | Restore embedded tags captured at import, independent of filename and online results. |
| Merge Metadata from File | Keep existing values and fill missing tags from the import snapshot. |
| Execute Rules for Metadata Change | Fill missing sort keys, remove a leading English article from those keys, and infer year, composer, movie genre ID and episode disc/track numbering where available. |
| Undo Last Metadata Change | Restore the previous snapshot after a load, merge, rule run, reset or manual match. |

The file actions are disabled when no embedded data is available. Reimport to see changes made to the file by another program. The two metadata read actions for the local TV library are disabled. They are separate from the **Add to TV app** export option. Online Apple catalog search also works independently.

## Providers

| Credentials | Movie search | TV and episode search |
| --- | --- | --- |
| TMDB token | TMDB | TMDB |
| TMDB token and TheTVDB project key | TMDB | Choose the TV provider in Settings |
| TheTVDB key alone | Requires a TMDB token | TheTVDB |
| Neither, Apple search enabled | Apple US titles | Apple US seasons and episodes |
| Neither, Apple search off | Offline demo | Offline demo |

The optional [TheTVDB v4 API](https://thetvdb.com/api-information) accepts a project key. Only subscriber-supported keys need a subscriber PIN. A PIN alone does not provide access. Saving both providers lets you switch the TV source. Failed requests show an error and never silently replace a real record with sample data.

## Look up a title

- **Automatic** uses the filename to extract a title, year and optional episode number. For example, `Dune.2021.1080p.mkv` searches for Dune with 2021 as a disambiguator. `Severance.S01E02.mkv` looks up the series and requests season 1, episode 2. A filename without an episode marker starts in Movie mode. The first result, ranked as in the manual search, is applied automatically. If it is wrong, choose another with the magnifier. If no title matches the year, the search is repeated without it.
- **Manual** starts from the magnifier beside Name or Show. Name searches movies unless Video Kind is TV Show. Show searches series. Edit the text and choose a language. Movies are ranked by title similarity and running time together, with the title weighing more. The running time appears beside each title. TV shows are ranked by title. Blue bars show this match, separate from the audience rating. Press ↑ or ↓ and **Return**, select a row and press **OK**, or double-click a row. **Esc** closes without applying. Choose **More Results** at the bottom of a full page. Add a year to narrow the search.
- **TV shows** keep the series title in **Show** and the episode title in **Name**, which stays empty until the episode is known. **Description** and **Rating** belong to the episode. **Season Description** and **Album Rating** belong to the season or show. Changing **Video Kind** to TV Show moves the title from Name to Show.
- **Episodes** use the Season Number and Episode Number fields, or an episode marker in the TV search text. Clear both fields to select a series alone. TheTVDB uses the series' default episode order unless **Sorting → Use DVD Order** is checked. Season 0 is supported for specials.
- **Artwork** opens a three-column gallery of available stills, backdrops and posters for a selected online title. Click one to update the inspector and queue. Which images, translations, credits, ratings and descriptions appear depends on provider coverage.
- **Offline demo** includes a TV sample (**+ → Add TV Sample**). The sample artwork is drawn from the supplied references and SF Symbols. Clear both credentials and disable Apple search to use only the demo.

Apple lookup uses the [iTunes Search API](https://performance-partners.apple.com/search-api) for US catalog titles. The app uses season names and store track numbers to find individual episodes. Bonus material and nonstandard numbering may affect a match. Apple results link to the store when available. They do not download artwork or previews. Apple requests are capped at 20 per minute with a five-minute in-memory result cache. Test Connection checks the configured credentials or searches a fixed sample title for Apple.

## Storage and privacy

The app stores API credentials in macOS Keychain. TheTVDB login tokens live in memory. The language, provider choices and automatic lookup preference are saved locally. Clear the credential fields, turn off Apple search and click **Save** to disconnect. Never commit credentials to source control.

If you have an encrypted `.miflickskeys` profile, open **Settings → Import Keys…**, choose the profile and paste its separate unlock code. Click **Unlock**, then **Save**. Canceling Settings leaves the existing Keychain entry intact. You can remove the profile after saving. Keep the unlock code separate from the profile. The profile is excluded from Git and the app bundle.

With automatic lookup on, the selected service receives a title derived from the basename, the requested language where supported, and identifiers and episode numbers for detail requests. Manual text searches are sent after a short pause. Images load from provider servers. The app does not upload video contents or folder paths. Turn off **Identify videos when added** for manual lookup only.

The queue is session-only. Removing an item leaves the original and completed outputs intact. The sandboxed encoder reads the source through a read-only file descriptor and writes to temporary storage. The app uses the sandbox Movies permission to publish the validated result or hand it to TV.

## Development

| Area | Files |
| --- | --- |
| Import | `miFlicks/Import` reads local container headers and maps them to the inspectors. |
| Encoding | `miFlicks/Encoding` plans M4V streams and tags, runs the encoder, monitors cancellation and publishes outputs. |
| Catalog | `miFlicks/Catalog` holds filename parsing, ranking, network requests, provider clients and Keychain storage. |
| Window | `miFlicks/Application` contains the scene, commands, settings and previews. |
| Queue | `miFlicks/Models` and `miFlicks/Queue` manage editable drafts, selection and export status. |
| Inspectors | `miFlicks/Inspector` contains settings, metadata, chapter and track panels, plus both lookup popovers. |
| Tests | `Tests` includes offline request fixtures, routing, parsing, identity matching, artwork, queue state and layout checks. |

### Bundled encoder

The **Embed M4V encoder** phase uses the two compressed FFmpeg 9.1 executables in `Tools/FFmpeg` (about 63 MB for the pair). It selects the slices requested by Xcode, verifies the SHA-256 of each extracted binary and uses `lipo` for universal builds. The helper is signed with sandbox inheritance and installed only inside the built app at `Contents/Helpers/ffmpeg`. A missing or corrupt asset fails the build. Restore the original files from Git and rebuild if that happens. When upgrading from an old local build, **Product → Clean Build Folder** removes any obsolete libraries from the build directory.

[Encoder provenance, releases and checksums](Tools/FFmpeg/NOTICE.txt) and the [GPL license](Tools/FFmpeg/GPL-3.0.txt) are also copied into the app's Resources folder. For updates, verify each upstream ZIP against its published SHA-256, check the executable signature and system library dependencies, and gzip the original executable with `gzip -n -c`. Update the executable hashes in `Tools/embed-encoder.sh` and the notice together. Keep the corresponding sources and licensing information with any redistribution.

The integration test requires the bundled helper and converts both fixture formats using every preset. It checks the M4V brand, chapters, artwork, Apple credits, audio and subtitle tracks. Packet hashes verify lossless remuxing. Tests simulate TV copying, referencing and rejecting files without touching a real TV library.

For the offline tests, use **⌘U** or run this command with Xcode selected.

```sh
xcodebuild -project miFlicks.xcodeproj -scheme miFlicks -configuration Debug -destination 'platform=macOS' test
```

The shared scheme has an optional `--sample` launch argument. The canvas in `WorkspacePreviews.swift` and `LookupPopovers.swift` works offline.

## Credits

This product uses the TMDB API but is not endorsed or certified by TMDB.

- [TMDB API documentation](https://developer.themoviedb.org/) and [attribution](https://www.themoviedb.org/about/logos-attribution). The unchanged short TMDB logo is bundled in the asset catalog from [this copy](https://github.com/ChrisKruegerDev/tmdb-kotlin/blob/c99273d880589a6c852ca4901ccfe0e79e686480/doc/images/blue_short.svg).
- Optional TV metadata is provided by [TheTVDB](https://thetvdb.com/). See the [v4 API specification](https://github.com/thetvdb/v4-api/blob/main/docs/swagger.yml).
