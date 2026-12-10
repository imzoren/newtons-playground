# AUDIO CREDITS

Every external audio asset in Newton's Playground, its author, source, license
and the modifications made to it. All assets are bundled locally; the app makes
no network calls for audio and works fully offline.

License policy: only CC0 1.0 Universal (public-domain-equivalent) assets are
used. No asset requires attribution, but every author is credited here anyway.
No asset was taken from a commercial game, film, YouTube or a paid library.

---

## Music

## Music (retired 2026-11-16: the Adventure Mix now ships)

| Shipped file | Source track | Author | Source URL | License | Modifications |
|---|---|---|---|---|---|
| `assets/audio/music/np_bed_menu.wav` (and the results bed) | "Bluebonnet in B major (Looped)" | Kistol | https://opengameart.org/content/bluebonnet | CC0 1.0 Universal | Decoding the original OGG; mono downmix at 32 kHz; 125 ms equal-power crossfade across the loop wrap point (the downloaded file's end did not flow into its start); peak gain normalised to −4.2 dBFS. No re-pitch, no re-arrangement, no added material. |
| `assets/audio/music/np_bed_learn.wav` (and, previously, the simulation and quiz beds) | "Forget Me Not in F major (Looped)" | Kistol | https://opengameart.org/content/forget-me-not | CC0 1.0 Universal | Same processing as above: mono downmix at 32 kHz, 125 ms loop crossfade, peak normalised to −4.2 dBFS. |

These two tracks REMAIN ON DISK AS UNREFERENCED BACKUPS (nothing loads them
as of 2026-11-16). They were reported too slow and sleepy for the curriculum;
their slots now carry the Adventure Mix described in the section below. Do not
delete them without a deliberate decision.

The beds are baked to 16-bit PCM WAV on disk and imported with the project's
existing QOA compression (`edit/loop_mode=2`, `compress/mode=2`), which is what
the Android build ships.

## Sound effects

