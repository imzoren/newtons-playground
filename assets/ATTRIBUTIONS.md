# Attributions

Newton's Playground — asset and third-party license record.

## Client-Supplied Reference Materials

These are project/client reference materials, not third-party assets. They are
used as visual, architectural, and branding references only.

| Asset | Source | Author | License | URL | Usage |
|-------|--------|--------|---------|-----|-------|
| Newton's Playground logo | ROYO-GOC-ONGRONQUILLO_2.0.pptx (image4) | Client / NEMSU Tagbina | Client-supplied reference | (provided) | App branding: splash, opening, icon |
| All-screens reference board | ROYO-GOC-ONGRONQUILLO_2.0.pptx (image6) | Client / NEMSU Tagbina | Client-supplied reference | (provided) | Information-architecture and visual reference |
| Solution mapping diagram | ROYO-GOC-ONGRONQUILLO_2.0.pptx (image7) | Client / NEMSU Tagbina | Client-supplied reference | (provided) | Feature-scope reference |
| Comparative analysis | ROYO-GOC-ONGRONQUILLO_2.0.pptx (image8) | Client / NEMSU Tagbina | Client-supplied reference | (provided) | Feature-scope reference |
| RRL slides | ROYO-GOC-ONGRONQUILLO_2.0.pptx (image9) | Client / NEMSU Tagbina | Client-supplied reference | (provided) | Content/scope reference |

## Third-Party Assets

| Asset | Source | Author | License | URL | Usage |
|-------|--------|--------|---------|-----|-------|
| Nunito (400/600/700/800/900) | Google Fonts / Fontsource | Vernon Adams, Jacques Le Bailly, Cyreal, et al. | SIL Open Font License 1.1 | https://fonts.google.com/specimen/Nunito | App typeface (all UI text) || **Background music** - two CC0 tracks: "Bluebonnet in B major (Looped)" (menu/results) and "Forget Me Not in F major (Looped)" (learn/simulation/quiz) under `assets/audio/music/np_bed_menu.wav` and `np_bed_learn.wav` | OpenGameArt.org | Kistol | **CC0 1.0 Universal** | https://opengameart.org/content/bluebonnet and https://opengameart.org/content/forget-me-not | **Shipped.** Baked to mono 32 kHz WAV with a 125 ms loop crossfade; the sim/quiz/results slots point at the same two files to keep one consistent identity. See AUDIO_CREDITS.md. |
| **Interface Sounds** - 1 sound effect still in use (the transition sweep, ssets/audio/sfx/transition.ogg); the rest of the pack was replaced by OGA effects | Kenney | Kenney | **CC0 1.0 Universal** (verified in the pack's License.txt, shipped at ssets/audio/Kenney_Interface_Sounds_LICENSE.txt) | https://kenney.nl/assets/interface-sounds | **Shipped (one file).** Kept because it is a soft, non-harsh sweep; every other Interaction was re-sourced to OGA CC0 effects. |
| **Sound effects** - click, select, back, popup open/close, confirm, correct, wrong, error, xp, badge, quiz_complete, sim_start, sim_action, sim_complete, reset, toggle, lock, quit, transition | OpenGameArt.org + Kenney | MedicineStorm, m1chiboi, Snabisch, Fupi, railkill (OGA); Kenney (transition) | **CC0 1.0 Universal** (verified on each asset page; Kenney license shipped at `assets/audio/Kenney_Interface_Sounds_LICENSE.txt`) | https://opengameart.org/content/ui-sound-effects-button-clicks-user-feedback-notifications and https://opengameart.org/content/ui-soundpack-by-m1chiboi-bleeps-and-clicks (full per-file map in AUDIO_CREDITS.md) | **Shipped.** Every SFX mapped one-to-one in `AudioManager.SFX_FILES`; peak-normalised so no interaction produces a volume spike. The Pause (`popup_open`) and Quit (`quit`) sounds were re-chosen specifically because the previous ones were harsh. |
| **Physics sound effects** - 20 original WAVs under `assets/audio/sfx/phys_*.wav` (roll, slide, wind, three impact intensities, push, brake, spring, land, stop, slip, rope, plus the bus engine idle/start/rev and the coin spin/bounce/roll/rest) | Original work, synthesized by `tools/bake_sim_sfx.py` | Newton's Playground | **CC0 1.0 Universal** (project's own work) | Local only; no external source | **Shipped.** Every simulation event maps to one of these files; the loops are seam-crossfaded and the impacts are peak-normalised to three distinct levels. Full design and rebuild command in `AUDIO_CREDITS.md`. |
| **Lucide icon set** - 31 SVG icons under ssets/icons/lucide/ (back, settings, home, learn, simulation, quiz, progress, definitions, discussion, word of day, play, pause, reset, next, previous, music, sound, animation, language, text size, quit, XP, badge, lock, star, check, trophy, bus, cart, rocket) | Lucide | Lucide Icons and Contributors | **ISC License** (Feather-derived icons: MIT) - full text ships at ssets/icons/lucide/LICENSE | https://lucide.dev | **Shipped.** The single icon family for the entire app: the Back and Settings header controls, every Settings row, the Law Hub category tiles and the Home navigation all draw from it. Vendored so the build stays offline; stroke= was baked to white at import so the glyphs can be tinted at runtime. |
| **Student Profile avatars** — 32 circular PNGs under `assets/avatars/avatar01.png` … `avatar32.png` | DiceBear — **Open Peeps** style; original illustration by Pablo Stanley (Open Peeps) | Pablo Stanley / DiceBear contributors | **CC0 1.0 Universal** (Open Peeps style; no attribution required) — DiceBear itself is **MIT**. Full note at `assets/avatars/README.md`. | https://www.dicebear.com/styles/open-peeps/ · https://www.openpeeps.com/ | **Shipped.** 32 deterministic, diverse Grade-10-appropriate characters generated once during development at 256×256 with a baked circular background. Bundled as PNG so the app makes **no avatar API call at runtime**. |

