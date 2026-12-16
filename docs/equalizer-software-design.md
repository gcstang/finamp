# Finamp Equalizer — 10-Band Software EQ Design

*Companion to `docs/equalizer-research.md` (platform-EQ research) and `docs/equalizer-implementation-plan.md` (the shipped platform-EQ implementation). Design only — no code modified yet.*

## 1. Problem

The shipped equalizer renders whatever bands the device's **system** equalizer
reports (`android.media.audiofx.Equalizer` via just_audio's `AndroidEqualizer`).
That count is OEM-defined and often small. Measured on the test device
(Pixel 5a, Android 14): the system EQ (NXP Software Ltd. effect) has **5
bands** — 60 / 230 / 910 / 3600 / 14000 Hz, ±15 dB range. Verified empirically
by creating an `Equalizer` on-device and reading `getNumberOfBands()`.

Musicolet, by contrast, shows 10 bands by default. Its APK decompilation shows
why: it does **not** use the system equalizer by default. It runs its own
software EQ in `lib_musicolet.so` ("NATIVEX" engine) — setting `EQNB_`
defaults to 10 bands at ISO ⅓-octave spacing (31.5 Hz – 16 kHz), with the
platform `Equalizer` only used if the user explicitly opts in.

Goal: give Finamp the same kind of control — a fixed, device-independent
10-band EQ — without depending on the OEM.

## 2. Goals / non-goals

**Goals**

- 10-band graphic EQ at ISO ⅓-octave centers (31.5, 63, 125, 250, 500, 1k,
  2k, 4k, 8k, 16k Hz), same layout as Musicolet/Poweramp.
- Identical band layout on every Android device (no OEM variance).
- Reuse the existing equalizer UI, preset system, and settings plumbing as
  much as possible.
- Keep the just_audio fork divergence small and ideally upstreamable.

**Non-goals (v1)**

- iOS/macOS/desktop (the settings UI already gates on `Platform.isAndroid`;
  other platforms keep showing "not available on this platform").
- Per-device/per-output routing, custom band counts (3/5/15/31 like
  Musicolet), preamp/limiter — possible later adds, not v1.
- Changing the system-EQ path; it stays available as an alternative engine.

## 3. Current architecture (what we build on)

- `lib/services/music_player_background_task.dart` creates just_audio's
  `AndroidEqualizer` unconditionally on Android and, once parameters resolve,
  publishes bands/range into `EqualizerState` (`lib/services/equalizer_state.dart`).
- `lib/components/EqualizerSettingsScreen/equalizer_band_controls.dart`
  renders **one slider per band in `state.bands`** — nothing is hardcoded, so
  a 10-band source needs no UI change.
- `lib/utils/equalizer_presets.dart` defines presets as **curves**
  (control points, log-frequency interpolation via `gainAtFrequency()`),
  explicitly designed to adapt to any band layout. The existing presets work
  on a 10-band layout unchanged.
- Settings: `equalizerEnabled` (Hive 167), `equalizerBandGains` (168,
  variable-length list), `equalizerActivePresetId` (170). Highest field in
  use today: **171**.
- The just_audio fork (pinned `10f7a32c`) already customizes ExoPlayer:
  `AudioPlayer.ensurePlayerInitialized()` builds a custom `RenderersFactory`
  (wraps `DefaultRenderersFactory`, appends an `ObserverRenderer`) and applies
  `AudioOffloadPreferences`. Gain updates and parameters already travel over
  the plugin's method channel (`androidEqualizerBandSetGain`,
  `androidEqualizerGetParameters`).
- The fork pins **Media3 1.11.0** (`just_audio/android/build.gradle`).

## 4. Options considered

| Option | Verdict |
|---|---|
| More bands from the system EQ | Impossible — OEM-defined; 5 on the test device. |
| Multiple `Equalizer` instances | Same effect library behind them; same band count. |
| Process PCM in Dart | No PCM access; decoding happens inside ExoPlayer. |
| Adopt an OSS EQ library | Possible, but a ~100-line biquad chain is easier to own and audit than an unmaintained dependency. |
| **ExoPlayer `AudioProcessor` with our own DSP** | **Chosen.** Runs inside the decode chain, device-independent, small surface area. |

## 5. Proposed design

### 5.1 Processing location

Media3's `AudioProcessor` (interface verified in 1.11.0:
`configure(AudioFormat)` / `queueInput(ByteBuffer)` / `getOutput()` /
`flush()` / `reset()`) runs inside `DefaultAudioSink`, after decode, before
AudioTrack:

```
decoder → [10-band EQ AudioProcessor] → AudioSink → AudioTrack → session effects → speaker
```

Integration point (verified against the 1.11.0 artifact):
`DefaultRenderersFactory.buildAudioSink(Context, boolean, boolean)` is
**protected** and overridable, and `DefaultAudioSink.Builder.setAudioProcessors(AudioProcessor[])`
is **public**. The fork subclasses `DefaultRenderersFactory` (it already owns
a custom `RenderersFactory`), overrides `buildAudioSink`, and injects the
processor via the builder.

### 5.2 Where the code lives

Keep the fork thin:

- **just_audio fork**: a small generic hook — let the embedder register
  `AudioProcessor.Factory`s before platform activation, in the same style as
  the existing `setAudioOffloadPreferences` method-channel call. Small,
  generic, plausibly upstreamable.
- **finamp repo**: the EQ itself (processor + DSP) as its own Android library
  module under `android/`. Fork stays thin; EQ stays ours.

### 5.3 DSP

