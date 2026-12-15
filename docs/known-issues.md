# Known Issues — notes from local work

Notes on latent/known issues found while working in this fork. Not filed upstream yet.

## 1. The LoudnessEnhancer #1343 workaround is doubly broken

**Location:** `lib/services/music_player_background_task.dart` — the constructor's try/catch around `_loudnessEnhancerEffect?.setEnabled(...)` / `setTargetGain(...)` (the workaround for UnicornsOnLSD/finamp#1343; ~lines 424-433 on the `feature/equalizer` branch).

**Background (#1343, still open):** on some devices — Lenovo Legion Y700 2025 and Xiaoxin Pad Pro, whose audio framework has the Dolby Atmos overlay hooking app sessions and does not properly implement the gain effect — playback fails with:

> `PlatformException(error, setParameter() called on uninitialized AudioEffect., null, java.lang.IllegalStateException: setParameter() called on uninitialized AudioEffect.`

The maintainer confirmed those devices/OSs "don't implement the gain effect that's used for volume normalization" and stated (2025-09-23) the need for "some better error handling for detecting and avoid this specific issue, ideally without causing the Volume Normalization toggle to require an app restart."

**The workaround has two flaws:**

1. **The catch cannot fire for the actual failure.** `setEnabled`/`setTargetGain` are async platform calls, and #1343's error arrives as an *asynchronous* `PlatformException` (a Future error). The synchronous `try { ... } catch (_) { ... }` around the un-awaited calls never catches it — the error becomes an unhandled async exception, and the workaround body (snackbar + `FinampSetters.setUseAndroidGainEffect(false)`) never runs.
2. **If the catch ever fired, its body would throw.** `_loudnessEnhancerEffect = null;` reassigns a `late final` field that was already assigned. Dart allows the assignment site at compile time for fields, but re-assigning an already-initialized `late final` field throws `LateInitializationError` *at runtime* (verified against the Dart SDK, 2026-12-15, minimal repro). So a fired catch would crash the constructor instead of recovering.

**Suggested fix:**
- Await the effect calls inside the try (or attach `.catchError`) so the handler actually sees the PlatformException.
- Don't reassign the `late final` field — use a separate `bool _loudnessEnhancerUnsupported` flag instead (the equalizer code on `feature/equalizer` already follows this pattern).
- Detect the failure at enable/first-gain time and disable the effect + inform the user without requiring an app restart (the maintainer's stated goal).

**Relation to the equalizer work:** the equalizer implementation on `feature/equalizer` deliberately avoids both flaws (awaits inside try/catch; no field reassignment; `_equalizerUnsupported` flag + `EqualizerState.markUnsupported()`). Residual risk on #1343-type devices: if the native `Equalizer` *constructor* itself threw inside ExoPlayer's `onAudioSessionIdChanged` (rather than failing later at `setParameter`), the error would not surface through the Dart-side await. #1343's logs indicate the failure happens at `setParameter` time (which the current catch covers), but a pre-check of effect availability via a small MethodChannel (`AudioEffect.queryEffects()`) before adding the effect to the pipeline would close the gap entirely if such devices show up in EQ testing.
