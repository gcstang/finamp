# Equalizer Preset Research — Reference Curves vs. Finamp's Presets

*Researched 2026-12-15. No code modified. Companion to `equalizer-research.md` and `equalizer-implementation-plan.md`.*

## Question

How do Finamp's seven presets (Rock, Dance, Flat, Folk, Normal, Pop, Classical) compare against documented/reference genre EQ curves from established players?

## Methodology

- **Reference curves** use the classic 10-band layout shared by Winamp/VLC/Melodia: 60, 170, 310, 600, 1k, 3k, 6k, 12k, 14k, 16k Hz.
- **Comparison frequency**: our device's five bands — 60, 230, 910, 3.6k, 14k Hz. Every curve (ours and references) is evaluated at these frequencies by log-frequency linear interpolation with endpoint clamping — the same math our implementation uses.
- **Level normalization**: all curves are shifted so their **peak = 0 dB** (subtractive form), making shapes directly comparable regardless of each source's boost-style absolute levels. Our presets are already subtractive by design.
- **Preamp conventions noted but excluded from shape comparison**: VLC ships a per-preset `f_preamp` (positive, legacy values — e.g. "flat" = 12.0), while the Winamp/Audacious lineage uses a *negative* preamp as clipping headroom (e.g. Rock = −10.08). Both are level-management artifacts; the band values carry the curve shape.

## Sources (4)

1. **VLC media player source** — `modules/audio_filter/equalizer_presets.h` (videolan/vlc). Primary: the exact values VLC ships, 18 genre presets on the 10-band table. https://github.com/videolan/vlc/blob/master/modules/audio_filter/equalizer_presets.h
2. **Original Winamp presets** — exported via XMMS/Audacious (`eq.preset`, redmine.audacious-media-player.org attachment 914; original binary preserved at github.com/schollz/Winamp-Original-Presets). The historical canon VLC's presets descend from; values match VLC's shape (integer-rounded).
3. **Melodia music player** — `Melodia/Services/EqualizerPresets.cs` (kimpacific/Melodia). Primary: a modern open-source player's genre presets on the same 10-band layout; includes Acoustic/Jazz/Hip-Hop/Electronic beyond the Winamp canon. https://github.com/kimpacific/Melodia/blob/main/Melodia/Services/EqualizerPresets.cs
4. **Equalizer APO guide** — "Music settings: genre presets and V-shape" (equalizer-apo.app, checked against APO 1.4.2). Expert-curated: re-publishes VLC's values as GraphicEQ lines with per-genre reasoning, a V-shape starting point, and tuning advice. https://equalizer-apo.app/presets/equalizer-apo-music/

## Comparison (normalized to peak = 0 dB, at 60 / 230 / 910 / 3.6k / 14k Hz)

### Rock
| Curve | 60 | 230 | 910 | 3.6k | 14k | max dev vs ours |
|---|---|---|---|---|---|---|
| **Ours** | 0.0 | −2.4 | −4.1 | −1.5 | −0.9 | — |
| VLC / Winamp | −3.2 | −11.6 | −15.3 | −5.9 | 0.0 | 11.2 dB |
| Melodia | 0.0 | −1.5 | −5.6 | −5.2 | −1.0 | 3.7 dB |

### Dance
| Curve | 60 | 230 | 910 | 3.6k | 14k | max dev vs ours |
|---|---|---|---|---|---|---|
| **Ours** | 0.0 | −3.3 | −4.5 | −2.4 | −1.1 | — |
| VLC / Winamp | 0.0 | −4.8 | −9.6 | −15.6 | −9.6 | 13.2 dB |
| Melodia | 0.0 | −2.0 | −6.0 | −8.3 | −6.0 | 5.9 dB |

### Pop
| Curve | 60 | 230 | 910 | 3.6k | 14k | max dev vs ours |
|---|---|---|---|---|---|---|
| **Ours** | −0.9 | −1.9 | −2.9 | **0.0** | −0.8 | — |
| VLC / Winamp | −7.6 | 0.0 | 0.0 | −6.7 | −7.6 | 6.8 dB |
| Melodia | −4.4 | −0.4 | 0.0 | −3.6 | −4.4 | 3.6 dB |

### Classical
| Curve | 60 | 230 | 910 | 3.6k | 14k | max dev vs ours |
|---|---|---|---|---|---|---|
| **Ours** | −0.8 | −1.7 | −1.8 | −1.3 | **0.0** | — |
| VLC / Winamp | 0.0 | 0.0 | 0.0 | −1.9 | −7.2 | 7.2 dB |
| Melodia | 0.0 | −1.5 | −3.0 | −3.3 | −5.0 | 5.0 dB |

### Flat
All four sources and ours: **0.0 everywhere — exact agreement.**

### Folk (no direct reference; nearest proxies)
| Curve | 60 | 230 | 910 | 3.6k | 14k | max dev vs ours |
|---|---|---|---|---|---|---|
| **Ours** | −0.9 | 0.0 | −0.5 | −1.6 | −2.4 | — |
| Melodia "Acoustic" | 0.0 | −0.5 | −2.2 | −1.7 | −1.0 | 1.7 dB |
| VLC "Soft" | −6.4 | −10.4 | −11.6 | −6.1 | 0.0 | 11.1 dB |

### Normal (no reference equivalent)
Ours: gentle smile — 0.0 / −0.8 / −1.5 / −1.0 / 0.0. No Winamp/VLC/Melodia preset corresponds; the nearest *concept* is Equalizer APO's "V-shape" starting point (bass + treble lifted, mids dipped), but APO's version dips the mids far deeper than our subtle −1.5 dB. "Normal" is Finamp's own invention.

## Analysis

