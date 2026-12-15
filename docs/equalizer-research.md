# Adding an Equalizer to Finamp — Feasibility Research

*Researched 2026-12-15 against the `gcstang/finamp` fork at `b239e61f`. No code was modified.*

## Question

Is it possible to add an equalizer (per-band frequency adjustment) to Finamp, and what would it take per platform?

## Verdict at a glance

| Platform | Playback stack | EQ possible? | Why |
|---|---|---|---|
| **Android** | just_audio fork → Media3/ExoPlayer | **Yes — nearly turnkey** | The pinned just_audio dependency already ships a working `AndroidEqualizer`, and Finamp already runs the exact same `AudioPipeline` machinery in production for `AndroidLoudnessEnhancer` (volume normalization). Remaining work is pure Dart: wiring + settings + UI. |
| **iOS** | just_audio → AVPlayer | **No (with current deps)** | just_audio has no released iOS audio-effect support. It's blocked on an incomplete AVAudioEngine rewrite (just_audio #334 / PR #784, open since 2022). Finamp's maintainer confirmed this exact blocker in finamp#453. |
| **macOS** | just_audio → AVFoundation (media_kit disabled here) | **No** | Same AVFoundation path as iOS → same blocker. |
| **Linux / Windows** | just_audio_media_kit → libmpv | **Only with fork work** | just_audio_media_kit ignores the `AudioPipeline` entirely, and mpv has no built-in audio equalizer filter. Could be done via mpv's `lavfi` bridge (FFmpeg filters) + runtime `af` commands, but that needs a patch to the (already-forked) just_audio_media_kit. System-level EQ (PipeWire/easyeffects) is the zero-code alternative. |

Demand for this is real and longstanding: finamp#274 (closed, 2022), **#453 "Feature: EQ?" (open, 2023)**, #1242 "Support system equalizer" (open, 2025), and discussion #1444 "In App Equaliser (Similar Too Apple Music)" (Nov 2025).

---

## 1. How Finamp plays audio today (evidence in-repo)

- `lib/services/music_player_background_task.dart:305-308` — desktop: `JustAudioMediaKit.ensureInitialized(linux: true, windows: true, macOS: false, iOS: false, android: false)`. So **Linux/Windows use mpv** (via `just_audio_media_kit`), everything else uses just_audio's native players.
- `lib/services/music_player_background_task.dart:311-321` — the app already builds an effects pipeline:
  ```dart
  _androidAudioEffects = [];
  _iosAudioEffects = [];
  if (Platform.isAndroid && FinampSettingsHelper.finampSettings.useAndroidGainEffect) {
    _loudnessEnhancerEffect = AndroidLoudnessEnhancer();
    _androidAudioEffects.add(_loudnessEnhancerEffect!);
  }
  ...
  _audioPipeline = AudioPipeline(
    androidAudioEffects: _androidAudioEffects,
    darwinAudioEffects: _iosAudioEffects,   // always empty today
  );
  ```
