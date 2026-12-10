# THIRD-PARTY AUDIO LICENSES — `assets/audio/music/`

Every audio asset in this directory, its origin, license and permissions. The
policy: only CC0 1.0 Universal (public-domain-equivalent) assets are used, no
attribution is required but every author is credited here, and all assets are
bundled locally (no network, no runtime downloads). See `AUDIO_CREDITS.md` at the
repository root for the project's full audio record (including sound effects and
the narration voice clips).

Legend: **Attribution:** "Not required" — license permits use without credit
(CC0). "Recommended" — the license text permits optional credit; credited here
anyway. **Redistribution:** whether the asset may be redistributed inside a
redistributable application (the app ships offline, so this is the relevant axis).

---

## 1. `np_bed_adventure_home.wav` (and `np_bed_adventure_home.wav.import`) — **NEW (this work)**

- **Author:** Newton's Playground — original work
- **License:** CC0 1.0 Universal (public domain)
- **Attribution:** Not required (credited here anyway: Newton's Playground)
- **Redistribution:** Unlimited — inside an application, offline-bundled
- **Modification:** Allowed — the bed is baked, loop-point-set and imported into
  the project (`edit/loop_mode=2`, QOA) by the app's own pipeline
  (`tools/bake_music.gd`, `.import` files). No external tool output was used.
- **Source:** Created here in this repository; no third-party material.
- **Notes:** 115.20 s original composition ("The Playground March") in D major —
  48-bar form, 100 BPM, three phrases — authored by `scripts/audio/music_director.gd`
  (`MEL_HOME`, `_layer_home_arp`, `_v_marimba`, …) and rendered by `tools/bake_music.gd`.
  The app never streams this file from the network; it loads the local
  `.godot/imported/*.sample` resource.

---

## 2. `np_bed_adventure_menu.wav` — **ORIGINAL (pre-existing)**

- **Author:** Newton's Playground — original work ("The Adventure Mix", D major)
- **License:** CC0 1.0 Universal
- **Attribution:** Not required
- **Redistribution:** Unlimited — in-application, offline
- **Modification:** Allowed — baked to PCM WAV, loop points set, QOA-imported
- **Source:** `scripts/audio/music_director.gd` (`MEL_MENU`, FORM_A, …). See
  `AUDIO_CREDITS.md`.

## 3. `np_bed_adventure_learn.wav` — **ORIGINAL (pre-existing)** — same terms as
`np_bed_adventure_menu.wav` ("The Adventure Mix"; learn bed, D major, 112 BPM).

## 4. `np_bed_adventure_sim.wav` — **ORIGINAL (pre-existing)** — same terms as
`np_bed_adventure_menu.wav` (sim bed).

## 5. `np_bed_adventure_quiz.wav` — **ORIGINAL (pre-existing)** — same terms
(quiz bed).

## 6. `np_bed_adventure_results.wav` — **ORIGINAL (pre-existing)** — same terms
(results bed).

## 7. Unreferenced backups (pre-existing, on disk, nothing loads them)

| File | Author | License | Attribution |
|---|---|---|---|
| `np_bed_menu.wav` | Kistol | CC0 1.0 Universal | Not required |
| `np_bed_learn.wav` | Kistol | CC0 1.0 Universal | Not required |

Their use in earlier releases was CC0-licensed; they remain on disk as backups
(retired in favour of the Adventure Mix). See `AUDIO_CREDITS.md`.

---

## 8. Cross-references

- **Sound effects** (`assets/audio/sfx/*.ogg`): Kenney, MedicineStorm, Snabisch,
  m1chiboi, Fupi, railkill — all CC0 1.0 Universal, unchanged by this work
  (`AUDIO_CREDITS.md`).
- **Narration voice clips** (`assets/audio/voice/*.ogg`): original work,
  generated with Kokoro `am_michael` (Apache-2.0), unchanged by this work
  (`AUDIO_CREDITS.md`).

## 9. Method note

No external music was downloaded. The new signature bed is original work
authored in-house by the app's own synthesizer; the older beds are likewise
original. This file exists so that the complete set of music assets is
accountable: provenance, license, and permissions, all verified as above.
