# Simulation Asset Licenses

**Surface:** Newton's Playground simulations (sim_first, sim_second, sim_third,
sim_lab, sim_playground, physics_lab)
**Date:** 2026-11-22

---

## 1. Summary

The simulation surface ships **no third-party assets**. Every visual element
is generated at runtime or drawn from code:

- Geometry: Godot 4 built-in primitive meshes (`BoxMesh`, `CylinderMesh`,
  `SphereMesh`) assembled in `scripts/simulation/third_law_scene_3d.gd`.
- 2D shapes: `StyleBoxFlat`, `PackedVector2Array` polygons, `draw_rect`,
  `draw_line`, `draw_circle` in the drawers and `intro_props.gd`.
- Slider grabbers: `ImageTexture` generated in
  `simulation_base._slider_grabber()`.
- Fonts: the project's existing font resources (Nunito family) under
  `assets/`; see the project-wide font attribution.
- Audio: none added by the simulation surface; the project's bundled audio is
  covered by `assets/audio/music/THIRD_PARTY_AUDIO_LICENSES.md` and
  `AUDIO_CREDITS.md`.

No runtime download, network access, or remote asset fetch occurs for the
simulation layer. Everything is a `res://` path and works offline.

---

## 2. Third-party components relied on (engine only)

| Component | Source | License |
|---|---|---|
| Godot Engine 4.7.2 | https://godotengine.org | MIT |
| Nunito font family | bundled in `assets/` | SIL Open Font License 1.1 |

No other third-party code or media is used by the simulation surface.

---

## 3. Modifications in this pass

None of the above assets were changed. The changes in this pass are to GDScript
files only; see `audit_reports/simulation_visual_overhaul/07_DEFECTS_FOUND_AND_FIXED.md`.

---

## 4. Reuse / redistribution

The app-built simulation artwork (drawn geometry, generated textures, scene
scripts) is original work of the project and may be redistributed with the
application under the project's own terms. Engine and font licenses apply as
listed above.