**Where we agree with the canon:**
- **Flat** is identical everywhere (all-zero) — the one universal constant.
- **Rock/Dance direction**: all sources agree on bass-forward with scooped mids/presence. Our curves point the same way.
- **Folk ≈ Melodia's "Acoustic"** (1.7 dB max deviation — the closest genre match in the whole study): gentle, warm-leaning, no extremes.
- **Classical is understated everywhere** — no source treats it as a bold curve.

**Where we differ, and why it's defensible:**
- **Rock/Dance depth**: the Winamp/VLC lineage is *extreme* — Rock scoops mids to −15 dB and lifts treble +11.2 dB above the (already boosted) baseline; Dance scoops presence to −15.6 dB. Our curves are dramatically shallower (max dev 11-13 dB). Crucially, **Equalizer APO's own guide warns against the extreme versions**: "Several of these are strong, with 10 dB or more of treble. Try them at half strength first" and "Why does the rock preset sound harsh? It adds over 11 dB above 12 kHz… halve the top four values." Our subtractive, ≤0 dB-peak design already implements that advice by construction — and avoids the device pull-down problem Finamp hit with boost-style curves.
- **Pop philosophy diverges fundamentally**: ours peaks at **3 kHz** (vocal presence, bright — matches modern pop mastering); the Winamp/VLC/Melodia lineage peaks at **600 Hz–1 kHz** (warm low-mids) and cuts sub-bass (−7.6 dB at 60 Hz in VLC). Both are legitimate "pop" readings — 90s-era warm vs. modern bright. Ours is the closer fit to what pops out of current masters.
- **Classical**: ours keeps the top at the peak ("natural with air", slight low-mid dip); VLC/Winamp treat classical as *trimming the top* (−7.2 dB at 14k, "classical only trims the top" per APO); Melodia tilts gently downward. Three defensible readings of "natural."
- **Peak placement in Rock**: VLC/Winamp peak at the *treble* (+11.2) with bass below; ours peaks at *bass* with treble just under. Different emphases — theirs is a "bright V", ours a "warm-leaning V".

**Design choices the research validates:**
1. Subtractive (peak ≤ 0 dB) — matches APO's "half strength" advice and avoids the device's boost pull-down.
2. Moderate scoop depths (−2 to −5 dB) instead of the canon's −8 to −16 dB — audible shaping without exhaustion ("can tire the ears over long sessions" — APO on V-shapes).
3. Dynamic per-device evaluation (log interpolation) — necessary anyway, since references assume a 10-band layout ours doesn't have.

## Optional observations (not implemented — for future consideration)

1. **Rock could go slightly deeper in the mid scoop** toward Melodia's gentler-V (−5.6 at 910 vs our −4.1) if users find it too mild — but stop well short of the Winamp −15.
2. **Pop could offer a "warm" variant** (peak shifted to ~600 Hz–1 kHz) for users who prefer the classic reading; or leave as-is (modern-bright is the better default for current music).
3. **Classical could optionally trim the very top** (−2 to −4 dB above 12k) toward the "smooth classical" reading — currently ours keeps air at 16k.
4. **APO's broader advice** applies to Finamp too: genre presets are "a quick change of flavour, not an improvement in accuracy" — headphone/speaker correction (AutoEq-style) matters more than genre curves. Out of scope for an in-app EQ, but worth knowing.

## Appendix — raw reference values (10-band: 60/170/310/600/1k/3k/6k/12k/14k/16k Hz)

| Preset | Source | Values (dB) |
|---|---|---|
| Rock | VLC | 8.0, 4.8, −5.6, −8.0, −3.2, 4.0, 8.8, 11.2, 11.2, 11.2 (preamp 5.0) |
| Rock | Winamp (Audacious export) | 8, 4, −5, −8, −3, 4, 8, 11, 11, 11 (preamp −10.08) |
| Rock | Melodia | 5, 4, 3, 1, −1, −1, 2, 3, 4, 5 |
| Dance | VLC | 9.6, 7.2, 2.4, 0, 0, −5.6, −7.2, −7.2, 0, 0 (preamp 5.0) |
| Dance | Winamp | 9, 7, 2, −1, −1, −5, −7, −7, −1, −1 (preamp −4.32) |
| Dance | Melodia | 6, 5, 3, 0, 0, −2, −3, −3, 0, 0 |
| Pop | VLC | −1.6, 4.8, 7.2, 8.0, 5.6, 0, −2.4, −2.4, −1.6, −1.6 (preamp 6.0) |
| Pop | Winamp | −1, 4, 7, 8, 5, −1, −2, −2, −1, −1 (preamp −6.24) |
| Pop | Melodia | −1, 2, 4, 5, 3, 0, −1, −1, −1, −1 |
| Classical | VLC | 0, 0, 0, 0, 0, 0, −7.2, −7.2, −7.2, −9.6 (preamp 12.0) |
| Classical | Winamp | −1, −1, −1, −1, −1, −1, −7, −7, −7, −9 (preamp −1) |
| Classical | Melodia | 3, 2, 1, 0, 0, 0, −1, −1, −2, −2 |
| Flat | VLC / Winamp(default) / Melodia | all 0 |
| Acoustic (Folk proxy) | Melodia | 4, 4, 3, 1, 2, 2, 3, 3, 3, 2 |
| Soft | VLC | 4.8, 1.6, 0, −2.4, 0, 4.0, 8.0, 9.6, 11.2, 12.0 (preamp 5.0) |
| V-shape | Equalizer APO | LSC 105 Hz +5 dB Q0.7; PK 1 kHz −1.5 dB Q0.7; HSC 10 kHz +4 dB Q0.7 (preamp −5) |
