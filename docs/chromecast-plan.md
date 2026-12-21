# Chromecast Plan — casting Finamp's queue to Chromecast devices

Research + implementation sketch for streaming Finamp's queue to Chromecast /
Cast-enabled speakers and TVs. Written against `mine` @ 1.1.0+204 (11734e7d).

**Status:** decisions made (see below); **Phases 1–4 landed; the core cast
flow is hardware-verified working** (2026-12-17, real speaker): connect, play,
pause/resume, next/previous with the UI following the receiver, queue
mirroring, and — per the spike — **background/lock-screen playback survives,
inter-track gaps are small, and the queue extension past the 20-item window
works**. Phase 5 is partially landed (see its section): on-behalf reporting
falls out of the mirrored stream for free (pending a visual confirm),
resume-on-stop and the keep-awake guard are implemented. Debug journal below
records every bug found on hardware and its fix — several were plugin-level
quirks (silent drops, broken queueIndex mapping) that no amount of reading the
README would have surfaced.

## Background — why this is unusually easy in this codebase

Casting means the Chromecast fetches the audio **itself**, from a URL we hand it.
The make-or-break question is therefore: are our stream URLs self-contained (no
custom headers, no session cookies)? Finamp already answers yes.

`MusicPlayerBackgroundTask._trackUri()` (`lib/services/music_player_background_task.dart:1581`)
builds two URL shapes against the Jellyfin server:

- **Direct play:** `{baseURL}/Items/{itemId}/File`
- **Transcode:** `{baseURL}/Audio/{itemId}/main.m3u8?audioCodec=…&audioSampleRate=…&segmentContainer=…`