- **10 peaking biquads** (RBJ "audio EQ cookbook" coefficients), one per band,
  Q ≈ 4.32 (standard ⅓-octave bandwidth), centers as in §2.
- **Pure Kotlin.** Order of magnitude: 10 bands × 2 ch × 48 kHz × ~6 flops ≈
  6 Mflop/s — negligible. Musicolet went native because Poweramp shares one
  engine across everything; we have no such constraint. NDK only if profiling
  ever demands it.
- Coefficients recompute on gain change (thread-safe: publish an immutable
  coefficient snapshot the playback thread reads) and on `configure()` when
  the sample rate changes.
- Gain range: ±15 dB to match the system EQ (open question §8.2). Boosts can
  push the summed signal past 0 dBFS; how to manage that (preamp headroom
  vs limiter) is open question §8.5. Finamp's subtractive preset design
  already mitigates the common case.

### 5.4 Parameter plumbing

Mirror the existing platform-EQ channel 1:1 so the Dart side barely notices
the difference:

- **Parameters out**: 10 fixed bands with our center frequencies, min/max dB —
  same shape as `AndroidEqualizerParameters`.
- **Gains in**: per-band set-gain calls, same shape as
  `androidEqualizerBandSetGain`.

### 5.5 Dart-side changes

- `EqualizerState` gains a **source** concept (`system` | `software`) since
  both engines can now exist; `_initEqualizer` picks one per settings.
- Band UI: **no change** (it already iterates `state.bands`).
- Presets: **no change** (curve interpolation adapts to the 10-band centers).
  Note: `equalizer-preset-research.md` reference curves use the Winamp/VLC
  10-band layout (60/170/310/…); they interpolate onto ISO centers fine —
  that's exactly why presets were made curve-based.
- Settings: one new Hive field, `@HiveField(172)` (next free after 171):
  EQ engine choice. `equalizerBandGains` is already a variable-length list,
  so 5↔10 band switching needs no migration.

### 5.6 Engine choice / default policy

Two candidate defaults (decision needed, §8):

1. **Opt-in**: system EQ stays default; "10-band EQ" is a settings toggle.
   Conservative, no behavior change for existing users.
2. **Auto**: use the software EQ whenever the device's system EQ reports
   fewer than 10 bands. Finamp would then show 10 bands on the Pixel 5a by
   default — likely what users expect after seeing players like Musicolet —
   at a battery cost they didn't ask for (see §6).

## 6. The real cost: audio offload

Finamp has `forceAudioOffloadingOnAndroid`
(`music_player_background_task.dart:405-408`). Offloaded playback sends
compressed data to the DSP and **bypasses PCM processing entirely** — a
software EQ forces PCM output, so **offload must be disabled while the
software EQ is active**. The settings UI needs a coherent story: enabling the
software EQ disables (or warns about) offload, and vice versa. Expect a few
percent battery on long sessions; CPU itself is negligible.

## 7. Edge cases

- **Flush vs reset**: reset filter state on `reset()`; across plain `flush()`
  (seek) keep state to avoid clicks — verify both on-device.
- **Track/stream changes**: `configure()` re-runs; coefficients recompute for
  the new sample rate. Verify gapless transitions.
- **Codec/output switches** (BT ↔ wired): irrelevant to us — we're
  pre-AudioTrack. (An advantage over session effects.)
- **Volume boost (loudness enhancer)**: separate session effect, coexists
  fine; combined boost can clip (see §5.3 limiter note).
- **Unsupported/failed creation**: the software EQ can't fail the way the
  platform effect can (no OEM engine involved), but keep the
  `_equalizerUnsupported`-style guard pattern for symmetry.

## 8. Open questions

1. Default policy: opt-in vs auto-switch (§5.6).
2. Gain range ±15 dB (match system EQ) vs ±12 dB (common software EQ)?
3. Keep the system-EQ engine selectable at all, or replace it when software
   EQ ships? (Recommendation: keep both selectable — some users prefer the
   OEM's tuning and the battery profile.)
4. Upstream the fork's processor hook to just_audio, or maintain locally?
   (Precedent: PR #1555 is already pending upstream.)
5. Headroom management for boosts. Pushing bands positive can take the
   summed signal past 0 dBFS (digital clipping) on already-loud masters.
   Musicolet's answer: detect excessive positive gain, automatically
   suppress the other bands, and show a warning dialog recommending
   ≥5 dB of preamp headroom. Options for us: a user-controllable preamp
   slider (transparent; matches the advice in that dialog), a soft
   limiter / automatic gain reduction (musical but opaque — "why did my
   EQ change by itself?"), or both. Leaning toward shipping the preamp
   first and adding a limiter if users ask. Note this is software-EQ-only:
   the platform Equalizer path is a black box with no pre-EQ gain control,
   so nothing can be done there — the device's own level management (e.g.
   the NXP effect's "volume mgmt") is the only protection on that path.

## 9. Testing

- **Unit**: coefficient math + frequency response (sine sweep through the
  processor, measure gain at each center frequency). Catches most bugs without
  a device.
- **Manual A/B** against Musicolet on the Pixel 5a.
- **Battery sanity**: long-session playback with EQ on / offload forced off
  (`batterystats` or AccuBattery).

## 10. Effort

Rough: DSP + processor 2–3 days, fork hook + channel plumbing 1–2 days,
settings/UI integration + edge cases 2 days, testing/polish 2 days.
**≈ 1 week of focused work.** Riskiest part (the `buildAudioSink` override)
is confirmed feasible against the exact Media3 version in use.
