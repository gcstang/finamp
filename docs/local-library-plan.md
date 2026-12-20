# Local Library Plan — playing local music files without a server

Research + implementation sketch for Option B ("fake it" local library mode) of the
local-file playback investigation. Written against `mine` @ 1.1.0+204.

## Background

Finamp is a pure Jellyfin client: the README states you need a server "or you won't be
able to use Finamp at all". Upstream rejected local-file support outright —
[finamp-app/finamp#1285 "Local-only mode"](https://github.com/finamp-app/finamp/issues/1285)
(closed **not_planned**, July 2025), maintainer Chaphasilor:

> "Finamp is a Jellyfin client, and the Jellyfin server does a *lot* of parsing and
> enhancing... Implementing our own tag parsing would require *massive* changes to how
> Finamp works, and would probably mainly introduce bugs and not features."

So this is a permanent fork divergence. Budget for merge conflicts on
`jellyfin_models.dart` / `finamp_models.dart` when upstream updates those generated files.

### What already exists that we reuse

- **Local file playback already works end-to-end** for downloaded tracks:
  `MusicPlayerBackgroundTask._queueItemToAudioSource()`
  (`lib/services/music_player_background_task.dart:1539`) turns
  `extras["downloadedTrackPath"]` into `Uri.file(path)` → `AudioSource.uri(...)`.
- **Audio backends all handle local paths**: ExoPlayer on Android (`file://` and
  `content://`), AVPlayer on iOS/macOS, MPV via `just_audio_media_kit` on Linux/Windows.
- **Folder picker plumbing**: `FilePicker.getDirectoryPath()` is already used for custom
  download locations (`lib/components/AddDownloadLocationScreen/custom_download_location_form.dart:61`).
- **`BaseItemDto` is cheap to synthesize**: the generated class has exactly one required
  field (`id`); everything else is nullable named params. It has a first-class `path`
  field (`lib/models/jellyfin_models.dart:1612`) and a `toJson(setOffline: true)` marker
  pattern (`FinampOffline`, line 2201) we can mirror with `"FinampLocal": true`.
- **`audio_metadata_reader`** (pub.dev, v1.8.1, actively maintained) — pure-Dart tag
  reader for ID3v1/v2, iTunes ilst, Vorbis comments, with embedded cover-art extraction.
- **Album image provider already supports file-based cache entries**
  (`FileInfo`/`LocalFileSystem` in `lib/services/album_image_provider.dart`).
- **Android Auto art already builds `content://` URIs** into app-support
  (`lib/services/queue_service.dart` ~1660) — precedent for local art URIs.

## Design principle

Finamp has **one funnel** for all item queries (`JellyfinApiHelper.getItems`,
`lib/services/jellyfin_api_helper.dart:229`) and **one code path** that plays local
files (the `downloadedTrackPath` branch). Instead of new screens or new models, we
**intercept the funnel** and **synthesize Jellyfin-shaped items**. Everything downstream —
screens, queue, player, Android Auto, CarPlay, the equalizer — keeps working untouched.

Two tricks that make this small:

1. **Stub user.** `splash_screen.dart:17` gates on `currentUser == null`, and
   `audio_service_helper.dart` dereferences `currentUser!.currentView!`. Create a fake
   `FinampUser` (id `"local"`, dummy address/token, `views` containing one synthesized
   "Local Library" `BaseItemDto`) so most of the 53 `currentUser!` sites become inert.
   Only the ones that make *network calls* need real gating.
2. **Reuse the downloaded-track branch.** Set the local file path into the queue item's
   `downloadedTrackPath` extra (or a sibling key) and `_queueItemToAudioSource` already
   does `Uri.file(path)`. The player needs (almost) zero changes.

---

## Phase 1 — Boot without a server (empty app shell)

| # | File | Change |
|---|------|--------|
| 1 | `lib/models/finamp_models.dart` (`FinampSettings`, line 358) | Add `@HiveField` (appended at end — old boxes stay readable): `bool localLibraryMode`, `String? localLibraryPath` |
| 2 | New `lib/services/local_user_helper.dart` (or extend `FinampUserHelper`) | `createLocalUser()`: stub `FinampUser` + synthesized library `BaseItemDto(id: BaseItemId("local-library"), type: "CollectionFolder", name: "Local Library")` stored in `views`/`currentViewId` |
| 3 | `lib/screens/splash_screen.dart:17` | If `localLibraryMode` → straight to `MusicScreen`, skip `LoginScreen`/`ViewSelector` |
| 4 | `lib/screens/login_screen.dart` + `lib/screens/view_selector.dart` | "Use local library instead" entry point; hide library picker in local mode |
| 5 | `lib/main.dart` | Register new services in GetIt; bump Isar `schemaVersion` (line 356) for the new collection |

**Audit pass (same phase):** grep-driven review of all 53 `currentUser!` sites. With the
stub, most are inert. The ones that must be *gated* (not just stubbed):

- `audio_service_helper.dart:31,53,297,375-385` — all-tracks / shuffle-all / surprise-mix
  build server queries → hide these actions in local mode
- `playon_service.dart` — don't open the WebSocket
- `server_client_discovery_service.dart` — skip discovery
- `discord_rpc.dart` (2 sites) — stub is fine (server name string)
- `music_screen_drawer.dart` (2 sites) — relabel logout/settings

## Phase 2 — Scanner + index (browsing works)

| # | File | Change |
|---|------|--------|
| 6 | New `lib/services/local_library_service.dart` | The whole feature lives here: folder pick → scan → index → synthesize |
| 7 | `pubspec.yaml` | Add `audio_metadata_reader: ^1.8.1` |
| 8 | Isar (or Hive) collection `localLibraryItems` | Persist scanned items keyed by id; rescan on folder change / manual refresh |

**Scanner details:**

- **Folder access per platform:**
  - *Desktop (Linux/Windows/macOS):* `FilePicker.getDirectoryPath()` — real filesystem
    paths, already used for custom download locations. Trivial.
  - *Android:* recommend **MediaStore** (`READ_MEDIA_AUDIO` manifest addition) as primary —
    gives duration, title/artist/album for free, and ExoPlayer plays `content://` URIs
    natively. SAF folder pick is the fallback, but beware: `file_picker`'s Android
    directory URI doesn't reliably persist across restarts without
    `takePersistableUriPermission` (check how the existing download-location code copes —
    it stores a plain path string, which smells fragile on modern Android).
  - *iOS:* files must live in the sandbox — document-picker → **copy into**
    `getApplicationSupportDirectory()/local_library/` → scan the copy. (Security-scoped
    bookmarks are the "proper" way; copying is the MVP.) Document the duplication cost.
- **Metadata:** `readMetadata(file, getImage: true)` → title, artists, album, albumArtist,
  track/disc number, genres, embedded art.
  - ⚠️ **Duration rough edge:** FLAC gives duration from STREAMINFO; MP3 doesn't store it
    (needs frame-count or bitrate estimation). The Android MediaStore route gets `DURATION`
    free; on iOS `AVAsset` gives it. This is the one place the "pure Dart" story leaks.
- **Synthesized `BaseItemDto`s** (only `id` is required):
  - Track: `type: "Audio"`, `name`, `albumArtist`/`album`/`artists`, `indexNumber`,
    `runTimeTicks` (ms × 10,000 — Jellyfin's 100ns ticks), **`path: <file path or
    content:// URI>`** (first-class field, line 1612), plus marker `"FinampLocal": true`
    in the JSON (mirrors `"FinampOffline"`, `jellyfin_models.dart:2201`)
  - Album: `type: "MusicAlbum"`; Artist: `type: "MusicArtist"`; genres from tags if you
    want the genre tab
  - Ids: stable hash of path (or content URI) so queue restore survives restarts
- **Album art:** write embedded art to `<appSupport>/local_library/art/<itemId>.jpg`.

## Phase 3 — Intercept the funnel (screens light up)

| # | File | Change |
|---|------|--------|
| 9 | `lib/services/jellyfin_api_helper.dart:229` (`getItems`) | Top-of-function: `if (localLibraryMode) return localLibraryService.getItems(parentItem:…, includeItemTypes:…, sortBy:…, limit:…)` — in-memory filter/sort against the index. Also `getItemsWithTotalRecordCount` (line 298) if used |
| 10 | `itemByIdProvider` (`item_by_id_provider.dart`) | Check local index first |
| 11 | `lib/models/finamp_models.dart:2169` (`QueueItemSourceType`) | Append `local` (enum ordinal — safe for existing Hive data); label in `queue_source_helper.dart` |
| 12 | `lib/services/queue_service.dart` `generateMediaItem` (~line 1680) | For local items: set the local path into `downloadedTrackPath` extra (or add `"localTrackPath"` + a 3-line branch in `_queueItemToAudioSource` if you don't want the "downloaded" badge side effects — `isDownloaded: true` also sets `android.media.extra.DOWNLOAD_STATUS: 2`) |

Because every screen — `music_screen` tabs, `album_screen`, `artist_screen`,
`genre_screen`, search — resolves children through `getItems`, **all of it works off this
one interception**. No new screens.

## Phase 4 — Images + feature gating (no crashes/hangs)

| # | File | Change |
|---|------|--------|
| 13 | `lib/services/album_image_provider.dart` | If item is local → resolve art from `<appSupport>/…/art/`. The provider already supports file-based cache entries, so inject or short-circuit to a file image. Android Auto art already builds `content://` URIs into app-support — reuse that pattern |
| 14 | `lib/services/playback_history_service.dart` | Skip `/Sessions/Playing/*` reporting for local items (the `OfflineListenLogHelper` queue exists but is keyed on Jellyfin item ids — simplest is no scrobbling in local mode; ListenBrainz-style scrobbling is a later bonus) |
| 15 | `lib/screens/lyrics_screen.dart` | Hide for local items (`getLyrics` is server-only, `jellyfin_api_helper.dart:1133`) |
| 16 | Downloads UI, favorites, playlists, InstantMix/radio (`downloads_screen.dart`, `favorite_provider.dart`, `radio_service_helper.dart`, playlist screens) | Hide/gate — all server-coupled. Local M3U import is a nice later add |
| 17 | `lib/services/data_source_service.dart` | Offline-mode queue-reload logic drops non-downloaded tracks; make sure local mode doesn't trip `SourceChangeType` handling |

## Phase 5 — UI entry + platform bits + tests

| # | File | Change |
|---|------|--------|
| 18 | `lib/screens/settings_screen.dart` | "Local library" section: toggle, folder picker, rescan button, item counts |
| 19 | `android/app/src/main/AndroidManifest.xml` | `READ_MEDIA_AUDIO` (for the MediaStore route) |
| 20 | `integration_test/` | Smoke test: scan fixture folder → browse → play → queue survives restart |

Test matrix: Android (MediaStore + SAF), desktop paths, iOS sandbox copy; airplane mode;
queue restore; CarPlay/Android Auto art URIs. The equalizer work (`feature/equalizer`) is
player-level, so it applies to local files for free.

---

## Risks

- **The `currentUser!` sprawl is the real cost.** The stub user defuses most sites, but one
  missed network path = a hang or crash in some provider that awaits a server call.
  Mitigation: make `JellyfinApiHelper._fetchGetItemsResponse` throw early in local mode so
  misses fail loud during testing, not silent in production.
- **Offline-mode overlap.** `FinampSettings.isOffline` and local mode mean similar things.
  Decide semantics up front (suggestion: local mode implies everything is local;
  disable/ignore the offline toggle) or you'll get weird queue-reload interactions.
- **iOS storage duplication** (copy-into-sandbox) is a real UX cost — state it in-app.
- **Never lands upstream** (see #1285 above).

## Effort

- MVP (pick folder → browse artist/album/track → play → queue persists, desktop +
  Android): ≈ **1–2 weeks** focused.
- Polish (iOS, genres, favorites-as-local, M3U import, multi-folder): ≈ another
  **1–2 weeks**.

## Alternatives considered

- **Option A — zero code:** run Jellyfin (Docker/NAS/PC) or Navidrome over the music
  folder; Finamp's login flow even auto-retries against Navidrome's `/jellyfin` endpoint
  on port 4533 (`login_flow.dart:260-319`). Everything works, but you're running a server.
- **Option C:** a different local-first player app (Musicolet, Neutron, etc.). Finamp's UI
  is the draw, but it's deliberately a server client.