…with the access token **in the query string** (`ApiKey`, line ~1595 — the comment
there says it was put there to dodge just_audio's HLS header problems). A Chromecast
receiver can pull either shape as-is. No headers, no proxy, no custom receiver
needed for v1.

Per-item transcoding intent is already baked into queue items at creation time:
`queue_service.dart:1690-1691` stuffs `"itemJson"` and `"shouldTranscode"` into the
`MediaItem` extras, and `_trackUri` reads them back. The cast URL builder mirrors
this exact pattern.

Two more things that fall out for free:

- The default transcode format is already Chromecast-friendly:
  `DefaultSettings.transcodingStreamingFormat = aacFragmentedMp4`
  (`lib/models/finamp_models.dart:219`) — AAC in fMP4 segments over HLS.
- The transcode path already supports `maxAudioChannels=2` (stereo downmix),
  which we want for 5.1 files on speakers.

## How casting works (and what v1 is *not*)

- The phone is a **remote control**. Discovery → connect → `loadMedia`/`queueLoadItems`
  → transport commands. The receiver (Chromecast) does the decoding.
- v1 uses the **default media receiver** (no custom receiver app to register/host).
  Consequence: **no true gapless** — track transitions are receiver-driven, each
  track loaded individually. The plugin's `queueLoadItems` + per-item
  `preLoadTime` (pre-buffer the next track N seconds early) is the best the default
  receiver offers; expect small gaps, not zero. True gapless needs a custom
  receiver app (out of scope, see "Future").
- While casting, everything client-side stops applying: the software EQ,
  ReplayGain/volume normalization, volume boost, fade effects. Server-side transcode
  params (bitrate, downmix, codec) still apply because they're query params.

## Plugin landscape (surveyed 2026-12-16)

| Option | Status | Verdict |
|---|---|---|
| **`flutter_chrome_cast`** (felnanuke2/flutter_google_cast) | Active: v2.0.0 ~2 months ago, 35 releases, real fix cadence (iOS device-list staleness #89, HLS/metadata fixes in 1.4.8, active-scan discovery in 2.0.0) | ✅ **Use this** |
| `dart_chromecast` | Unmaintained (pure-Dart CASTV2) | ❌ |
| `flutter_cast_video` | Dead; its "clones" (`smart_dev_flutter_cast`, `vd_flutter_cast_video`) are low-quality fork noise | ❌ |
| `cast` / `cast_plus` | Original unmaintained; `cast_plus` is a 16-month-old bonsoir fork | ❌ |
| `flutter_cast_framework` (gianlucaparadise) | 0.0.1-alpha on pub from 4 years ago; PRs ignored since 2023 | ❌ |
| `dart_cast` | Brand new (0.8.x): pure-Dart CASTV2 + AirPlay + DLNA, built-in HTTP proxy for header injection | 👀 Watch, too young to build on |
| Official Google Flutter plugin | **Does not exist** — flutter/flutter#18212 closed 2023 without one; googlecast org ships native samples only | — |
| Roll-your-own platform channel over `play-services-cast-framework` (Android) + GoogleCast SDK (iOS) | Always possible; Finamp already has native code on both (`MainActivity.kt`, ios/) | Fallback, ~days of work per platform |

Why `flutter_chrome_cast` wins for Finamp specifically:

1. **It wraps the official Cast SDKs** (Kotlin on Android, Swift on iOS) — real
   DeviceAuth, production receiver protocol.
2. **It has exactly what we need**: discovery, `loadMedia` with metadata + images,
   volume, seek, `mediaStatusStream` for UI state, and `queueLoadItems`
   (with `GoogleCastQueueLoadOptions(startIndex:, playPosition:)` and per-item
   `preLoadTime`) so we can push the whole queue instead of one track at a time.
3. **Documented format support matches our URL plan**: MP3, AAC, FLAC, WAV, and
   HLS (m3u8). Opus/ogg is absent → transcode those (see URL strategy).
4. **Version-compatible**: 2.0.0 needs Flutter ≥ 3.44 / Dart ≥ 3.12; the repo pins
   Flutter 3.47.9 (`.fvmrc`). If CI ever runs older Flutter, 1.5.0 (Dart 3.6) exists.
   BSD-3-Clause license.

Four gotchas found while surveying:

- The README's scary paragraph ("self-signed TLS certificates… queue management and
  DeviceAuth not implemented… unsuitable for credentials") describes the
  **experimental Linux-only** `linux.dart` pure-Dart client — *not* the Android/iOS
  paths. Don't let it spook us; we don't touch that entry point.
- The SDK has **no sender-side custom HTTP headers** for media requests (their docs
  say: use `customData` + a custom receiver). We don't need it — `ApiKey` lives in
  the query string — but it's the reason downloaded-file casting (Phase "future":
  local HTTP server on the phone) would need care.
- `GoogleCastOptionsAndroid` only exposes `appId` + `stopCastingOnAppTerminated` —
  **`suspendSessionsWhenBackgrounded` cannot be set through its constructor**
  (plugin limitation; the base default `true` is what gets sent). iOS's
  `IOSGoogleCastOptions` does expose it, and the adapter sets it `false` there.
  Spike item 3 must verify background playback on Android; if sessions really do
  suspend there, the plugin needs a patch or an upstream PR.
- **The plugin's own AndroidManifest is empty — it merges nothing.** The app
  manifest *must* declare the `OPTIONS_PROVIDER_CLASS_NAME` meta-data +
  `MediaNotificationService` (plugin README). Verified on real hardware
  (2026-12-16): without the meta-data, `CastContext.getSharedInstance` throws
  `IllegalStateException`, **and every subsequent cast call still "succeeds"
  on the Dart side** (discovery works via MediaRouter2, session/load return in
  ~60ms) while nothing reaches the speaker — a silent no-op. Symptom: picker
  connects, then silence. Both entries are now in
  `android/app/src/main/AndroidManifest.xml`.

**The asterisk:** it's a small project — 18 stars, 43 forks, 17 open issues, and one
main maintainer (114 commits — nearly triple the next contributor's 6). If that person
burns out, we're stuck. So the
architecture below treats the plugin as a **swappable implementation detail** behind
a `CastBackend` interface. If it dies, the fallback (platform channel over the native
SDKs) is a bounded few-days job contained in one adapter file, not a rewrite.

## Architecture

Design principle: **the phone stays the source of truth for the queue and the UI;
the cast session is just another output.** `QueueService` keeps owning the queue;
`MusicPlayerBackgroundTask` becomes a facade that, in cast mode, *mirrors* the cast
session's state through the streams the whole app already watches, and routes
commands to the cast session instead of the local player.

Why the facade on `MusicPlayerBackgroundTask` specifically: the UI reads player state
through `mediaStateStream`/`mediaStateProvider` (`lib/services/media_state_stream.dart:19`,
which combines `audioHandler.mediaItem` + `audioHandler.playbackState`), and the
buttons call the handler directly (`GetIt.instance<MusicPlayerBackgroundTask>()` in
`lib/components/PlayerScreen/player_buttons.dart`). The OS notification, CarPlay
(`carplay_helper.dart`), Android Auto (`android_auto_helper.dart`) and Discord RPC
all hang off the same handler/queue. If the handler mirrors cast state, **all of
those follow for free** — including the notification becoming a working remote for
the cast session. The local `AudioPlayer` stays paused and idle.

```
UI (player screen, now playing bar, notification, CarPlay/AA)
        │  state streams + commands
        ▼
MusicPlayerBackgroundTask  ←─ cast mode: mirror cast state, route commands
        │
        ▼
CastService  (coordination: queue push, pause local player, disconnect handling)
        │
        ▼
CastBackend  (interface — the seam; swappable if the plugin dies)
        │
        ▼
FlutterChromeCastPluginAdapter → flutter_chrome_cast → GMS / GoogleCast SDK
```

Isolate note: `AudioService.init` (`lib/main.dart:478`) registers the handler as a
plain in-process object (GetIt, `main.dart:508`) — the Finamp audio_service fork
runs the handler in the main isolate (the old isolate comment in the code predates
0.18). So the handler, CastService, and the plugin all share one isolate; no message
passing needed.

## URL strategy

New file `lib/services/cast/cast_url_builder.dart` (pure functions, unit-testable).
It mirrors `_trackUri` but with cast-specific codec rules — do **not** reuse the
private method; extract the shared pieces if it grows awkward.

**Direct-play allowlist** (from `BaseItemDto.mediaStreams`, the audio stream's
`codec`/`container` — same fields `metadata_provider.dart:72` reads):

| Source codec | Cast action |
|---|---|
| `flac`, `mp3`, `aac` (m4a), `alac` (m4a), `pcm_s16le`/`pcm_s24le` (wav) | Direct: `/Items/{id}/File?ApiKey=…` |
| `opus`, `vorbis`, anything else (ogg, webm, wma, dsf/DSD, exotic) | Transcode: `/Audio/{id}/main.m3u8` with `audioCodec=aac` **forced**, regardless of the phone's transcode setting |
| 24-bit/96k+ FLAC | Direct in theory — spike-verify; if the receiver stutters, route to the transcode row |

Transcode URL params (same shape `_trackUri` uses):

- `audioCodec=aac` (forced for cast)
- `audioSampleRate=48000` for opus sources (opus doesn't do 44.1k — same logic as
  the existing comment in `_trackUri`), `44100` otherwise
- `segmentContainer` — start with the app default (`fmp4`, matching
  `aacFragmentedMp4`); fall back to `ts` in the spike if HLS segments hiccup on the receiver
- `audioBitRate` — only when the user's transcode setting is lossy
- `maxAudioChannels=2` when the source is multichannel or the user's downmix
  setting says so (reuse the existing condition from `_trackUri`)
- `ApiKey` always

**Metadata images:** the Chromecast fetches album art itself, but Finamp's image URLs
are header-authenticated (`album_image_provider.dart:147` fetches via
`authorizationHeaders`; `getImageUrl` at `jellyfin_api_helper.dart:1241` builds
bare URLs). Add an `includeApiKey` variant that appends `ApiKey` to the image URL —
Jellyfin's image endpoints accept the query param exactly like audio does. Without
this, cast metadata shows no artwork (401).

**Content type:** `audio/flac`, `audio/mp3`, `audio/mp4` (aac), `application/x-mpegURL`
for the HLS path, per item.

## Decision points (before building anything)

### Decided (2026-12-16)

All six resolved. This feature lives **only on the personal fork (`mine`), installed
locally** — nothing ships to F-Droid or the store, so the F-Droid question is moot.

1. Gapless: accept receiver-driven gaps in v1 (spike item 6 still measures them;
   only a catastrophically ugly result reopens this).
2. Reporting: **yes** — report on behalf while casting.
3. F-Droid: **moot** — no flavors, no build-ref split; the dependency goes straight
   into `pubspec.yaml`.
4. Offline/downloaded: not castable in v1.
5. Volume: delegate to the device; phone slider/boost disabled in cast mode.
6. Sleep timer: disabled while casting.

Original reasoning, kept for reference:

1. **Gapless expectation.** v1 accepts receiver-driven gaps (mitigated by
   `preLoadTime`). If gaps turn out ugly in the spike, the only real fix is a custom
   receiver app — a separate hosted JS app with its own buffering. Decide after
   Phase 0 measurement, not before.
2. **Playback reporting while casting.** Finamp reports progress/playstate through
   its own Jellyfin session (`playback_history_service.dart` + the `Sessions/Playing`
   calls). The cast device's fetch of the stream URL does *not* create a Jellyfin
   playback session, so cast-only listening would be invisible to the server — no
   last-played, no play count (and per `playstate-sync-plan.md`, the server marks
   music played on the start report, so cast listens wouldn't even mark played).
   **Recommendation:** report on behalf — CastService drives the same
   start/progress/stop reporting from cast status events. It's a small fib (the
   server sees Finamp's session playing while audio actually comes from the speaker)
   but it keeps history, last-played, and any scrobbles working. Alternative: skip
   reporting in v1 and accept the gap.
3. **F-Droid.** The Cast SDK is proprietary Google code; Finamp ships on F-Droid.
   A product flavor does *not* solve this — Dart dependencies compile into every
   flavor, and F-Droid scans the artifact regardless. Real options:
   - **(a)** F-Droid builds from a git ref/branch without the cast dependency
     (fork divergence + release chore; cast users get it from GitHub/Play builds).
   - **(b)** Give up on F-Droid for this feature's builds entirely (Play/GitHub only).
   - **(c)** Don't ship cast in the public fork at all until upstream weighs in.
   This must be decided **before** Phase 1 touches `pubspec.yaml`, because it
   changes what "the build" means. (Note: `android/app/build.gradle` currently has
   no flavors, only `buildTypes` at line 61.)
4. **Offline / downloaded tracks.** A cast device can't read `Uri.file` paths.
   v1: casting is hidden in offline mode (`finampSettings.isOffline`), and a
   downloaded track that *is* online still casts via its server URL (simpler; the
   download stays a local-only feature). Casting downloads offline requires a local
   HTTP server on the phone — future phase, see below.
5. **Volume.** While casting, device volume is the only volume that matters:
   delegate to the cast device (plugin: `physicalVolumeButtonsWillControlDeviceVolume`,
   plus a volume setter in the adapter), and disable the phone's volume slider /
   boost UI in cast mode (boost is local DSP — it cannot apply to a remote decoder).
6. **Sleep timer.** The timer lives in the handler (`music_player_background_task.dart:188`)
   and acts on the local player. v1: disable it while casting (or make it stop the
   cast session when it fires — small, phase 5 polish).

## Phase 0 — Spike (do this before committing to the design)

Throwaway branch, one afternoon, real hardware. Verifies the plugin's actual API
and behavior — several names below come from the README and need checking against
the 2.0.0 docs (fluttergcp.felnanuke.com.br):

1. `flutter pub add flutter_chrome_cast`; hello-world device discovery on Android
   **and** iOS. Confirm the discovery manager class + `startDiscovery(activeScan:)`.
2. Confirm exact names: media info class (README examples use
   `GoogleCastMediaInformationIOS` — check for a platform-neutral one), music-track
   metadata class, volume setter, `mediaStatusStream` event shape.
3. **`suspendSessionsWhenBackgrounded` defaults to `true`** — set it `false` and
   verify screen-off/background keeps playback alive. This is the single most
   important setting for a music app.
4. Load a FLAC track direct (`/Items/{id}/File?ApiKey=…`) → plays? Album art shows
   (URL with `ApiKey`)?
5. Load an opus track via the `main.m3u8` AAC transcode (fMP4 segments) → plays?
   Try `segmentContainer=ts` as fallback. Note `streamType` behavior
   (BUFFERED vs LIVE) for HLS.
6. `queueLoadItems` with 3+ tracks → natural advance works? Measure the gap between
   tracks; try `preLoadTime` values. **This measurement decides decision point 1.**
7. Lock the phone / background the app for 10+ tracks; then stop casting from the
   Google Home app → what does our session state see?
8. iOS: local-network permission prompt appears; playback survives backgrounding.
9. Hi-res FLAC (24/96+) direct → any dropouts?
10. Android manifest: whatever entries the plugin README requires (its
    troubleshooting section mentions service/meta-data entries). Our manifest
    already has `INTERNET`, `WAKE_LOCK`, `usesCleartextTraffic="true"` — the last
    one matters because cast receivers use self-signed TLS on the LAN.
    **Resolved (2026-12-16, real hardware): this was the blocker** — see
    gotcha #4; both required entries are now in the app manifest.

## Phase 1 — Package + seams

| # | File | Change |
|---|------|--------|
| 1 | `pubspec.yaml` | Add `flutter_chrome_cast: ^2.0.0` (per decision point 3) |
| 2 | New `lib/services/cast/cast_backend.dart` | The interface (below) — plain Dart, no plugin types leak past it |
| 3 | New `lib/services/cast/flutter_chrome_cast_adapter.dart` | **The only file that imports the plugin.** Unverified API names get quarantined here |
| 4 | New `lib/services/cast/cast_service.dart` | Coordination: discovery lifecycle, connect/disconnect, queue push, resume-local-on-disconnect policy |
| 5 | `lib/main.dart` | `GetIt.instance.registerSingleton(CastService())` near the other services (~line 508); init `GoogleCastOptions` with `suspendSessionsWhenBackgrounded: false` |
| 6 | `lib/models/finamp_models.dart` (`FinampSettings`, class spans 358–1125) | Append `@HiveField`s at the end of the class (next free index — verify by grep inside the class): `bool castForceAacTranscode` (default true — safe), maybe `int castPreloadSeconds` |
| 7 | `lib/l10n/app_en.arb` | Cast strings (other locales fall back to English) |

**Landed (2026-12-16):** rows 1–5 are done. Row 1 also required bumping
`permission_handler` `^12.0.0` → `^13.1.1` (transitive requirement of plugin
2.0.0; Finamp's only usage is `Permission.accessMediaLocation.isGranted` at
`downloads_service.dart:441`, which still analyzes clean). iOS got
`NSLocalNetworkUsageDescription` + `_googlecast._tcp` in `NSBonjourServices`
across all three `Info-*.plist` variants (Debug/Profile already had the keys for
the debug observatory — `_googlecast._tcp` was appended to their arrays). Row 5's
plugin init is **lazy** (inside `CastService.ensureReady()`, called when the
device picker opens) rather than at app start, so desktop never touches plugin
statics. Rows 6–7 deferred: Hive-field codegen churn isn't worth it until the
URL builder (phase 2) actually reads those settings; l10n strings come with the
UI (phase 4). Row 1 also forced a build change: `android/build.gradle`'s
`subprojects { afterEvaluate { … } }` block pins every module to
`flutter.compileSdkVersion`, overriding plugin-declared SDKs — and
`permission_handler_android` 14.2.1 references `Manifest.permission.ACCESS_LOCAL_NETWORK`,
which only exists in API 37. That pin is now `compileSdkVersion 37` (verified:
debug APK builds, plugin registers in `GeneratedPluginRegistrant`).

The interface sketch (keep it boring — everything the facade + UI need):

```dart
class CastDevice {
  final String id;
  final String name;
  final String? groupName; // audio groups, future
}

class CastTrack {
  final String contentId;      // maps back to FinampQueueItem
  final Uri url;
  final String contentType;
  final String title;
  final String? artist;
  final String? album;
  final Uri? imageUrl;         // ApiKey-appended, receiver-fetchable
  final Duration? preloadTime;
}

class CastSessionState {
  final String? contentId;     // which queue item is active
  final CastPlayerState state; // idle/buffering/playing/paused
  final Duration position;
  final Duration? duration;
  final int? queueIndex;
  final double? volume;
}

abstract class CastBackend {
  Stream<List<CastDevice>> get devices;
  Stream<CastDevice?> get connectedDevice;
  Stream<CastSessionState> get sessionState;
  Future<void> startDiscovery();
  Future<void> stopDiscovery();
  Future<void> connect(CastDevice device);
  Future<void> disconnect();
  Future<void> loadQueue(List<CastTrack> tracks, {required int startIndex, Duration? startPosition});
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> skipToNext();
  Future<void> skipToPrevious();
  Future<void> setDeviceVolume(double volume); // 0.0–1.0
}
```

## Phase 2 — URL + metadata builders

| # | File | Change |
|---|------|--------|
| 8 | New `lib/services/cast/cast_url_builder.dart` | The codec allowlist + URL construction from the "URL strategy" section; pure functions over `BaseItemDto` |
| 9 | `lib/services/jellyfin_api_helper.dart` | `includeApiKey` flag on `getImageUrl` (line 1241) for cast metadata art |
| 10 | New `lib/services/cast/cast_metadata_builder.dart` | `FinampQueueItem` → `CastTrack` (pull id/codec from `extras["itemJson"]`, exactly like `_queueItemToAudioSource` does) |
| 11 | `test/` | Unit tests: codec matrix (flac direct, opus→aac, 5.1 downmix flag, null mediaStreams → transcode), URL param shapes, image URL auth |

**Landed (2026-12-16):** rows 8–11 done — 15 unit tests green
(`test/cast_url_builder_test.dart`, `test/cast_metadata_builder_test.dart`).
Two findings worth recording:

- `BaseItemDto.mediaStreams` is a **getter over `mediaSources`** (the field was
  removed in favour of `mediaSources.first.mediaStreams`,
  `jellyfin_models.dart:2145`). The builder reads through the getter, and the
  queue's `itemJson` round-trips `mediaSources` via the generated `toJson` —
  verified — so stream info survives into queue items and the direct/transcode
  decision works off real queue data.
- A baseURL with a trailing slash produced `//` in built paths (empty path
  segment). The cast builder filters empty segments; `_trackUri` has the same
  latent quirk and was deliberately left untouched this phase.

The metadata builder's image resolver is injectable (tests run without
GetIt/Hive); the default appends `ApiKey` through the new `getImageUrl` flag
(default `false` — zero behavior change for existing callers).

## Phase 3 — Handler facade (the core integration)

| # | File | Change |
|---|------|--------|
| 12 | `lib/services/music_player_background_task.dart` | Cast mode in the handler |

What "cast mode" means inside the handler:

- **On cast start:** pause the local `_player` (keep the queue intact — the local
  player is the resume point), stop forwarding local player state into
  `mediaItem`/`playbackState`.
- **State mirroring:** feed cast `sessionState` into the handler's own
  `mediaItem`/`playbackState` streams (synthesize `MediaItem` from the cast track's
  metadata; synthesize `PlaybackState` with playing/paused, position, and
  `queueIndex` — note `media_state_stream.dart:39`'s `isCompletedQueue` extension
  reads `playbackState.queueIndex`, and the `queueIndex` getter at
  `music_player_background_task.dart:1512` reads `_player`, so cast mode must
  override it from cast state). Emit a neutral fade direction (fades are local DSP).
- **Command routing:** `play()`, `pause()`, `seekTo()`, `skipToNext()`,
  `skipToPrevious()` check the cast flag first and delegate to `CastService`. This
  is what makes the OS notification, CarPlay, and Android Auto buttons "just work"
  as cast remotes.
- **Queue push:** on connect, `CastService` builds `List<CastTrack>` from
  `QueueService`'s `fullQueue` (`queue_service.dart:42`, `FinampQueueItem` at
  `finamp_models.dart:2480`) and calls `loadQueue(startIndex: currentIndex)`.
  On cast track change, map `contentId` back to the queue item so the UI's
  queue highlight follows.
- **Queue edits while casting** (add/remove/reorder from any screen): the queue
  changed under the receiver — simplest correct v1 behavior is to re-push the whole
  queue on structural edits (`queueLoadItems` again), or mark "queue out of sync —
  re-cast" in the UI. Re-push is fine for music-sized queues; measure in the spike.

**Landed (2026-12-16)** — with these implementation decisions, some of which
narrow the sketch above:

- **Mirroring runs through two channels, not one.** The player screen's metadata
  (art, lyrics, chips, now-playing bar) reads `QueueService.getCurrentTrackStream()`
  — *not* the handler's streams. So: `playbackState` mirroring lives in the handler
  (`emitCastPlaybackState`, driven by `CastService` on receiver status changes),
  and current-track mirroring lives in QueueService (`onCastCurrentTrackChanged`,
  which reuses the normal path's album-art flow). Both channels are fed only
  while `castModeActive`.
- **Cast-mode guards in the handler** (all early-returns, local behavior
  byte-identical when off): command routing in `play`/`pause`/`seek`/
  `skipToNext`/`skipToPrevious`/`stopPlayback`; stale-state guards on the
  `playbackEventStream` forwarder, `refreshPlaybackStateAndMediaNotification`,
  and the sleep-timer `mediaItem` listener (decision 6); `queueIndex` getter
  overridden to the receiver's position.
- **Start order matters** (`CastService.startCasting`): capture index/position →
  pause local player → flip `castModeActive` → push queue. Flipping later would
  make the local pause route to the (empty) cast session.
- **Receiver-side disconnect releases cast mode automatically** (the connection
  stream listener clears the flag), so stopping from Google Home hands control
  back to the phone UI.
- **Queue push uses effective playback order** (shuffle-aware, via
  `sequenceState.sequence` tags + `shuffleIndices`), `startIndex` = current
  playback position, `startPosition` = local position at cast start.
- **Deferred / narrowed vs the sketch:**
  - `_currentQueueIndex` and the handler's `queue` stream are deliberately NOT
    updated while casting (they'd desync from the frozen local player; the normal
    path re-syncs on stop). Consequence: the queue-list highlight during casting
    points at the pre-cast position — right in linear mode (pushed order =
    effective order), wrong in shuffle mode. Acceptable for v1.
  - Android Auto `skipToQueueItem` is not routed to cast (play/pause/skip work
    via the routed commands; AA browsing during cast is niche).
  - Notification controls are minimal (skip / play-pause / skip / stop): shuffle
    and repeat are fixed at push time (the Cast protocol has no queue shuffle),
    `repeatMode: off` means **no auto-wrap at queue end** (Finamp "repeat all"
    is not replicated receiver-side in v1), and the favorite toggle is omitted.
  - No queue re-push on structural edits (v1): the cast queue keeps playing the
    pushed snapshot; re-cast to apply changes.
  - Local player stays paused at its pre-cast position when casting stops;
    resume/position-sync is a phase 5 decision.
- **Watch item for phase 5:** `playback_history_service` listens to the handler's
  `playbackState` (`playback_history_service.dart:77`), so the mirrored cast state
  may *already* drive on-behalf progress reporting (decision 2) — unverified.
  The spike should check whether cast listening shows up in server play history;
  if it does, phase 5 shrinks to cleanup; if it doesn't (gated on local player
  state), phase 5 adds an explicit hook. Don't rely on either until checked.
- **Tests:** 4 new `CastService` tests with a fake backend (connection mirroring,
  receiver-side disconnect release, stopCasting, transport no-op gating) — 19 cast
  tests total, all green. Full-analyzer at baseline; debug APK builds.

## Phase 4 — UI

| # | File | Change |
|---|------|--------|
| 13 | `lib/components/PlayerScreen/` (appbar / `control_area.dart`) | Cast button (Tabler `cast` icon) — visible when a server session exists and not offline |
| 14 | New `lib/components/CastScreen/` or reuse `themed_bottom_sheet.dart` | Device picker sheet: discovered devices, connect state, "Stopping casting" action |
| 15 | `lib/components/now_playing_bar.dart` + player screen | Subtle "casting to <device>" indicator; tapping opens the picker |
| 16 | Volume controls | Disable phone volume slider/boost UI in cast mode (decision point 5) |
| 17 | Gating | Hide cast UI when `isOffline`; disable sleep timer UI in cast mode (decision point 6) |
| 18 | `lib/l10n/app_en.arb` | Remaining strings |

**Landed (2026-12-16):**

- `lib/components/CastScreen/cast_button.dart` — the app bar entry point;
  hidden on desktop, offline, or when unregistered; accent-colored while
  casting (this Tabler version has no `cast_connected` glyph, so color +
  tooltip carry the state).
- `lib/components/CastScreen/cast_device_picker.dart` — modal sheet: live
  device list, connecting progress bar, "Casting to X" + "Stop casting" while
  active, tap-to-connect/switch (`startCasting` tears down a previous session),
  errors surface via snackbar and keep the sheet open; discovery starts on
  open and stops on close (battery); empty state flips from "Scanning…" to
  "No devices found…" after 5 seconds.
- `lib/screens/player_screen.dart` — cast button in both app bar variants'
  `actions` (full-screen + split-screen).
- `lib/menus/track_menu.dart` — sleep timer entry hidden while casting
  (decision 6).
- `lib/l10n/app_en.arb` — six new strings + `flutter gen-l10n`; other locales
  fall back to English until translated.
- **Decision 5 (volume) — corrected 2026-12-20:** the original claim that
  this "needed no code" was wrong on Android: the plugin's
  `physicalVolumeButtonsWillControlDeviceVolume` is an **iOS-only** option
  (the Android native side never reads it), and Android's "automatic"
  volume-key handling requires the sender app's own MediaSession to be
  inactive while casting — Finamp's stays active (it mirrors cast state
  into the notification). Fixed in `MusicPlayerBackgroundTask`: while
  casting, the session is marked REMOTE and volume-key events are forwarded
  to the receiver. See the debug journal below.