| Shipped file | Source asset | Author | Source URL | License | Modifications |
|---|---|---|---|---|---|
| `assets/audio/sfx/back.ogg` | "UI Soundpack by m1chiboi for beansjam mobile - bleeps and clicks" – `ui bleep 3 … .wav` | m1chiboi | https://opengameart.org/content/ui-soundpack-by-m1chiboi-bleeps-and-clicks | CC0 1.0 Universal | Mono, peak-gain normalised to −9 dBFS. Nothing else. |
| `assets/audio/sfx/badge.ogg` | "UI Sound Effects (Button Clicks, User Feedback, Notifications)" – `chimes.ogg` | MedicineStorm | https://opengameart.org/content/ui-sound-effects-button-clicks-user-feedback-notifications | CC0 1.0 Universal | Trimmed to 1.30 s with a short fade-out tail; mono; peak-gain normalised. |
| `assets/audio/sfx/click.ogg` | same pack – `click_2.ogg` | MedicineStorm | as above | CC0 1.0 Universal | Mono; peak-gain normalised to −9.5 dBFS. |
| `assets/audio/sfx/confirm.ogg` | same pack – `Ding.ogg` | MedicineStorm | as above | CC0 1.0 Universal | Trimmed to 0.95 s with a fade-out tail; mono; peak-gain normalised. |
| `assets/audio/sfx/correct.ogg` | "Correct Bell" – `bell.wav` | Fupi | https://opengameart.org/content/correct-bell | CC0 1.0 Universal | Trimmed to 1.25 s with a fade-out tail; mono; peak-gain normalised. |
| `assets/audio/sfx/error.ogg` | MedicineStorm pack – `negative_sound.ogg` | MedicineStorm | as above | CC0 1.0 Universal | Mono; peak-gain normalised to −7.6 dBFS (the source is extremely quiet; raised, not boosted into clipping). |
| `assets/audio/sfx/lock.ogg` | MedicineStorm pack – `ding_deep.ogg` | MedicineStorm | as above | CC0 1.0 Universal | Trimmed to 1.10 s with a fade-out tail; mono; peak-gain normalised. |
| `assets/audio/sfx/popup_close.ogg` | m1chiboi pack – `ui bleep 2 … .wav` | m1chiboi | as above | CC0 1.0 Universal | Mono; peak-gain normalised. |
| `assets/audio/sfx/popup_open.ogg` | m1chiboi pack – `ui bleep 1 … .wav` | m1chiboi | as above | CC0 1.0 Universal | Mono; peak-gain normalised. |
| `assets/audio/sfx/quiz_complete.ogg` | "Win sound effect" – `Win sound.wav` | Snabisch | https://opengameart.org/content/win-sound-effect | CC0 1.0 Universal | Trimmed to 3.20 s with a 0.7 s fade-out tail; mono; peak-gain normalised. Achievement identity shared with `sim_complete.ogg`. |
| `assets/audio/sfx/quit.ogg` (NEW) | m1chiboi pack – `ui long bleep 1 … .wav` | m1chiboi | as above | CC0 1.0 Universal | Trimmed to 1.60 s with a fade-out tail; mono; peak-gain normalised to −8 dBFS. Soft closing sound for the quit action. |
| `assets/audio/sfx/reset.ogg` | m1chiboi pack – `ui bleep 2 … .wav` | m1chiboi | as above | CC0 1.0 Universal | Mono; peak-gain normalised. |
| `assets/audio/sfx/select.ogg` | "Kalimba Two-Notes" – `kalimba.wav` | railkill | https://opengameart.org/content/kalimba-two-notes | CC0 1.0 Universal | Mono; peak-gain normalised to −6 dBFS. Gentle confirmation. |
| `assets/audio/sfx/sim_action.ogg` | MedicineStorm pack – `click_3.ogg` | MedicineStorm | as above | CC0 1.0 Universal | Mono; peak-gain normalised. |
| `assets/audio/sfx/sim_complete.ogg` | "Win sound effect" (same source as quiz_complete) | Snabisch | as above | CC0 1.0 Universal | Same trim/fade/level as quiz_complete.ogg. |
| `assets/audio/sfx/sim_start.ogg` | m1chiboi pack – `ui bleep 8 … .wav` | m1chiboi | as above | CC0 1.0 Universal | Mono; peak-gain normalised. |
| `assets/audio/sfx/toggle.ogg` | m1chiboi pack – `ui click 9 … .wav` | m1chiboi | as above | CC0 1.0 Universal | Mono; peak-gain normalised. |
| `assets/audio/sfx/transition.ogg` | "Interface Sounds" – transition 1 | Kenney | https://kenney.nl/assets/interface-sounds | CC0 1.0 Universal | Peak-gain normalised (lowered ~4 dB so it sits behind the mix). Original Kenney License.txt ships at `assets/audio/Kenney_Interface_Sounds_LICENSE.txt`. |
| `assets/audio/sfx/wrong.ogg` | MedicineStorm pack – `negative_sound.ogg` (same source as error.ogg) | MedicineStorm | as above | CC0 1.0 Universal | Same processing as error.ogg. Gentle low pitched feedback, replacing a clipped, harsh original. |
| `assets/audio/sfx/xp.ogg` | MedicineStorm pack – `chimes.ogg` | MedicineStorm | as above | CC0 1.0 Universal | Trimmed to 1.30 s with a fade-out tail; mono; peak-gain normalised. Sparkle reward identity shared with badge.ogg. |

## Music (current: the Adventure Mix, 2026-11-16)

The five slots now carry ONE original synthesized soundtrack authored in-house
("The Adventure Mix", D major, one motif, one kit, 16-bar form, ~112-126 BPM).
Every file here is an original work generated by `scripts/audio/music_director.gd`
and baked by `tools/bake_music.gd`, licensed CC0, with no third-party material.

| Shipped file | Bed | Notes |
|---|---|---|
| `assets/audio/music/np_bed_adventure_menu.wav` | menu | 124 BPM, four-on-the-floor, open-hat offbeat, hand clap on 2 & 4, full melody. Welcome-energetic. |
| `assets/audio/music/np_bed_adventure_learn.wav` | learn | 112 BPM, soft four-on-the-floor, rim ticks, no hand clap, melody a fifth down. Calmer but still upbeat; comfortable under voice narration. |
| `assets/audio/music/np_bed_adventure_sim.wav` | simulate | 126 BPM, four-on-the-floor, offbeat open hats, clap on 2 & 4, offbeat-stab motif. |
| `assets/audio/music/np_bed_adventure_quiz.wav` | quiz | 126 BPM, four-on-the-floor, shaker, sixteenth hats, clap on 2 & 4, ostinato motif. Gameplay pressure. |
| `assets/audio/music/np_bed_adventure_results.wav` | results | 124 BPM, four-on-the-floor, sixteenth hats + shaker + clap, bell partial. Rewarding. |

