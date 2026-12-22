# miFlicks

Native SwiftUI and AppKit video queue for macOS. Search movies, TV shows and individual episodes, choose artwork and edit the result in memory.

## Run

1. Open `miFlicks.xcodeproj` in Xcode 16 or later on macOS 14 or later. Select **miFlicks → My Mac** and press **⌘R**.
2. Drop a video into the queue or use **⌘O**. Open **Metadata** with **⌘2**. The Name and Show magnifiers search the US Apple catalog in English by default. You can try it without keys using **⇧⌘O** to load the F1 sample, then opening the Name magnifier.
3. For posters, cast, credits and additional languages, open **miFlicks → Settings…** with **⌘,** and paste your **API Read Access Token** from [TMDB API settings](https://www.themoviedb.org/settings/api). Use the long read token. The short v3 API key is a different credential.
4. Choose your preferred language. Select **Identify videos when added** to enable automatic lookup for new files. It starts off. Click **Test Connection**, then **Save**.

### Providers

| Credentials | Movie search | TV and episode search |
| --- | --- | --- |
| TMDB token | TMDB | TMDB |
| TMDB token and TheTVDB project key | TMDB | Choose the TV provider in Settings |
| TheTVDB key alone | Requires a TMDB token | TheTVDB |
| Neither, Apple search enabled | Apple US titles | Apple US seasons and episodes |
| Neither, Apple search off | Offline demo | Offline demo |

The optional [TheTVDB v4 API](https://thetvdb.com/api-information) accepts a project key. Only subscriber-supported keys need a subscriber PIN. A PIN alone does not provide access. Saving both providers lets you switch the TV source. Failed requests show an error and never silently replace a real record with sample data.

## Look up a title

- **Automatic** uses the filename to extract a title, year and optional episode number. For example, `Dune.2021.1080p.mkv` searches for Dune with 2021 as a disambiguator. `Severance.S01E02.mkv` looks up the series and requests season 1, episode 2. A filename without an episode marker starts in Movie mode. An unambiguous matching title in the returned results is required for automatic changes. A year-qualified film can also match a title ending in “The Movie”.
- **Manual** starts from the magnifier beside Name or Show. Switch between Movie and TV Show, edit the text and choose a language. Blue bars show local title similarity, separate from the audience rating. Press ↑ or ↓ and **Return**, or select a row and press **OK**. **Esc** closes without applying. Choose **More Results** at the bottom of a full page. Add a year to narrow the search.
- **Episodes** use the Season Number and Episode Number fields, or an episode marker in the TV search text. Clear both fields to select a series alone. TheTVDB uses the series' default episode order. Season 0 is supported for specials.
- **Artwork** opens a three-column gallery of available stills, backdrops and posters for a selected online title. Click one to update the inspector and queue. Which images, translations, credits, ratings and descriptions appear depends on provider coverage.
- **Offline demo** includes an F1 sample (**⇧⌘O**) and a TV sample (**+ → Add TV Sample**). The sample artwork is drawn from the supplied references and SF Symbols. Clear both credentials and disable Apple search to use only the demo.

Apple lookup uses the [iTunes Search API](https://performance-partners.apple.com/search-api) for US catalog titles. The app uses season names and store track numbers to find individual episodes. Bonus material and nonstandard numbering may affect a match. Apple results link to the store when available. They do not download artwork or previews. Apple requests are capped at 20 per minute with a five-minute in-memory result cache. Test Connection checks the configured credentials or searches a fixed sample title for Apple.

## Storage and privacy

The app stores API credentials in macOS Keychain. TheTVDB login tokens live in memory. The language, provider choices and automatic lookup preference are saved locally. Clear the credential fields, turn off Apple search and click **Save** to disconnect. Never commit credentials to source control.

With automatic lookup on, the selected service receives a title derived from the basename, the requested language where supported, and identifiers and episode numbers for detail requests. Manual text searches are sent after a short pause. Images load from provider servers. The app does not upload video contents or folder paths. Turn off **Identify videos when added** for manual lookup only.

The queue and metadata edits are session-only. Removing an item does not remove the video. Start previews progress only. Video parsing, encoding, writing metadata into files, deleting files and adding to TV are outside this build.

## Development

| Area | Files |
| --- | --- |
| Catalog | `miFlicks/Catalog` holds filename parsing, ranking, network requests, provider clients and Keychain storage. |
| Window | `miFlicks/Application` contains the scene, commands, settings and previews. |
| Queue | `miFlicks/Models` and `miFlicks/Queue` manage editable drafts, selection and previews. |
| Inspectors | `miFlicks/Inspector` contains settings, metadata, chapter and track panels, plus both lookup popovers. |
| Tests | `Tests` includes offline request fixtures, routing, parsing, identity matching, artwork, queue state and layout checks. |

For the offline tests, use **⌘U** or run this command with Xcode selected.

```sh
xcodebuild -project miFlicks.xcodeproj -scheme miFlicks -configuration Debug -destination 'platform=macOS' test
```

The shared scheme has an optional `--sample` launch argument. The canvas in `WorkspacePreviews.swift` and `LookupPopovers.swift` works offline.

## Credits

This product uses the TMDB API but is not endorsed or certified by TMDB.

- [TMDB API documentation](https://developer.themoviedb.org/) and [attribution](https://www.themoviedb.org/about/logos-attribution). The unchanged short TMDB logo is bundled in the asset catalog from [this copy](https://github.com/ChrisKruegerDev/tmdb-kotlin/blob/c99273d880589a6c852ca4901ccfe0e79e686480/doc/images/blue_short.svg).
- Optional TV metadata is provided by [TheTVDB](https://thetvdb.com/). See the [v4 API specification](https://github.com/thetvdb/v4-api/blob/main/docs/swagger.yml).
