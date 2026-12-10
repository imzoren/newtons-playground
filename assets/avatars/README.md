# Student Profile avatars

32 bundled cartoon avatars used by the Student Profile feature
(`scenes/student_profile/`). They ship inside the app as `avatar01.png` to
`avatar32.png`, 256x256 RGBA PNGs with a circular, pre-masked background.

## Where they come from

- **Style:** [Open Peeps](https://www.openpeeps.com/) by **Pablo Stanley**,
  rendered through the [DiceBear](https://www.dicebear.com/) `open-peeps` style.
- **License of the artwork (Open Peeps):** **CC0 1.0 Universal** (public domain).
  No attribution is legally required; it is given here voluntarily.
- **License of the renderer (DiceBear):** MIT.

Attribution is also recorded in `assets/ATTRIBUTIONS.md`.

## How they were generated

Generation happened **once during development**. Nothing in the app calls the
DiceBear API (or any network service) at runtime; the PNGs are the assets.

Each file was fetched from the deterministic DiceBear HTTP renderer with an
explicit seed and explicit style options, so the same command always produces the
same avatar and grading. Example:

```
curl.exe -4 "https://api.dicebear.com/9.x/open-peeps/png?seed=avatar01&size=256&radius=50&backgroundType=solid&backgroundColor=b6e3f4&head=afro&face=smile&skinColor=d08b5b&clothingColor=9ddadb&headContrastColor=2c1b18&accessoriesProbability=0&facialHairProbability=0&maskProbability=0" -o avatar01.png
```

- `size=256`: display size is ~62px; 256 keeps the art crisp on high-DPI phones.
- `radius=50`: bakes the circular mask and its transparent corners.
- `backgroundColor` / `head` / `face` / `skinColor` / `clothingColor` /
  `headContrastColor`: set per avatar for a varied, age-appropriate cast.
- `accessoriesProbability`, `facialHairProbability`, `maskProbability`: pinned so
  the character never gains a random extra between generations.

`scripts/core/profile_store.gd` only references these files by
`res://assets/avatars/avatarNN.png`; adding an avatar is dropping in a PNG and
bumping `ProfileStore.AVATAR_COUNT`.