- `music_player_background_task.dart:420` — the pipeline is passed to the player: `AudioPlayer(..., audioPipeline: _audioPipeline)`.
- `music_player_background_task.dart:434` — maintainer comment: *"calculate base volume gain for iOS as a linear factor, because just_audio doesn't yet support AudioEffect on iOS"*.
- `music_player_background_task.dart:425-433` — existing defensive pattern: `AndroidLoudnessEnhancer` is wrapped in try/catch because some devices crash it (finamp#1343), and the feature is permanently disabled on failure. An EQ would need the same treatment.
- `android/app/src/main/kotlin/com/unicornsonlsd/finamp/MainActivity.kt` — has MethodChannels for certs/downloads/output-switcher/theme, but **none of this is needed for an EQ**: just_audio owns the player and its audio session natively.

The dependency (`pubspec.yaml`): `just_audio` from `finamp-app/just_audio` @ `10f7a32c` — a fork of `LennartEnns/just_audio_fork` on version **0.10.6**, carrying Media3/ExoPlayer 1.11 ("Switch to exoplayer 1.11.0", commit `34c0df5`). The pubspec TODO says: switch back to official just_audio once [ryanheise/just_audio#1555](https://github.com/ryanheise/just_audio/pull/1555) merges — **that PR is still open** (opened 2025-09-29; a Finamp maintainer confirmed the fix works in jmshrv/finamp#1442 on 2025-11-04).

## 2. Android: the easy path — support already exists in the dependency

### What just_audio already provides

The pinned fork (and upstream just_audio generally) ships a complete Android equalizer API. Verified in the exact pinned checkout (`~/.pub-cache/git/just_audio-10f7a32c.../just_audio`):

- **Dart API** (`lib/just_audio.dart`):
  - `AudioPipeline` (line 4317) — `androidAudioEffects` / `darwinAudioEffects` lists, attached via `AudioPlayer(audioPipeline: ...)`.
  - `AndroidEqualizer extends AudioEffect with AndroidAudioEffect` (line 4523) — `setEnabled()`, `enabledStream`, and a `parameters` future exposing `minDecibels`, `maxDecibels`, and `bands` (each band: `centerFrequency`, `level`).
  - `AndroidEqualizerBand.setGain(double)` (line ~4462) — per-band gain in dB.
- **Native side** (`android/.../AudioPlayer.java`):
  - `decodeAudioEffect` (line 705) handles `"AndroidEqualizer"` → `new Equalizer(0, audioSessionId)` (line 717).
  - The audio session ID comes from ExoPlayer/Media3 via `Player.Listener.onAudioSessionIdChanged` (line 239), so **the effect attaches to Finamp's own playback session** — it only EQs Finamp, not the whole device.
  - Method-channel handlers for `audioEffectSetEnabled`, `androidEqualizerGetParameters`, `androidEqualizerBandSetGain` (lines 538-549), and state is re-attached when the session changes or after `stop()`.
- **Official example**: `just_audio/example/lib/example_effects.dart` — a full `EqualizerControls` slider UI + `AudioPipeline` setup, ready to adapt.

### This is not fork-only magic

- The audio-effects API landed in **upstream just_audio 0.8.0** (June 2021) — fork CHANGELOG: *"0.8.0 — Add audio effects: AndroidLoudnessEnhancer, AndroidEqualizer"*; *"0.9.8 — Fix bug restoring AndroidEqualizer state after stop"*. Upstream issue [#398 "Generalised API for audio effects"](https://github.com/ryanheise/just_audio/issues/398) was closed completed by ryanheise; issue [#147 "Equalizer"](https://github.com/ryanheise/just_audio/issues/147) notes: *"the Android side is now implemented in the class AndroidEqualizer"*.
- I checked the **upstream `minor` branch** `AudioPlayer.java` directly: `case "AndroidEqualizer":` and `onAudioSessionIdChanged` are both still there. So when Finamp eventually switches back to official just_audio (after #1555 merges), **the EQ path survives**.

### Android platform API facts

From [developer.android.com/reference/android/media/audiofx/Equalizer](https://developer.android.com/reference/android/media/audiofx/Equalizer):

- `Equalizer(int priority, int audioSession)` attaches to "the MediaPlayer or AudioTrack in the same audio session". Attaching to the global mix (session 0) is **deprecated** — the fork's `new Equalizer(0, audioSessionId)` uses priority 0 + the real session ID, i.e. the correct, non-deprecated usage.
- **Band count and gain range are device-dependent**: `getNumberOfBands()`, `getBandLevelRange()` (millibels), `getCenterFreq()` (millihertz). Typical devices expose ~5 bands and roughly ±15 dB, but the UI must read the actual values (just_audio's `parameters` future does exactly this).
- The constructor **throws** (`IllegalArgumentException` / `IllegalStateException` / `RuntimeException` / `UnsupportedOperationException`) on devices without an equalizer engine → must catch and degrade gracefully, exactly like the existing LoudnessEnhancer handling.
- Native **presets** exist (`getNumberOfPresets()`, `usePreset()`, `getPresetName()`) but just_audio does **not** expose them — only per-band gain. Presets can be emulated in Dart (fixed band-gain maps), or a tiny fork patch could expose `usePreset`.

### What implementing it would actually take (Dart-only)

1. **Wire the effect** in `MusicPlayerBackgroundTask` (~lines 311-321): create `AndroidEqualizer()` (Android-only), add it to `_androidAudioEffects` before the `AudioPlayer` is constructed at line 420.
2. **Persist settings**: add fields next to the existing `useAndroidGainEffect` / `volumeNormalizationActive` in `lib/services/finamp_settings_helper.dart` (Hive): e.g. `equalizerEnabled` (bool) + `equalizerBandGains` (list/map of dB per band).
3. **Apply on startup/track change**: await `equalizer.parameters`, clamp saved gains to the device's range, `setGain()` per band, `setEnabled()` from settings. (Re-attachment across stop/session changes is already handled by the dependency.)
4. **UI**: a screen with vertical sliders — band count/labels come from `parameters` (dynamic), plus an on/off switch and preset buttons. Fits the existing `lib/screens/*_settings_screen.dart` pattern; entry point could be the now-playing menu or settings.
5. **Graceful fallback**: try/catch around activation → disable + snackbar on unsupported devices (same pattern as lines 425-433).

**Effort: small-to-medium** — roughly a day or two of focused work for a solid Android-only EQ. No native code, no new dependencies, no server changes.

### Android caveats

- **Per-app only.** This EQs Finamp's audio session, not the system (unlike OEM system EQs or the "system equalizer" idea in finamp#1242 — that's device/OEM territory and out of an app's control).
- **Device variance**: 5 bands ±15 dB is typical, not guaranteed. Persisted presets/gains must be clamped per device.
- **Audio offload**: Finamp has a `forceAudioOffloadingOnAndroid` setting (default off). Hardware offload may bypass or conflict with session-attached effects — needs a test-matrix pass (offload on/off × EQ on/off).
- **Coexistence**: LoudnessEnhancer (volume normalization) and Equalizer can sit in the same pipeline simultaneously — no conflict.
- **Bluetooth**: fine — effects are processed client-side before encoding.

## 3. iOS / macOS: blocked upstream

- just_audio ships **no iOS audio effects**: the fork's `darwin/` sources contain no effect code, Finamp's `_iosAudioEffects` is always empty, and the code comment at `music_player_background_task.dart:434` says so explicitly.
- Finamp maintainer on [#453](https://github.com/UnicornsOnLSD/finamp/issues/453) (2023-05-29): *"`just_audio` ... only supports audio effects on Android. ... On iOS, this PR needs to be completed on the plugin: [ryanheise/just_audio#784](https://github.com/ryanheise/just_audio/pull/784)"*.
- **PR #784** ("Swift implementation (IOS Equalizer)", by SimoneBressan) is **still open since 2022-07-28**: +14,338/−2,966 across 250 files — a full rewrite of the darwin side from Objective-C to Swift on top of the [#334 "Rewrite iOS implementation based on AVAudioEngine"](https://github.com/ryanheise/just_audio/issues/334) effort. Its own feature checklist has gaps (`stop`, `setPitch`, `shuffle`, assets, etc.), and 2024 comments are people bumping it for Finamp. ryanheise on #147 (2021): *"This is not going to be an easy task... I wouldn't expect results soon."* Five years on, it's still not merged.
- **Why iOS is structurally hard**: third-party apps can't tap AVPlayer's audio output. An EQ requires replacing the playback engine with a custom AVAudioEngine pipeline (decode → process → output) — which is exactly what #784 does. Finamp leans heavily on the AVPlayer-based darwin behavior (CarPlay, audio_service integration, gapless), so swapping that stack underneath Finamp would be high-risk.
- **macOS**: Finamp disables media_kit on macOS (`music_player_background_task.dart:308`), so it uses the same AVFoundation path → same blocker.

**Options for Apple platforms:**
1. **Ship Android-only** (recommended; matches how the maintainer framed #453). Gate the UI on `Platform.isAndroid`.
2. Track or contribute to just_audio #784/#334 — the "right" fix, but timeline is unknown.
3. Point the iOS build at the #784 fork branch (`Kuama-IT/just_audio` @ `swift_implementation`) — possible on paper, but adopting a half-merged rewrite of the entire darwin player into Finamp is a big, risky bet.

## 4. Desktop Linux/Windows (mpv): possible, but needs fork work

- `just_audio_media_kit` has **no** `AudioPipeline`/`AudioEffect` handling at all (grep of its `lib/` is empty) — Android-style effects are simply ignored on desktop.
- **mpv has no built-in audio equalizer filter.** Its manual's audio-filter chain covers `format`, `lavcresample`, `lavfi`, `pan`, `scaletempo`/`scaletempo2`, `lavfi-tempo`, `rubberband`, `vectorscope` — no `equalizer` (I searched the full manual; "equalizer" only appears for *video*).
- The route that exists:
  - mpv's **`lavfi` bridge** loads FFmpeg libavfilter audio filters (FFmpeg ships `equalizer` — single-band peaking — and `firequalizer` — a multi-band FIR EQ; an N-band EQ = chained `equalizer` filters or one `firequalizer`).
  - mpv supports **runtime filter-chain changes** via the `af <set|add|remove|toggle> <value>` command and the `--af` list-option operations.
  - media_kit's `NativePlayer.setProperty` is already used internally by just_audio_media_kit (`mediakit_player.dart:127-136`: `prefetch-playlist`, `tls-cert-file`, `tls-key-file`, `ao=null`), and just_audio_media_kit already has a `setProperty` helper (`lib/src/set_property.dart`).
- So: a **small patch to the already-forked just_audio_media_kit** could expose EQ control (set the `af` chain at init + update it when the user moves sliders). **Caveat to verify first:** whether the libmpv binaries bundled by `media_kit_libs_linux`/`media_kit_libs_windows_audio` include libavfilter.
- Zero-code alternative on Linux: system-level EQ (PipeWire + easyeffects). Windows has no standard per-app EQ API (OEM audio drivers vary).
- macOS is not covered here (see §3).

## 5. Alternatives considered and rejected

- **Custom MethodChannel in `MainActivity.kt`** (attach `android.media.audiofx.Equalizer` via `AudioManager.getActivePlaybackConfigurations()`): works in principle, but unnecessary — just_audio already owns the player's session ID and the effect lifecycle (including re-attach after stop). Only worth it if you later need native presets or effects just_audio doesn't wrap.
- **Jellyfin server-side EQ (FFmpeg transcode filters)**: theoretically possible, but Jellyfin exposes no per-client custom audio filters, it would force transcoding (breaking direct play and downloads), and EQ is a per-device listening preference. Not a practical path. (Note: Finamp's existing volume normalization/ReplayGain is a *gain* feature, already implemented — it is not an EQ.)
- **External system-wide EQ apps** (the ask in finamp#1242, e.g. Poweramp Equalizer): that's OEM/system territory; Finamp cannot apply effects to other apps' sessions, and no in-app work would make that possible.

## 6. Prior art & demand (issue trail)

| Where | What | State |
|---|---|---|
| [finamp#274](https://github.com/finamp-app/finamp/issues/274) | ".lrc files + Equalizer" — EQ was deferred as dependent on just_audio#147 | closed (not planned) 2023-05-29, EQ split to #453 |
| [finamp#453](https://github.com/UnicornsOnLSD/finamp/issues/453) | "Feature: EQ?" — maintainer: Android supported via just_audio AudioEffect; iOS blocked on just_audio#784 | **open** |
| [finamp#1242](https://github.com/UnicornsOnLSD/finamp/issues/1242) | "Support system equalizer" (Poweramp Equalizer-style) | open |
| [finamp discussion #1444](https://github.com/UnicornsOnLSD/finamp/discussions/1444) | "In App Equaliser (Similar Too Apple Music)" — band control or presets | Nov 2025, no maintainer reply at research time |
| [just_audio#147](https://github.com/ryanheise/just_audio/issues/147) | "Equalizer" — Android done (0.8.0), iOS = WIP AVAudioEngine work | open, labeled "2 fixing" |
| [just_audio#398](https://github.com/ryanheise/just_audio/issues/398) | "Generalised API for audio effects" — the API that shipped | closed (completed) 2021 |
| [just_audio#784](https://github.com/ryanheise/just_audio/pull/784) | iOS equalizer via Swift/AVAudioEngine rewrite | **open since 2022-07**, incomplete |
| [just_audio#334](https://github.com/ryanheise/just_audio/issues/334) | AVAudioEngine-based iOS rewrite (prerequisite for iOS EQ) | open |
| [just_audio#1555](https://github.com/ryanheise/just_audio/pull/1555) | Shuffle-order fix gating Finamp's return to official just_audio | open (Finamp-verified fix, awaiting merge) |

## 7. Recommended path (if/when implemented)

1. **Android-only in-app EQ** using the existing `AndroidEqualizer`:
   - settings (enabled + per-band dB) → `MusicPlayerBackgroundTask` wiring → dynamic slider UI → Dart-side presets → graceful fallback on unsupported devices.
   - Test matrix: offload on/off, LoudnessEnhancer on/off, Bluetooth, device with few bands, app restart / track change / stop-resume.
2. **Gate the UI** on `Platform.isAndroid`; on iOS/macOS/desktop either hide it or show a "not supported on this platform" note (honest, and matches the maintainer's framing in #453).
3. **Desktop later** (optional): patch the just_audio_media_kit fork to drive mpv's `lavfi` filters via `af` commands — verify libavfilter is in the bundled libmpv first.
4. **iOS only when** just_audio#784/#334 actually lands upstream — don't fork the rewrite into Finamp unless it's genuinely finished.

## Sources

- In-repo (fork @ `b239e61f`): `pubspec.yaml`, `lib/services/music_player_background_task.dart`, `lib/services/finamp_settings_helper.dart`, `android/app/src/main/kotlin/com/unicornsonlsd/finamp/MainActivity.kt`
- Pinned just_audio fork checkout: `~/.pub-cache/git/just_audio-10f7a32c85cc07e6669a18263aaf8d1153b2ba31/` (`just_audio/lib/just_audio.dart`, `.../android/src/main/java/com/ryanheise/just_audio/AudioPlayer.java`, `CHANGELOG.md`, `example/lib/example_effects.dart`)
- `just_audio_media_kit` checkout: `~/.pub-cache/git/just_audio_media_kit-8359da2.../lib/` and `media-kit-9659892.../`
- [developer.android.com — Equalizer](https://developer.android.com/reference/android/media/audiofx/Equalizer)
- [mpv manual](https://mpv.io/manual/master/) (audio filter chain, `af` command, object-settings lists)
- GitHub: ryanheise/just_audio #147, #398, #334, #784, #1555; UnicornsOnLSD/finamp #274, #453, #1242, discussion #1444
- FFmpeg filters documentation (`equalizer`, `firequalizer`) — ffmpeg.org/ffmpeg-filters.html