- Plain `showModalBottomSheet` instead of `showThemedBottomSheet` — the themed
  sheet's sliver API is built around item menus; the picker is a dynamic list.
  Visual unification is polish, not v1.

**Deferred / discovered:**

- **Now-playing bar indicator (row 15, second half)** — deferred: the bar's
  layout is tight (art + marquee + playlist button) and the player app bar
  button is the standard affordance. Revisit in a polish pass.
- **Discovered: the existing output menu** (`lib/menus/output_menu.dart`,
  opened from the player screen and track menu) already handles AirPlay
  (`flutter_to_airplay`) and an Android OS media-router switcher — whose cast
  icon is *system-level* audio routing, **not** Google Cast; don't conflate the
  two. Future unification point: list Chromecasts alongside AirPlay/output
  devices there. v1 keeps the dedicated app bar flow per plan.
- AirPlay and casting can coexist: casting pauses the local player, so no
  local audio plays through either route while casting.

## Debug journal — first hardware session (2026-12-16/17)

Findings from iterating against the real speaker ("Kitchen speaker 2", K152,
phone on wireless adb, server at 192.168.1.31:8096). Each fix is in the code;
these notes exist so the next session doesn't re-derive them.

1. **Manifest blocker** (gotcha #4): without `OPTIONS_PROVIDER_CLASS_NAME`,
   `CastContext.getSharedInstance` throws and *every cast call silently no-ops*
   — discovery still works (MediaRouter2), session/load "succeed" in ~60ms,
   nothing reaches the speaker. Fixed in `android/app/src/main/AndroidManifest.xml`.
2. **Connect race**: the plugin's `startSessionWithDevice` resolves when the
   session *object* exists, not when the connection is up — hardware logs showed
   queueLoad completing ~0.5s **before** `connectionState` reached `connected`,
   and the receiver got nothing. Fixed: `CastService.waitForConnected()` before
   pushing (8s timeout, fails with a snackbar).
3. **Transport gating**: commands were gated on the *mirrored* connection state;
   a missing state event would silently swallow user input. Now gated on the
   explicit `castModeActive` flag.
4. **Receiver fetch failure (current blocker)**: with a connected session and a
   10-item diagnostic window, the receiver loaded each item (`hasMedia=true`,
   our contentIds echoed back), **failed to fetch each URL after a consistent
   ~3s**, skipped to the next, and ended the window in `idle + idleReason=error`.
   That's a receiver-side network fetch failure, not codec/queue parsing.
5. **Queue size: unproven.** The 334-item run produced zero status events (an
   anomaly — possibly session-rejoin state); the window probe shows the receiver
   processes items one at a time fine. Full-queue push is restored; retest after
   fetching works.
6. **DNS**: `qn.collins-tech.com` is NXDOMAIN on public DNS but resolves via the
   router (192.168.1.1 → 192.168.1.31) — it is *not* tailscale-only (corrected
   after a wrong initial hypothesis; the Mac's 100.100.100.100 resolver was a
   red herring). The phone resolves it fine. Unknown: whether the *speaker*
   uses the router's DNS or hardcoded public DNS. **Pending test: switch Finamp
   to `http://192.168.1.31:8096`** — separates "speaker can't resolve the name"
   from "speaker can't reach the server segment" (guest/IoT VLAN?). The ~3s
   give-up per item fits either a DNS-retry timeout or a dropped connection.
7. **Plugin flaws observed** (matters if we ever fork/patch it):
   - Every media command goes through `currentRemoteMediaClient?.…` — a null
     client silently drops the command while the method channel returns success.
   - No error channel at all; receiver errors surface only as `idleReason` in
     media status.
   - `startSessionWithDevice` = MediaRouter `selectRoute`, not a GMS
     `RemoteControlClient` session launch.
   - `QueueItemsExtensions.fromMap` sets `startTime` via `setPreloadTime`
     (copy-paste bug; we don't send startTime, so it's dormant for us).
   - The 10-item diagnostic window (since reverted) proved useful: keep the
     step/status logging — it's what made this session debuggable.
8. **togglePlayback bypass** (fixed 2026-12-17): `togglePlayback()` chose
   play vs pause from the *local* player's state — frozen at "paused" while
   casting — so the phone's play/pause button could only ever send play.
   Now: cast mode consults the receiver's mirrored state. (`stop()` also got
   a guard — the notification's stop no longer clears the local queue,
   which backs the mirror mapping.)