All five are mono 22050 Hz 16-bit PCM with a ~60 ms crossfade folded into the head
of the loop (`SEAM_SEC`), carrying `edit/loop_mode=2` in their `.import` so the
loop wraps seamlessly. Measured at bake time: peaks ~-4.7..-6.0 dBFS, RMS spread
~1.9 dB, worst seam/local slew 0.81 (seamless by the project's own metric).

The previous CC0 tracks by Kistol (`np_bed_menu.wav`, `np_bed_learn.wav`) remain
on disk as unreferenced backups for an easy revert. They were reported too slow
and sleepy for the curriculum.

## Music (added 2026-11-22: the signature home bed)

The Open playground now carries a **new original signature bed** that starts when
the main Home/Start screen becomes visible:

| Shipped file | Bed | Notes |
|---|---|---|
| `assets/audio/music/np_bed_adventure_home.wav` | home | 115.2 s, 100 BPM, 3 melodic phrases in D major, marimba melody, thirds-walk arpeggio, bass, eighth hats, shaker, kick on 1 & 3. Fades in over ~0.5 s when the Home screen appears. |

Original in-house work ("The Playground March") authored by `scripts/audio/music_director.gd`
(`MEL_HOME`, `_layer_home_arp`, `_v_marimba`), baked and imported like the other beds.
`AudioManager.MUSIC_BY_PATH["res://scenes/opening/opening.tscn"]` now maps to this bed,
and `opening.gd` starts it in `_on_entrance_done`. See
`assets/audio/music/THIRD_PARTY_AUDIO_LICENSES.md` for the full licensing record and
`audit_reports/background_music_redesign/MUSIC_STYLE_AND_ASSET_SELECTION.md` for the
design rationale and measured quality.

## Sound effects earned since 2026-11-16

| Shipped file | Source | License | Modifications |
|---|---|---|---|
| `assets/audio/sfx/countdown_tick.ogg` | Original work, synthesized by `scripts/audio/sfx_generator.gd` (`countdown_tick()`) | CC0, author: Newton's Playground (this work) | Rising 760→1290 Hz triangle chirp, ~0.11 s, peak-normalised. |
| `assets/audio/sfx/time_up.ogg` | Original work, synthesized by `scripts/audio/sfx_generator.gd` (`time_up()`) | CC0, author: Newton's Playground (this work) | Two descending bell tones (E5, C5) with a short gap, ~1.1 s, peak-normalised. |

## Physics sound effects (added 2026-11-24)

All thirteen files are **original works**, synthesized deterministically by
`tools/bake_sim_sfx.py` from noise, modal resonators and envelopes. No
downloaded, sampled, commercial or third-party material is used. Author:
Newton's Playground. License: CC0 1.0 Universal (the project's own work). They
are bundled locally, work offline, and are imported as 16-bit mono PCM WAV at
44.1 kHz (`compress/mode=0`), so there is no codec latency on a low-end phone.