| **Car Kit 3.1** — `sedan.glb`, `suv.glb` (body + 4 named wheel nodes) and `Textures/colormap.png` | Kenney | Kenney | **CC0 1.0 Universal** (verified in the pack's own `License.txt`) | https://kenney.nl/assets/car-kit | **Shipped.** The vehicle on the Opening title screen and the Loading scene, rendered through `scripts/ui/vehicle_stage.gd` (transparent `SubViewport`, orthographic camera, key/fill lights). The four wheel nodes are spun from the car's travel speed, so the wheels turn at the rate it is actually moving. The SUV is available as a second variant. |
| Car Kit — remaining models (ambulance, firetruck, racing karts, trailers, debris) | Kenney | Kenney | CC0 1.0 Universal | https://kenney.nl/assets/car-kit | **Available but not shipped.** Only the two models the app actually shows were imported, to keep the download and GPU cost down. |
| **Animated Characters Protagonists 1.1** — rigged model `characterMedium.fbx` (58-bone Skeleton3D + skinned MeshInstance3D) | Kenney | Kenney | **CC0 1.0 Universal** (verified in the pack's own `License.txt`) | https://kenney.nl/assets/animated-characters-protagonists | **Shipped.** Every humanoid in the app: First Law bus passenger, Discussion page-1 student, cart/reaction scenes. Imported to Skeleton3D + MeshInstance3D and driven by an AnimationPlayer. |
| **Character skins** — `skaterMaleA.png`, `skaterFemaleA.png`, `cyborgFemaleA.png`, `criminalMaleA.png` | Kenney (same pack) | Kenney | **CC0 1.0 Universal** | https://kenney.nl/assets/animated-characters-protagonists | Albedo textures for the rigged character. Selected per screen via `CharacterStage.variant`; the in-game default is the skater outfit. |
| **Animation clips** — `idle.fbx`, `run.fbx`, `jump.fbx` (clips `Root\|Idle`, `Root\|Run`, `Root\|Jump`) | Kenney (same pack) | Kenney | **CC0 1.0 Universal** | https://kenney.nl/assets/animated-characters-protagonists | Played by the character's AnimationPlayer. `push` maps to `Root\|Run` with a forward lean, `throw` to `Root\|Jump`, so motion is driven by simulation state. |
| Car Kit (low-poly 3D vehicles) | Kenney | Kenney | CC0 1.0 Universal | https://kenney.nl/assets/car-kit | **Evaluated, not shipped.** Contains no school bus, and its low-poly 3D look would clash with the 2.5D art direction. Vehicles are drawn by the layered 2.5D vector renderer instead. |
| UI Pack: RPG Expansion | Kenney | Kenney | CC0 1.0 Universal | https://kenney.nl/assets/ui-pack-rpg-expansion | **Evaluated, not shipped.** The button system is built in-engine to match the client's reference board. |

The vehicle pack adds ~380 KB of source (two low-poly GLBs sharing one 12 KB
colour map) and the character pack ~1.9 MB of source (one 58-bone mesh plus three clips) and
renders through a small per-character `SubViewport`, so the app stays a 2D game with
one lightweight 3D prop where a humanoid is needed.

CC0 content carries no attribution requirement; Kenney is credited here voluntarily.

## Generated (Original Project) Assets

All remaining audio and visual content is generated in-engine and carries no
third-party license obligations.

| Asset | Method | License | Usage |
|-------|--------|---------|-------|
| Original synthesiser soundtrack (development fallback only) | Procedurally synthesized at runtime (`scripts/audio/sfx_generator.gd` / `MusicDirector.render_bed()`) | Original work | Fallback for a bed whose baked file is absent; never plays in a normal build |
| SFX synthesiser (development fallback only) | Procedurally synthesized at runtime (`scripts/audio/sfx_generator.gd`) | Original work | Fallback for an event with no bundled file; never plays in a normal build |
| **Vehicles** (bus, car, cart, rocket) — layered 2.5D: contact shadow, body silhouette, lower-body shade, cabin glass with mullions and highlight, window frames, lights with brake glow, bumper, wheels with rim/spokes/hub that rotate, motion lines | `scripts/ui/vehicle_renderer.gd` (`_draw()`) | Original work | First/Second/Third Law simulations, opening, loading |
| **Character** — articulated 2D figure: hair, head with face and cheek highlight, torso with side shade, upper/lower arms with hands, upper/lower legs with shoes, contact shadow; posed by joint angles (idle sway, run cycle, push, throw) with a physics-driven `lean` override | `scripts/ui/character_stage.gd` (`_draw()`) | Original work | First Law passenger, Discussion illustration, opening/scene art |
| Discussion scenes (skateboard + brick wall, cart on road, book on table) with labelled force/reaction arrows | `scripts/ui/discussion_diagram.gd` | Original work | Discussion page 1 (Illustration) |
| Icons (atom, star, check, trophy, book, flask, apple, spring, plus vehicle glyphs) | `scripts/ui/icon_drawer.gd` (`_draw()`) | Original work | Category tiles, badges, progress |
| Back arrow and settings gear glyphs | `scripts/ui/back_icon.gd`, `scripts/ui/gear_icon.gd` (`_draw()`) | Original work | Game shell controls |
| Padlock glyph | `scripts/ui/lock_icon.gd` (`_draw()`) | Original work | Select Laws |
| Quiz bus illustration (two-phase, lurching passenger) | `scripts/ui/bus_diagram.gd` | Original work | Quiz |
| Per-question Progress Check illustrations (150 scenes: 51 animated, 99 static; envs, arrows, labels, force/motion indicators) | `scripts/ui/physics_visual.gd` + `scripts/ui/question_visual.gd` + `data/question_visuals.json` | Original work | Quiz (all 150 official questions) |
| Question visual scene data loader | `scripts/ui/question_visual_data.gd` | Original work | Quiz |
| Backgrounds (city skyline, road, hills, graph-paper grid, teal opening environment) | `scripts/ui/background_drawer.gd`, `grid_backdrop.gd`, `teal_env.gd`, `opening_drawer.gd` | Original work | All screens |
| Simulation stages (First/Second/Third Law) | `scripts/simulation/*_drawer.gd` | Original work | Simulations |
| App icon | Composed from the client logo asset | Derived from client-supplied logo | Launcher icon |

## Physics Content

All lesson, glossary, quiz, word-of-the-day, badge, and problem-solving content
was authored for this project and aligned to Grade 9 (Grades 8–9) Newton's Laws
of Motion scope as defined by the client reference.

## Notes

- The application is **offline-first**. No asset requires network access at runtime.
- No copyrighted, ripped, or unlicensed third-party assets are used.
- PhET assets and other competitor apps explicitly referenced in the PPT were
  **not** used, per project requirements.
- Textures are VRAM-compressed for Android (ETC2/ASTC) at export time.
- All UI art is drawn with Godot `_draw()` at runtime, so it stays crisp at every
  resolution and adds no texture memory on mobile.