9. **queueIndex offset fight** (fixed 2026-12-17): the synthesized
   `PlaybackState` carried the receiver's *window-local* queueIndex, but
   QueueService listens to `playbackState` and re-derives `_currentTrack =
   allTracks[queueIndex]` from the *local* queue — so on skip, the contentId
   mirror showed the new track for a moment, then QueueService stomped it
   back to the local track at the window-local index, and the mirror's
   contentId guard blocked re-adoption. Fix: translate to the full-queue
   index. Lesson: **anything fed into the handler's `playbackState` stream is
   interpreted against the local queue by QueueService/history — keep indices
   in full-queue space.**
10. **Receiver queueIndex is broken through the plugin** (worked around
    2026-12-17): hardware logs showed the adapter's `currentItemId →
    queueItems` mapping returning a **constant 1 for every track** (buffering
    events mapped to 0, settled events to 1, regardless of the actual track —
    contentIds were all distinct and correct). That constant poisoned
    QueueService's rebuild (`allTracks[1]` = the same track every time), so
    the UI pinned to one song while the speaker advanced. Fix: **the receiver
    queueIndex no longer feeds UI state at all** — the mirrored
    `PlaybackState.queueIndex` and the handler's `queueIndex` now come from
    the contentId→full-queue-index map (`_castQueueIndexById`), which is
    reliable because we control the contentIds. The plugin's queueItems
    getter remains suspect (possible upstream issue worth reporting).
    Also settled from these logs: the earlier "Carry On vs In the Age"
    order confusion was this same bug — not shuffle (logs show
    `shuffle=false` and the window titles matched the queue list order).

## Debug journal — cast volume fix (2026-12-20)

**Symptom:** hardware volume keys on the phone did nothing while casting —
the speaker's volume never moved.

**Root cause** (confirmed on hardware via `dumpsys media_session` plus
key-event testing): Android routes hardware volume keys to the *active*
MediaSession (google/ExoPlayer#5050; androidx/media#2089). Finamp's
audio_service session stays active while casting — it mirrors cast state
into the notification/lock screen — and is LOCAL-typed, so the keys just
adjusted the phone's `STREAM_MUSIC`, which is silent because the local
player is paused while casting. GMS's `cast_rcn_media_session` (REMOTE-
typed, the one that could carry the keys to the receiver) sat there
`active=false`. Plan decision 5 was wrong twice over: the plugin option it
named is iOS-only (the Android native side reads only `appId` +
`stopCastingOnAppTerminated`), and Android's automatic volume-key handling
assumes the sender app's own session goes inactive while casting — never
t true for Finamp.

**Fix (handler-side only — no plugin or audio_service fork changes):**
while cast mode is active, `MusicPlayerBackgroundTask` marks the
audio_service session REMOTE (`RemoteAndroidPlaybackInfo`, relative, 20
steps = 5% per key press) through the fork's existing `androidPlaybackInfo`
API and forwards the key events through the
`androidAdjustRemoteVolume`/`androidSetRemoteVolume` overrides into
`CastService.setDeviceVolume` (→ `CastSession.setVolume`) — the pattern
Media3 adopted for CastPlayer in 1.8. The local step index is the source of
truth for key presses (receiver status lags a round trip, so reading it per
press would make held keys stick); external changes (Google Home) are
adopted unless they echo our own command. The session flips back to LOCAL
when casting ends.

## Debug journal — cast volume incident + safe redesign (2026-12-20, later)

**The first fix above shipped and blasted the speaker.** Two hardware sessions
showed it: connect → volume keys → speaker jumped to ~95–100% and stayed
there regardless of further presses (Google Home confirmed 95%).

**Root cause (proven from logcat + code):** the handler seeded and adjusted
from `CastSessionState.volume` — but that field is `MediaStatus.getStreamVolume(),`
the *stream (fade) volume*, which is 1.0 by default and has nothing to do with
the speaker's device volume (the plugin's doc-comment calling it device volume
is wrong; the earlier "confirmed" note was never re-verified). So the app
believed the speaker was at 100% at all times: every key press computed its
target from a phantom full-scale index (up → clamp → 100%; down → 95%), and
the echo-detection then re-adopted the phantom 1.0 on every status event,
pinning the commands at 95–100%. A single physical press also arrived as
**four** system volume events in 104ms (captured), multiplying every command.
The plugin's `setDeviceVolume` (`CastSession.setVolume`) was never the problem
— it demonstrably moves the speaker.

**The safe redesign (all rules unit-tested where pure):**

1. **Fresh real reading before every command.** New native channel
   `com.unicornsonlsd.finamp/cast_volume` → `getCastDeviceVolume` reads
   `CastSession.getVolume()` (the real device volume) on demand; the media
   status "volume" field is never used for volume logic again.
2. **Hard cap** (`MusicPlayerBackgroundTask.capAboveGenuine`): no command may
   exceed one step above the speaker's real current volume. Relative moves
   are computed from the fresh reading — 5% (one step) per press in both
   directions — never from a local index. (A 1%-per-press experiment for up
   was tried and reverted the same day.)
3. **Cooldown** (300ms): one physical press = one command = one step, even if
   the system multi-delivers the event.
4. **Conservative start** (`_castVolumeConservativeStart`, user request until
   proven stable): every cast start commands the speaker to the lowest audible
   step (5%); the user raises it manually. Flip the flag to false once stable.
5. **No reading → no command** (dropped + logged); the session stays LOCAL
   (keys stay on the phone) until a real reading arrives.
6. **Logging**: every command logs its trigger, target, and the fresh reading
   (`CastVolume` logger); duplicates show as drops.

Native note: `CastSession` has no connection-state accessor in GMS 21.5.0 —
`getVolume()` throws `IllegalStateException` when disconnected, which the
channel turns into `null`.

**Retest protocol (controlled):** speaker on, capture running, connect →
expect "conservative cast start" log + speaker at 5% → one volume-up press →
expect exactly one "command 10%" log line → verify in Google Home.

## Phase 5 — Reporting + polish

| # | File | Change |
|---|------|--------|
| 19 | `lib/services/cast/cast_service.dart` | On-behalf playback reporting (decision point 2): drive the same `playback_history_service` / `Sessions/Playing` start-progress-stop path from cast status events |
| 20 | Disconnect handling | Cast stopped from the receiver/Google Home → resume local player at the cast position (or prompt; pick one in the spike's feel-test) |
| 21 | `keep_screen_on_helper.dart` | Skip keep-awake while casting (screen content is on the speaker's side) |
| 22 | CarPlay / Android Auto | Manual verification that they show cast state and their controls route through the handler (should be free via phase 3 — verify, don't assume) |
| 23 | Sleep timer | Optionally: timer firing while casting stops the cast session |

**Landed (2026-12-17):**

- **Row 19 (reporting) — satisfied for free, pending visual confirm.** The
  history service listens to the handler's `playbackState` stream — the same
  stream the mirrored state feeds — and indexes `effectiveSequence[queueIndex]`
  for track changes. With the full-queue-index fix, cast track changes and
  position ticks drive the existing Jellyfin reporting path (decision 2's
  on-behalf behavior, no new code). Verify: play a cast track, then check
  Finamp's playback history screen / the server's recently-played.
- **Row 20 (resume on stop) — implemented.** User-initiated stop (picker's
  "Stop casting") resumes local playback at the receiver's current track +
  position (`skipToIndex` → `seek` → `play`, guarded). Receiver-side
  disconnects leave local paused — the user may have stopped for silence.
- **Row 21 (keep-awake) — implemented.** `KeepScreenOnHelper` also listened to
  the mirrored stream; it now treats cast playback as "not playing" so the
  phone screen can sleep while the speaker plays.
- **Row 22 (CarPlay/AA)** — optional manual verification (they should follow
  via the handler/queue; unverified).
- **Row 23 (sleep timer)** — skipped: the timer UI is hidden while casting
  (decision 6) and the handler ignores it; documented as-is.

## Platform setup

- **Android:** add whatever the plugin README requires (spike item 10). No receiver
  application-id meta-data needed for the default receiver. `usesCleartextTraffic`
  is already `true` in the manifest; check `network_security_config.xml` doesn't
  block the LAN receiver endpoints (the Cast SDK handles receiver TLS internally —
  the self-signed-cert caveat belongs to the Linux client we don't use).
- **iOS:** `Info.plist` needs `NSLocalNetworkUsageDescription` and
  `NSBonjourServices` (`_googlecast._tcp`); the plugin adds the GoogleCast pod to
  the existing `ios/Podfile`.
- **F-Droid:** not applicable — personal fork, local install only (decided
  2026-12-16). No flavors or build-ref split needed.

## Testing

- **Unit:** codec allowlist matrix (incl. null/missing mediaStreams → transcode);
  URL param shapes (ApiKey present, forced aac, downmix flag, sample-rate choice);
  image URL auth variant; a fake `CastBackend` driving `CastService` state
  transitions (connect → push → track change → disconnect → resume).
- **Manual matrix:** FLAC direct (art shows); opus → AAC transcode; multichannel
  downmix; queue of 5+ with natural advance + `preLoadTime` gap measurement;
  phone locked/backgrounded through track changes; skip/seek from phone UI,
  notification, CarPlay, Android Auto; stop from Google Home app; offline mode
  hides cast; volume via phone hardware buttons.
- **Build:** `flutter build apk` + `flutter build ipa` (or xcodebuild) with the
  plugin present; F-Droid pipeline check per the decision.

## Footprint

- Phase 0: throwaway, ~1 day.
- Phase 1: 1 dependency, 3 new files, 4 touched files, ~400 lines.
- Phase 2: 2 new files + 1 flag, ~200 lines + tests.
- Phase 3: the risky part — ~150–250 lines inside an already-large handler
  (`music_player_background_task.dart` is the app's most delicate file; the forked
  just_audio/audio_service situation makes regressions there expensive).
- Phase 4: ~200 lines of UI.
- Phase 5: ~100 lines + verification.

Risks, ranked:

1. **Phase 3 regressions** in the handler (notification/CarPlay/AA all hang off it)
   — mitigate by keeping cast mode a strict branch: every cast path early-returns,
   local behavior byte-identical when `!isCasting`.
2. **Plugin bus factor** — mitigated by the `CastBackend` seam (adapter is one file).
3. **Gap quality** — unknown until spike item 6 measures it; could force a
   custom-receiver conversation (scope explosion) or acceptable-as-is.
4. **F-Droid divergence** — moot: personal fork, local install only (decided
   2026-12-16).

## Future / out of scope

- **Custom receiver app** for true gapless + queue control (hosted JS receiver;
  also the only way to get custom HTTP headers per request).
- **Casting downloaded tracks offline** — tiny HTTP server on the phone serving the
  Isar download store over LAN (IP/firewall fragility is why it's not v1).
- **Audio groups / multi-room** — the Cast SDK supports grouping devices; the
  interface's `groupName` leaves room, the UI doesn't yet.
- **AirPlay / DLNA** — different ecosystems. iOS AirPlay may already work
  system-level depending on the audio route handling (`output_route_provider.dart`);
  worth a separate look. `dart_cast` (pure Dart, CASTV2+AirPlay+DLNA) is the package
  to watch if we ever want all three from one codebase.
- **Desktop senders** — the plugin's Linux client is experimental (and the one with
  the self-signed-cert caveat); desktop Finamp keeps local playback only.