The three loops were built with an 80 ms equal-power crossfade folded into the
head, so the wrap point is continuous. Measured seam step vs local slew:
`phys_roll` 0.0003 vs 0.0050, `phys_slide` 0.0188 vs 0.0366, `phys_wind`
0.0056 vs 0.0052 (seam at or below the signal's own local motion).

| Shipped file | Event | Design |
|---|---|---|
| `assets/audio/sfx/phys_roll.wav` | continuous wheel/road | 1.92 s loop; brown-noise road rumble, 52/104 Hz tyre body, 9 Hz tread thumps, quiet asphalt hiss. |
| `assets/audio/sfx/phys_slide.wav` | continuous friction/slide | 1.12 s loop; 1.8–6.5 kHz stick-slip band with 20 Hz modulation plus low rumble. |
| `assets/audio/sfx/phys_wind.wav` | falling / skydiving | 2.32 s loop; low-passed air with a slow gust envelope and a faint whistle. |
| `assets/audio/sfx/phys_impact_soft.wav` | light contact | 0.22 s; 135/238/430 Hz wood modes + short noise. Peak −6 dBFS. |
| `assets/audio/sfx/phys_impact_medium.wav` | moderate contact | 0.34 s; 102/205/560/910 Hz modes + noise. Peak −4.2 dBFS. |
| `assets/audio/sfx/phys_impact_hard.wav` | strong collision | 0.50 s; 78/162/410/1180/1870 Hz modes + transient. Peak −3.2 dBFS. |
| `assets/audio/sfx/phys_push.wav` | hand push / launch | 0.36 s; rising band-passed whoosh + 72 Hz thump. Peak −4.5 dBFS. |
| `assets/audio/sfx/phys_brake.wav` | brake application | 0.70 s; 1.9/2.85/3.8 kHz squeal with vibrato, low grind and hiss. |
| `assets/audio/sfx/phys_spring.wav` | spring release | 0.62 s; five inharmonic modes with a downward glide + click. |
| `assets/audio/sfx/phys_land.wav` | landing | 0.28 s; 62/118/210 Hz thud + noise. |
| `assets/audio/sfx/phys_stop.wav` | rolling stop | 0.34 s; short tyre chirp + 68 Hz thud. |
| `assets/audio/sfx/phys_slip.wav` | surface slip | 0.20 s; high band-passed scrape with 38 Hz stick-slip. |
| `assets/audio/sfx/phys_rope.wav` | rope strain | 0.50 s; three creak pulses + rope noise. |
| `assets/audio/sfx/phys_engine_idle.wav` | bus engine at rest (idle drone) | 3.20 s loop; low drone, ~60 Hz fundamental, mild breathing tremolo — used by the First Law bus at 0 m/s. |
| `assets/audio/sfx/phys_engine_start.wav` | bus engine starter crank | 0.55 s; deep inharmonic barque that rises slightly as the inertial masses start, ends in a light warble. |
| `assets/audio/sfx/phys_engine_rev.wav` | bus launch rev | 0.45 s; short, bright rising whoosh that answers a separate acceleration edge, before the pitch takes over. |
| `assets/audio/sfx/phys_coin_spin.wav` | coin starts spinning | 0.25 s; a faint impulse + short chirp as the card separates, the evasion of the flicked card. |
| `assets/audio/sfx/phys_coin_bounce.wav` | coin hits the glass | 0.22 s; click on the rim with a small ring, louder on the first hit, decays fast. |
| `assets/audio/sfx/phys_coin_roll.wav` | coin chats on the rim | 0.30 s; high grind of a coin turning on glass, overlaps briefly with the first bounce. |
| `assets/audio/sfx/phys_coin_rest.wav` | coin settles flat | 0.35 s; soft click + thump as the coin lies still. |

Rebuild with:

```
python tools/bake_sim_sfx.py
godot --headless --path . --import
```

The script is deterministic (fixed seed), so rebuilding produces the same
durations and levels recorded above.

## Speech (unchanged by this work)

The bundled teacher voice clips in `assets/audio/voice/` are unchanged. They
were generated with Kokoro `am_michael` (Apache-2.0) at build time; see
`data/voice_manifest.json` and the Voice upgrade audit in `audit_reports/`.
Tagalog sentences go to the device's own Filipino TTS engine.

## Kenney Interface Sounds — license

The Kenney pack license is preserved in the tree at
`assets/audio/Kenney_Interface_Sounds_LICENSE.txt`.

## How the assets were baked

`tools/process_audio_assets.py` (offline developer tool, not part of the game)
decodes the downloads, downmixes to mono where noted, applies the loop
crossfade to the two music beds, trims and normalises the effects, and writes
the files above. No network access, no code generation at runtime.

## What was removed

The previous procedurally synthesised background beds (`np_bed_sim.wav`,
`np_bed_quiz.wav`, `np_bed_results.wav`) were deleted: their slots now share
the two CC0 tracks. The synthesised versions remain in git history and in
`MusicDirector`/`SFXGenerator` as a development fallback when a baked file is
absent.
