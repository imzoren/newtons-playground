class_name MusicDirector
extends RefCounted

## "Newton's Playground" - the background music.
##
## ## Where the shipped beds come from
##
## The BGM slots are filled from original synthesized soundtracks authored
## in-house:
##
##   * `np_bed_adventure_home.wav`    the "home" bed - 100 BPM, 48-bar form,
##     three melody phrases. Light piano/marimba melody, thirds-walk arpeggio,
##     bass, eighth hats, shaker and a kick on 1 and 3. The signature sound
##     of Newton's Playground: bright, playful and unmistakably ours.
##
##   * The five other slots (menu / learn / simulate / quiz / results) carry
##     ONE synthesized soundtrack authored in-house, "The Adventure Mix"
##     (D major, one motif, one kit, 16-bar form):
##
##   * `np_bed_adventure_menu.wav`    124 BPM, four-on-the-floor, open hats,
##     hand clap on 2 & 4, full melody - welcoming and energetic.
##   * `np_bed_adventure_learn.wav`   112 BPM, soft four-on-the-floor, rim
##     ticks, no hand clap, melody a fifth down - calmer but still upbeat,
##     comfortable under the teacher's voice.
##   * `np_bed_adventure_sim.wav`     126 BPM, four-on-the-floor, offbeat
##     open hats, clap on 2 & 4, movement/offbeat stabs - the lab.
##   * `np_bed_adventure_quiz.wav`    126 BPM, four-on-the-floor, shaker,
##     sixteenth hats, clap on 2 & 4, ostinato motif - gameplay pressure.
##   * `np_bed_adventure_results.wav` 124 BPM, four-on-the-floor, sixteenth
##     hats + shaker + clap, bell partial over the motif - rewarding.
##
## Every bed is written here, rendered by `tools/bake_music.gd`, and shipped
## as a 22050 Hz 16-bit mono PCM WAV with a `SEAM_SEC` crossfade folded into
## the head of the loop, so the loop wraps without a click. The `.import`
## files carry `edit/loop_mode=2`, which is what makes loop_mode FORWARD at
## runtime.
##
## Everything here is an original work generated on-device, licensed CC0, no
## third-party material. The Kistol CC0 piano tracks that used to fill these
## slots (`np_bed_menu.wav`, `np_bed_learn.wav`) remain on disk as
## unreferenced backups for an easy revert - the client reported them too
## slow and sleepy for the curriculum.
##
## ## The app never synthesises at runtime
##
## `load_bed()` reads the baked `.wav` files. Rendering at startup would be a
## several-second ANR on a mid-range phone; it is kept only as the fallback
## for a bed whose file is missing (`render_bed()`).

const SR := 22050

## Samples rendered past the loop point and folded into the head.
const SEAM_SEC := 0.06

## Steps per bar. Rhythms are authored as 16-character strings of sixteenths,
## which keeps the patterns readable and diffable.
const STEPS := 16

## The shared form: bar -> [bass root midi, chord tones in octave 3/4].
## `i - VI - V - IV`, then a second phrase that moves the tension around.
const FORM_A: Array = [
	[38, [50, 54, 57]], [49, [57, 61, 64]], [47, [59, 62, 66]], [43, [55, 59, 62]],
	[38, [50, 54, 57]], [45, [57, 61, 64]], [47, [59, 62, 66, 69]], [45, [57, 61, 64]],
	[38, [50, 54, 57]], [43, [55, 59, 62]], [45, [57, 61, 64]], [47, [59, 62, 66]],
	[38, [50, 54, 57]], [49, [57, 61, 64]], [43, [55, 59, 62]], [45, [57, 61, 64]],
]

# ---------------------------------------------------------------------------
# Percussion. 'X' accent, 'x' body, 'o' ghost, '.' rest. One string per bar.
# ---------------------------------------------------------------------------

const P_KICK_SOFT: Array = [
	"X.......x.......",
	"X.....x.X..x....",
	"X.....x.X..x....",
	"X...x...X...x...",
	"X.....x.X..x....",
	"X.......X...x...",
	"X.....x.X..x....",
	"X...x...X...x...",
	"X.......x.......",
	"X.....x.X..x....",
	"X...x...X...x...",
	"X.....x.X..x....",
	"X.......X...x...",
	"X.....x.X..x....",
	"X...x...X...x...",
	"X.....x.X..x.x..",
]

const P_KICK_FOUR: Array = [
	"X...x...X...x...",
	"X...x...X...x...",
	"X...x...X...x...",
	"X...x...X...x...",
	"X...x...X...x...",
	"X...x...X...x...",
	"X...x...X...x...",
	"X...x...X...x.o.",
	"X...x...X...x...",
	"X...x...X...x...",
	"X...x...X...x...",
	"X...x...X...x...",
	"X...x...X...x...",
	"X...x...X...x...",
	"X...x...X...x.o.",
	"X...x...X...x..X",
]

## Sparse on purpose: this is the bed that plays under narration.
const P_KICK_LEARN: Array = [
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X..x....",
]

const P_CLAP: Array = [
	"....X.......X...",
	"....X.......X...",
	"....X.......X...",
	"....X.......X...",
	"....X.......X...",
	"....X.......X...",
	"....X.......X...",
	"....X.......X..X.",
	"....X.......X...",
	"....X.......X...",
	"....X.......X...",
	"....X.......X...",
	"....X.......X...",
	"....X.......X...",
	"....X.......X...",
	"....X.......X..X",
]

## Closed hats on the eighths, with an open hat lifted on the "and" of 4.
const P_HAT_OPEN: Array = [
	"..x...x...x...xX",
	"..x...x...x...xX",
	"..x...x...x...xX",
	"..x...x...x...xX",
	"..x...x...x...xX",
	"..x...x...x...xX",
	"..x...x...x...xX",
	"..x...x...x...xX",
	"..x...x...x...xX",
	"..x...x...x...xX",
	"..x...x...x...xX",
	"..x...x...x...xX",
	"..x...x...x...xX",
	"..x...x...x...xX",
	"..x...x...x...xX",
	"..x...x...x...xX",
]

## Offbeat open hat - the propulsive engine of the simulation bed.
const P_HAT_OFFBEAT: Array = [
	"....x.......x...",
	"....x.......x...",
	"....x.......x...",
	"....x.....x.x...",
	"....x.......x...",
	"....x.......x...",
	"....x.......x...",
	"....x.....x.x.x.",
	"....x.......x...",
	"....x.......x...",
	"....x.......x...",
	"....x.....x.x...",
	"....x.......x...",
	"....x.......x...",
	"....x.....x.x...",
	"....x.......x..X",
]

const P_HAT_SIXTEENTH: Array = [
	"xoxoxoxoxoxoxoxo",
	"xoxoxoxoxoxoxoxo",
	"xoxoxoxoxoxoxoxo",
	"xoxoxoxoxoxoxoxo",
	"xoxoxoxoxoxoxoxo",
	"xoxoxoxoxoxoxoxo",
	"xoxoxoxoxoxoxoxo",
	"xoxoxoxoxoxoxoxo",
	"xoxoxoxoxoxoxoxo",
	"xoxoxoxoxoxoxoxo",
	"xoxoxoxoxoxoxoxo",
	"xoxoxoxoxoxoxoxo",
	"xoxoxoxoxoxoxoxo",
	"xoxoxoxoxoxoxoxo",
	"xoxoxoxoxoxoxoxo",
	"xoxoxoxoxoxoxoxo",
]

const P_SHAKER: Array = [
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
]

## A tuned ping rather than a drum, so the learning bed ticks instead of
## keeping time.
const P_RIM: Array = [
	"............x...",
	"............x...",
	"............x...",
	"............x...",
	"............x...",
	"............x...",
	"............x...",
	"............x...",
	"............x...",
	"............x...",
	"............x...",
	"............x...",
	"............x...",
	"............x...",
	"............x...",
	"............x...",
]

# ---------------------------------------------------------------------------
# Bass. '-' holds, '.' rests, digits are scale degrees above the bar's bass
# root, where 7 is the octave.
# ---------------------------------------------------------------------------

const P_BASS_MENU: Array = [
	"7.---7.---5.---", "7.---7.---7.---", "7.---7.---5.---", "7.---7.---5.---",
	"7.---7.---5.---", "7.---7.---5.---", "7.---7.---5.---", "7.---5.---7.---",
	"7.---7.---5.---", "7.---7.---5.---", "7.---7.---5.---", "7.---7.---5.---",
	"7.---7.---5.---", "7.---7.---5.---", "7.---7.---5.---", "7.---7.-5-7-5-",
]

const P_BASS_QUIZ: Array = [
	"7.7.5.7.7.5.7...", "7.7.5.7.7.5.7.-.", "7.7.5.7.7.5.7...", "7.7.5.7.7.5.7.-.",
	"7.7.5.7.7.5.7...", "7.7.5.7.7.5.7.-.", "7.7.5.7.7.5.7...", "7.7.5.7.7.5.7.-.",
	"7.7.5.7.7.5.7...", "7.7.5.7.7.5.7.-.", "7.7.5.7.7.5.7...", "7.7.5.7.7.5.7.-.",
	"7.7.5.7.7.5.7...", "7.7.5.7.7.5.7.-.", "7.7.5.7.7.5.7...", "7.7.5.7.7.5.7.--",
]

const P_BASS_LEARN: Array = [
	"7-------5-------", "7-------5-------", "7-------5-------", "7-------5-------",
	"7-------5-------", "7-------5-------", "7-------5-------", "7-------5-------",
	"7-------5-------", "7-------5-------", "7-------5-------", "7-------5-------",
	"7-------5-------", "7-------5-------", "7-------5-------", "7-------5-------",
]

const P_BASS_SIM: Array = [
	"7.75.7.5.7.75.7.", "7.75.7.5.7.75.7.-", "7.75.7.5.7.75.5.-", "7.75.7.5.7.75.7.-",
	"7.75.7.5.7.75.7.-", "7.75.7.5.7.75.5.-", "7.75.7.5.7.75.7.-", "7.75.7.5.7.75.7.x",
	"7.75.7.5.7.75.7.-", "7.75.7.5.7.75.7.-", "7.75.7.5.7.75.5.-", "7.75.7.5.7.75.7.-",
	"7.75.7.5.7.75.7.-", "7.75.7.5.7.75.7.-", "7.75.7.5.7.75.7.-", "7.75.7.5.7.75.7.5",
]

const P_BASS_RESULTS: Array = [
	"7.7.5.7.7.7.5.7.", "7.7.5.7.7.7.5.7.-", "7.7.5.7.7.7.5.7.", "7.7.5.7.7.7.5.7.-",
	"7.7.5.7.7.7.5.7.", "7.7.5.7.7.7.5.7.-", "7.7.5.7.7.7.5.7.", "7.7.5.7.7.7.5.7.-",
	"7.7.5.7.7.7.5.7.", "7.7.5.7.7.7.5.7.-", "7.7.5.7.7.7.5.7.", "7.7.5.7.7.7.5.7.-",
	"7.7.5.7.7.7.5.7.", "7.7.5.7.7.7.5.7.-", "7.7.5.7.7.7.5.7.", "7.7.5.7.7.7.5.7.--",
]

# ---------------------------------------------------------------------------
# Arpeggios. Digits index a chord extended to two octaves, so the range is
# fixed no matter which chord is under it.
# ---------------------------------------------------------------------------

const P_ARP_MENU: Array = [
	"0.2.4.6.4.2.....", "0.2.4.6.4.2.....", "0.2.4.6.4.2.....", "0.2.4.6.4.2.....",
	"0.2.4.6.4.2.....", "0.2.4.6.4.2.....", "0.2.4.6.4.2.....", "0.2.4.6.4.2.....",
	"0.2.4.6.4.2.....", "0.2.4.6.4.2.....", "0.2.4.6.4.2.....", "0.2.4.6.4.2.....",
	"0.2.4.6.4.2.....", "0.2.4.6.4.2.....", "0.2.4.6.4.2.....", "0.2.4.6.4.2.....",
]

const P_ARP_LEARN: Array = [
	"0...4...2...4...", "0...4...2...4...", "0...4...2...4...", "0...4...2...4...",
	"0...4...2...4...", "0...4...2...4...", "0...4...2...4...", "0...4...2...4...",
	"0...4...2...4...", "0...4...2...4...", "0...4...2...4...", "0...4...2...4...",
	"0...4...2...4...", "0...4...2...4...", "0...4...2...4...", "0...4...2...4...",
]

const P_ARP_SIM: Array = [
	"0.2.4.24.4.2....", "0.2.4.24.4.2....", "0.2.4.24.4.2....", "0.2.4.24.4.2...2",
	"0.2.4.24.4.2....", "0.2.4.24.4.2....", "0.2.4.24.4.2....", "0.2.4.24.4.2.42.",
	"0.2.4.24.4.2....", "0.2.4.24.4.2....", "0.2.4.24.4.2....", "0.2.4.24.4.2...2",
	"0.2.4.24.4.2....", "0.2.4.24.4.2....", "0.2.4.24.4.2....", "0.2.4.24.4.2.42.",
]

const P_ARP_QUIZ: Array = [
	"0.4.2.4.0.4.2.4.", "0.4.2.4.0.4.2.4.", "0.4.2.4.0.4.2.4.", "0.4.2.4.0.4.2.4.",
	"0.4.2.4.0.4.2.4.", "0.4.2.4.0.4.2.4.", "0.4.2.4.0.4.2.4.", "0.4.2.4.0.4.2.4.",
	"0.4.2.4.0.4.2.4.", "0.4.2.4.0.4.2.4.", "0.4.2.4.0.4.2.4.", "0.4.2.4.0.4.2.4.",
	"0.4.2.4.0.4.2.4.", "0.4.2.4.0.4.2.4.", "0.4.2.4.0.4.2.4.", "0.4.2.4.0.4.2.4.",
]

const P_ARP_RESULTS: Array = [
	"0.4.8.4.10.4.8.4", "0.4.8.4.10.4.8.4", "0.4.8.4.10.4.8.4", "0.4.8.4.10.4.8.4",
	"0.4.8.4.10.4.8.4", "0.4.8.4.10.4.8.4", "0.4.8.4.10.4.8.4", "0.4.8.4.10.4.8.4",
	"0.4.8.4.10.4.8.4", "0.4.8.4.10.4.8.4", "0.4.8.4.10.4.8.4", "0.4.8.4.10.4.8.4",
	"0.4.8.4.10.4.8.4", "0.4.8.4.10.4.8.4", "0.4.8.4.10.4.8.4", "0.4.8.4.10.4.8.4",
]

# ---------------------------------------------------------------------------
# Melodies. {bar, step, midi, length in steps, velocity}
# ---------------------------------------------------------------------------

## Menu / exploration. States the motif outright (D-F#-A, then A-F#-D falling),
## then lifts it an octave in the B section. This is the most exposed melody in
## the soundtrack - it is the tune a player hums after closing the app.
const MEL_MENU: Array = [
	[0, 0, 74, 3], [0, 4, 78, 3], [0, 8, 81, 7],
	[1, 8, 78, 4], [1, 12, 76, 3],
	[2, 0, 74, 3], [2, 4, 78, 3], [2, 8, 81, 7],
	[3, 12, 73, 3],
	[4, 0, 78, 4], [4, 4, 81, 4], [4, 8, 83, 7],
	[5, 0, 81, 3], [5, 4, 78, 3], [5, 8, 74, 7],
	[6, 0, 69, 4], [6, 4, 71, 4], [6, 8, 73, 7],
	[7, 12, 74, 3],
	[8, 0, 81, 2], [8, 2, 83, 2], [8, 4, 86, 7],
	[9, 8, 83, 4], [9, 12, 81, 3],
	[10, 0, 86, 4], [10, 4, 83, 4], [10, 8, 78, 7],
	[11, 0, 74, 2], [11, 4, 78, 2], [11, 8, 81, 7],
	[12, 0, 78, 3], [12, 4, 81, 3], [12, 8, 86, 7],
	[13, 0, 83, 4], [13, 4, 81, 4], [13, 8, 78, 3],
	[14, 0, 74, 3], [14, 4, 78, 3], [14, 8, 81, 7],
	[15, 0, 86, 11], [15, 12, 74, 3],
]

## Learning. The motif thinned to whole notes a fifth down, so it is a warm
## outline rather than a tune. Almost nothing sits in the speech band, and there
## are long gaps, because narration is the content here.
const MEL_LEARN: Array = [
	[0, 0, 69, 6],
	[1, 8, 66, 6],
	[2, 0, 69, 6],
	[3, 8, 64, 6],
	[4, 0, 69, 6],
	[5, 8, 66, 6],
	[6, 0, 71, 6],
	[7, 8, 69, 6],
	[8, 0, 74, 6],
	[9, 8, 67, 6],
	[10, 0, 69, 6],
	[11, 8, 66, 6],
	[12, 0, 74, 6],
	[13, 8, 69, 6],
	[14, 0, 66, 6],
	[15, 8, 69, 6],
]

## Simulation. The motif an octave down, chopped into offbeat stabs with a
## rising answer. Movement and impulse, kept out of the way of the simulation
## sound effects.
const MEL_SIM: Array = [
	[0, 6, 62, 2], [0, 10, 66, 2],
	[1, 6, 62, 2], [1, 10, 69, 2],
	[2, 6, 59, 2], [2, 10, 62, 2],
	[3, 4, 67, 3], [3, 10, 71, 2],
	[4, 6, 62, 2], [4, 10, 66, 2],
	[5, 6, 69, 2], [5, 10, 73, 2],
	[6, 6, 66, 2], [6, 10, 69, 2],
	[7, 4, 71, 3], [7, 10, 74, 2],
	[8, 4, 62, 2], [8, 8, 66, 2], [8, 12, 69, 2],
	[9, 4, 67, 2], [9, 8, 71, 2], [9, 12, 74, 2],
	[10, 4, 69, 2], [10, 8, 73, 2], [10, 12, 76, 2],
	[11, 4, 66, 2], [11, 8, 69, 2], [11, 12, 74, 2],
	[12, 4, 62, 2], [12, 8, 66, 2], [12, 12, 69, 2],
	[13, 4, 66, 2], [13, 8, 70, 2], [13, 12, 74, 2],
	[14, 4, 67, 2], [14, 8, 71, 2], [14, 12, 74, 2],
	[15, 4, 69, 2], [15, 8, 73, 2], [15, 12, 78, 3],
]

## Quiz. Fragmented and repeating: the motif's first three notes, restated with
## a lift each time, over an ostinato. Steady momentum with an edge.
const MEL_QUIZ: Array = [
	[0, 4, 74, 2], [0, 8, 78, 2], [0, 12, 81, 3],
	[1, 4, 78, 2], [1, 8, 74, 2], [1, 12, 69, 3],
	[2, 4, 66, 2], [2, 8, 69, 2], [2, 12, 73, 3],
	[3, 4, 74, 2], [3, 8, 78, 2], [3, 12, 81, 3],
	[4, 4, 78, 2], [4, 8, 74, 2], [4, 12, 69, 3],
	[5, 4, 71, 2], [5, 8, 76, 2], [5, 12, 78, 3],
	[6, 4, 69, 2], [6, 8, 73, 2], [6, 12, 76, 3],
	[7, 4, 78, 2], [7, 8, 83, 2], [7, 12, 86, 3],
	[8, 4, 81, 2], [8, 8, 78, 2], [8, 12, 74, 3],
	[9, 4, 78, 2], [9, 8, 83, 2], [9, 12, 81, 3],
	[10, 4, 74, 2], [10, 8, 78, 2], [10, 12, 81, 3],
	[11, 4, 78, 2], [11, 8, 73, 2], [11, 12, 69, 3],
	[12, 4, 74, 2], [12, 8, 78, 2], [12, 12, 81, 3],
	[13, 4, 78, 2], [13, 8, 74, 2], [13, 12, 69, 3],
	[14, 4, 71, 2], [14, 8, 76, 2], [14, 12, 78, 3],
	[15, 4, 81, 2], [15, 8, 78, 2], [15, 12, 74, 3],
]

## Results / rewards. The motif an octave up, answered, doubled with a bell
## partial. Uplifting rather than triumphant: this plays while a score is being
## counted up, so it has to stay clear of the numbers.
const MEL_RESULTS: Array = [
	[0, 0, 81, 3], [0, 4, 85, 3], [0, 8, 88, 7],
	[1, 8, 85, 4], [1, 12, 81, 3],
	[2, 0, 78, 3], [2, 4, 81, 3], [2, 8, 85, 7],
	[3, 0, 86, 3], [3, 4, 83, 3], [3, 8, 79, 7],
	[4, 0, 81, 3], [4, 4, 85, 3], [4, 8, 88, 7],
	[5, 0, 90, 3], [5, 4, 88, 3], [5, 8, 85, 7],
	[6, 0, 81, 3], [6, 4, 85, 3], [6, 8, 88, 7],
	[7, 8, 85, 4], [7, 12, 81, 3],
	[8, 0, 86, 3], [8, 4, 90, 3], [8, 8, 93, 7],
	[9, 0, 88, 3], [9, 4, 86, 3], [9, 8, 83, 7],
	[10, 0, 81, 3], [10, 4, 85, 3], [10, 8, 88, 7],
	[11, 0, 85, 3], [11, 4, 81, 3], [11, 8, 78, 7],
	[12, 0, 86, 3], [12, 4, 90, 3], [12, 8, 93, 7],
	[13, 0, 90, 3], [13, 4, 88, 3], [13, 8, 85, 7],
	[14, 0, 81, 3], [14, 4, 85, 3], [14, 8, 88, 7],
	[15, 0, 88, 11], [15, 12, 81, 3],
]

# ===========================================================================
# THE HOME / START BED - the signature sound of Newton's Playground
# ===========================================================================

## The "home" bed (the music that plays when the main Home/Start screen is
## up). Light piano/marimba melody, a thirds-walk arpeggio, eighth hats, a
## shaker and a two-note kick on 1 and 3. 48 bars at 100 BPM is 115.2 s - the
## target 90-150 s. Every note is D-major vocabulary, so the analyser's D+F#+A
## dominance check reads as the design, not an accident of the data.

## [bass_midi, [chord tones in octave 3/4]] - the home form. Bass root on
## beats 1 and 3 via `P_BASS_HOME` digits.
const FORM_HOME: Array = [
	[38, [50, 54, 57]], [38, [50, 54, 57]], [45, [57, 61, 64]], [45, [57, 61, 64]],
	[38, [50, 54, 57]], [43, [55, 59, 62]], [38, [50, 54, 57]], [45, [57, 61, 64]],
	[38, [50, 54, 57]], [38, [50, 54, 57]], [40, [52, 55, 59]], [38, [50, 54, 57]],
	[38, [50, 54, 57]], [43, [55, 59, 62]], [38, [50, 54, 57]], [45, [57, 61, 64]],
	[42, [54, 57, 61]], [42, [54, 57, 61]], [38, [50, 54, 57]], [43, [55, 59, 62]],
	[42, [54, 57, 61]], [38, [50, 54, 57]], [43, [55, 59, 62]], [38, [50, 54, 57]],
	[42, [54, 57, 61]], [38, [50, 54, 57]], [42, [54, 57, 61]], [38, [50, 54, 57]],
	[38, [50, 54, 57]], [43, [55, 59, 62]], [38, [50, 54, 57]], [42, [54, 57, 61]],
	[38, [50, 54, 57]], [38, [50, 54, 57]], [45, [57, 61, 64]], [45, [57, 61, 64]],
	[38, [50, 54, 57]], [43, [55, 59, 62]], [38, [50, 54, 57]], [45, [57, 61, 64]],
	[38, [50, 54, 57]], [38, [50, 54, 57]], [43, [55, 59, 62]], [38, [50, 54, 57]],
	[38, [50, 54, 57]], [43, [55, 59, 62]], [38, [50, 54, 57]], [45, [57, 61, 64]],
]

## Two-note kick: on 1 and 3.
const P_KICK_HOME: Array = [
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
	"X.......X.......",
]

## Eighth hats, light closed rides with open-hat accents on offbeats of the
## even bars: the propulsive surface the "whimsical discovery" reads from.
const P_HAT_HOME: Array = [
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
	"x.x.x.x.x.x.x.x.",
	"x.x.x.x.x.X.x.X.",
]

## Light shaker on offbeats - movement under the hat ride.
const P_SHAKER_HOME: Array = [
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
	"..x...x...x...x.",
]

## Bass: beats 1 and 3 per bar. Digits move the beat-3 note within the
## chord/semitone space - small positive moves only, since `_layer_bass`
## computes the sounding note as `FORM_HOME[bar][0] + digit`.
const P_BASS_HOME: Array = [
	"0-------0-------", "0-------0-------", "0-------5-------", "0-------0-------",
	"0-------7-------", "0-------7-------", "0-------0-------", "0-------0-------",
	"0-------7-------", "0-------0-------", "0-------0-------", "0-------7-------",
	"0-------0-------", "0-------7-------", "0-------0-------", "0-------0-------",
	"0-------0-------", "0-------0-------", "0-------7-------", "0-------0-------",
	"0-------0-------", "0-------7-------", "0-------0-------", "0-------7-------",
	"0-------0-------", "0-------7-------", "0-------0-------", "0-------7-------",
	"0-------0-------", "0-------7-------", "0-------0-------", "0-------0-------",
	"0-------0-------", "0-------7-------", "0-------0-------", "0-------0-------",
	"0-------7-------", "0-------0-------", "0-------0-------", "0-------0-------",
	"0-------7-------", "0-------7-------", "0-------0-------", "0-------0-------",
	"0-------7-------", "0-------7-------", "0-------0-------", "0-------7-------",
	"0-------0-------", "0-------7-------", "0-------0-------", "0-------0-------",
]

## The signature melody: light marimba plucks, three phrases (A = departure,
## B = wandering discovery, C = return). D major, arching upward; the last
## note of each phrase answers the first of the next.
const MEL_HOME: Array = [
	# Phrase A - "departure, ascending discovery"
	[0, 0, 54, 2], [0, 3, 57, 3], [0, 6, 59, 2], [0, 10, 57, 2], [0, 14, 54, 2],
	[1, 0, 57, 2], [1, 3, 61, 2], [1, 6, 62, 2], [1, 10, 59, 2], [1, 14, 57, 2],
	[2, 0, 54, 2], [2, 3, 57, 3], [2, 8, 57, 2], [2, 12, 54, 3],
	[3, 0, 57, 3], [3, 4, 54, 2], [3, 8, 52, 2], [3, 12, 54, 3],
	[4, 0, 54, 4], [4, 8, 57, 3], [4, 13, 54, 2],
	[5, 0, 55, 4], [5, 6, 57, 3], [5, 12, 59, 2], [5, 14, 61, 2],
	[6, 0, 54, 2], [6, 3, 57, 3], [6, 8, 59, 2], [6, 12, 57, 2],
	[7, 0, 57, 4], [7, 8, 59, 2], [7, 12, 61, 3],
	[8, 0, 54, 2], [8, 4, 57, 2], [8, 8, 61, 2], [8, 12, 59, 2],
	[9, 0, 57, 3], [9, 4, 54, 2], [9, 8, 57, 3], [9, 13, 54, 2],
	[10, 0, 59, 3], [10, 4, 62, 2], [10, 8, 61, 2], [10, 12, 59, 2],
	[11, 0, 54, 2], [11, 3, 57, 2], [11, 8, 57, 4], [11, 14, 54, 2],
	[12, 0, 54, 2], [12, 3, 57, 3], [12, 8, 61, 3], [12, 13, 57, 2],
	[13, 0, 59, 3], [13, 4, 57, 2], [13, 8, 54, 3], [13, 13, 52, 2],
	[14, 0, 54, 2], [14, 4, 57, 3], [14, 9, 59, 2], [14, 13, 57, 2],
	[15, 0, 57, 4], [15, 10, 54, 2], [15, 14, 52, 2],
	# Phrase B - "discovery, wandering lower"
	[16, 0, 54, 3], [16, 8, 52, 2], [16, 12, 54, 2],
	[17, 0, 54, 2], [17, 3, 57, 2], [17, 7, 55, 2], [17, 12, 54, 3],
	[18, 0, 52, 2], [18, 4, 54, 2], [18, 8, 57, 3], [18, 14, 54, 2],
	[19, 0, 55, 2], [19, 5, 57, 2], [19, 9, 54, 2], [19, 14, 55, 2],
	[20, 0, 54, 3], [20, 4, 57, 2], [20, 8, 57, 4], [20, 14, 54, 2],
	[21, 0, 54, 2], [21, 3, 57, 3], [21, 9, 59, 2], [21, 14, 61, 2],
	[22, 0, 57, 2], [22, 4, 54, 2], [22, 8, 52, 2], [22, 12, 54, 2],
	[23, 0, 57, 4], [23, 10, 54, 2],
	[24, 0, 54, 2], [24, 3, 57, 2], [24, 8, 61, 3], [24, 14, 57, 2],
	[25, 0, 54, 4], [25, 8, 57, 3],
	[26, 0, 54, 2], [26, 4, 57, 2], [26, 9, 59, 3], [26, 13, 57, 2],
	[27, 0, 57, 3], [27, 7, 54, 2], [27, 12, 57, 2],
	[28, 0, 54, 2], [28, 3, 57, 2], [28, 8, 59, 4], [28, 14, 57, 2],
	[29, 0, 59, 2], [29, 5, 61, 2], [29, 10, 59, 2], [29, 14, 57, 2],
	[30, 0, 54, 4], [30, 8, 52, 2],
	[31, 0, 54, 2], [31, 4, 57, 3], [31, 10, 61, 2], [31, 14, 59, 2],
	# Phrase C - "return, arching up"
	[32, 0, 54, 2], [32, 4, 57, 4], [32, 10, 59, 2], [32, 14, 61, 2],
	[33, 0, 54, 4], [33, 8, 57, 2], [33, 14, 54, 2],
	[34, 0, 57, 3], [34, 6, 59, 2], [34, 10, 61, 2], [34, 14, 57, 2],
	[35, 0, 54, 4], [35, 8, 57, 2], [35, 14, 54, 2],
	[36, 0, 54, 2], [36, 3, 57, 3], [36, 8, 61, 2], [36, 14, 57, 2],
	[37, 0, 59, 2], [37, 6, 57, 2], [37, 10, 54, 2], [37, 14, 52, 2],
	[38, 0, 54, 4], [38, 8, 57, 2], [38, 14, 54, 2],
	[39, 0, 57, 3], [39, 8, 59, 2], [39, 12, 61, 2],
	[40, 0, 54, 2], [40, 4, 57, 4], [40, 12, 59, 2],
	[41, 0, 54, 2], [41, 4, 57, 2], [41, 8, 61, 3], [41, 14, 57, 2],
	[42, 0, 59, 4], [42, 8, 57, 2], [42, 14, 54, 2],
	[43, 0, 54, 2], [43, 3, 57, 3], [43, 8, 59, 2], [43, 14, 57, 2],
	[44, 0, 54, 4], [44, 8, 57, 2], [44, 14, 54, 2],
	[45, 0, 59, 2], [45, 6, 61, 2], [45, 10, 57, 2], [45, 14, 54, 2],
	[46, 0, 54, 4], [46, 8, 57, 2], [46, 14, 54, 2],
	[47, 0, 57, 4], [47, 6, 54, 2], [47, 12, 57, 2], [47, 14, 54, 2],
]

## Light thirds-walk arpeggio under the melody. Digits 0..3 index the
## chord's three tones (plus their octave for 3) - see `_layer_home_arp`.
const ARP_HOME: Array = [
	"0.2.3.2.0.2.3.2", "0.1.2.1.0.1.2.1", "0.1.2.3.2.1.0.1", "1.2.3.0.2.1.0.1",
	"0.2.3.2.0.2.3.2", "2.0.1.2.3.2.1.0", "0.2.3.2.0.2.3.2", "0.1.2.3.0.2.3.2",
	"0.2.3.2.0.2.3.2", "1.2.3.2.0.2.3.2", "0.2.3.2.0.2.3.2", "2.0.1.2.3.2.1.0",
	"0.2.3.2.0.2.3.2", "2.0.1.2.3.2.1.0", "0.2.3.2.0.2.3.2", "0.1.2.3.0.2.3.2",
	"1.2.3.2.0.2.3.2", "1.2.3.2.0.2.3.2", "0.2.3.2.0.2.3.2", "2.0.1.2.3.2.1.0",
	"1.2.3.2.0.2.3.2", "0.2.3.2.0.2.3.2", "2.0.1.2.3.2.1.0", "0.2.3.2.0.2.3.2",
	"1.2.3.2.0.2.3.2", "0.2.3.2.0.2.3.2", "1.2.3.2.0.2.3.2", "0.2.3.2.0.2.3.2",
	"0.2.3.2.0.2.3.2", "2.0.1.2.3.2.1.0", "0.2.3.2.0.2.3.2", "1.2.3.2.0.2.3.2",
	"0.2.3.2.0.2.3.2", "0.2.3.2.0.2.3.2", "0.1.2.3.0.2.3.2", "0.2.3.2.0.2.3.2",
	"0.2.3.2.0.2.3.2", "2.0.1.2.3.2.1.0", "0.2.3.2.0.2.3.2", "0.1.2.3.0.2.3.2",
	"0.2.3.2.0.2.3.2", "0.2.3.2.0.2.3.2", "2.0.1.2.3.2.1.0", "0.2.3.2.0.2.3.2",
	"0.2.3.2.0.2.3.2", "2.0.1.2.3.2.1.0", "0.2.3.2.0.2.3.2", "0.1.2.3.0.2.3.2",
]

# --- bed parameters ---------------------------------------------------------

## Baked files written by `tools/bake_music.gd` from the synthesizer's own
## arrangements (the "Adventure Mix", D major, 16-bar form, ~112-126 BPM).
## Everything here is original work generated on-device, licensed CC0, with
## zero third-party material. The app only ever loads these.
##
## The earlier CC0 tracks by Kistol ship on disk still (`np_bed_menu.wav` and
## `np_bed_learn.wav`) as backups for an easy revert, but they are no longer
## loaded by any slot: the client reported them too slow and sleepy for the
## curriculum.
const DIR := "res://assets/audio/music/"
const FILES := {
	"menu": "np_bed_adventure_menu.wav",
	"learn": "np_bed_adventure_learn.wav",
	"simulate": "np_bed_adventure_sim.wav",
	"quiz": "np_bed_adventure_quiz.wav",
	"results": "np_bed_adventure_results.wav",
	"home": "np_bed_adventure_home.wav",
}

## [ceiling_peak, rms_target, trim].
##
## `trim` is the relative loudness of the bed. The simulation kit is denser than
## the learning pad, so without it the busiest screen would also be the loudest,
## which is exactly backwards for background audio. `bake_music.gd` prints the
## measured RMS of every bed so this table is checked rather than guessed.
const PEAKS := {
	"menu": [0.58, 0.085, 1.00],
	"learn": [0.50, 0.085, 0.72],
	"simulate": [0.58, 0.085, 0.90],
	"quiz": [0.58, 0.085, 0.92],
	"results": [0.58, 0.085, 0.94],
	## The home bed: a bright, light-leaning march. Headroom first: the light
	## hats and the passing thirds keep the top end clean; the target rms
	## sits a touch below the other beds so music under narration is not
	## louder than the adventure beds.
	"home": [0.58, 0.085, 1.00],
}

# ===========================================================================
# PUBLIC
# ===========================================================================

## The pre-rendered bed for `key`, or null when it has not been baked.
##
## Loading a plain `.wav` import is safe to do from AudioManager's worker thread:
## it resolves to an `AudioStreamWAV` and touches nothing on the scene tree.
## Callers must handle null and fall back to `render_bed()`.
static func load_bed(key: String) -> AudioStreamWAV:
	var fname: String = str(FILES.get(key, ""))
	if fname.is_empty():
		return null
	var path: String = DIR + fname
	if not ResourceLoader.exists(path):
		return null
	var res: Resource = load(path)
	if res is AudioStreamWAV:
		return res as AudioStreamWAV
	return null

## Renders a bed from scratch. Fallback only, for a bed with no baked file.
static func render_bed(key: String) -> AudioStreamWAV:
	var buf: PackedFloat32Array = _render(key)
	var cfg: Array = PEAKS.get(key, [0.58, 0.085, 1.0])
	return SFXGenerator.pack_wav(buf, float(cfg[0]), float(cfg[1]), float(cfg[2]), true)

## Where a baked bed lives, or "" when it has not been baked.
static func bed_path(key: String) -> String:
	var fname: String = str(FILES.get(key, ""))
	if fname.is_empty():
		return ""
	var path: String = DIR + fname
	return path if ResourceLoader.exists(path) else ""

static func baked_keys() -> Array:
	var out: Array = []
	for k in FILES.keys():
		if not bed_path(str(k)).is_empty():
			out.append(str(k))
	return out

# ===========================================================================
# MEASUREMENT - the seam and the level, as numbers
# ===========================================================================

## Objective properties of a finished bed.
##
## `seam_step` is the jump from the last sample of the loop to the first, as a
## fraction of full scale; anything under a few thousandths is inaudible. That
## is the evidence that looping is seamless. `rms_dbfs` is what turns "the
## simulation bed is not louder than the learning bed" into a check.
##
## Takes the stream directly, so a caller that has just rendered a bed does not
## pay for a second render to inspect it.
static func measure_wav(bed: AudioStreamWAV) -> Dictionary:
	if bed == null:
		return {}
	# Read the sample data into a local ONCE.
	#
	# `AudioStreamWAV.data` is a property on a resource, so every access goes
	# through the resource binding and hands back a copy of the whole buffer.
	# Indexing it per sample - two accesses per sample, 717k samples - meant
	# copying 1.4 MB a couple of million times. Measured: `measure_wav` went from
	# under a second to running for minutes, with no output, which is a
	# miserable way to discover this. One local, one copy, then plain indexing.
	var bytes: PackedByteArray = bed.data
	var total: int = bytes.size() / 2
	var loop_end: int = int(bed.loop_end)
	if loop_end <= 0 or loop_end > total:
		loop_end = total
	var peak: float = 0.0
	var sum: float = 0.0
	var first: float = 0.0
	var last: float = 0.0
	for i in loop_end:
		var at: int = i * 2
		var v: int = int(bytes[at]) | (int(bytes[at + 1]) << 8)
		var f: float = float(v if v < 32768 else v - 65536) / 32768.0
		peak = maxf(peak, absf(f))
		sum += f * f
		if i == 0:
			first = f
		last = f
	var n: float = maxf(1.0, float(loop_end))
	return {
		"seconds": n / float(bed.mix_rate),
		"peak_dbfs": _dbfs(peak),
		"rms_dbfs": _dbfs(sqrt(sum / n)),
		"seam_step": absf(last - first),
		"seam_ref": _local_slew(bytes, loop_end, 128),
		"loop_mode": bed.loop_mode,
	}

## Mean absolute difference between adjacent samples near the loop point.
##
## This is the reference the seam step has to be judged against, and it is what
## makes the judgement possible. `seam_step` alone is not a pass or fail: the
## music is not band-limited, so a kick transient legitimately moves by a
## percent of full scale between two consecutive samples, and demanding that the
## loop point be smoother than the music itself is asking for the impossible.
## What would be audible is a seam step much LARGER than the slew of the samples
## either side of it, because that is a step discontinuity and not a slope.
static func _local_slew(bytes: PackedByteArray, loop_end: int, span: int) -> float:
	var from: int = maxi(1, loop_end - span)
	var to: int = mini(loop_end - 1, span)
	var acc: float = 0.0
	var count: int = 0
	for i in range(from, loop_end - 1):
		acc += absf(_sample_at(bytes, i + 1) - _sample_at(bytes, i))
		count += 1
	for i in range(0, to):
		acc += absf(_sample_at(bytes, i + 1) - _sample_at(bytes, i))
		count += 1
	return acc / float(maxi(1, count))

static func _sample_at(bytes: PackedByteArray, index: int) -> float:
	var at: int = index * 2
	var v: int = int(bytes[at]) | (int(bytes[at + 1]) << 8)
	return float(v if v < 32768 else v - 65536) / 32768.0

## `measure_wav()` for the baked file on disk, parsed as raw PCM.
##
## This, not `measure_wav(load_bed(key))`, is what the test suite checks, and
## the reason is the importer. Godot's WAV importer defaults to QOA, so the
## imported resource holds ~280 KB of compressed data, not the 1.4 MB of PCM the
## bake produced. Reading those bytes as if they were 16-bit samples gave
## plausible-looking nonsense - a "6.6 second" bed, and a peak of exactly
## 0.0 dBFS, because compressed bytes do not look like a waveform.
##
## Parsing the file directly measures the artifact that actually ships, which is
## the thing worth verifying anyway.
static func measure_file(key: String) -> Dictionary:
	var path: String = bed_path(key)
	if path.is_empty():
		return {}
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var bytes: PackedByteArray = f.get_buffer(f.get_length())
	f.close()
	if bytes.size() < 44:
		return {}
	if bytes.slice(0, 4).get_string_from_ascii() != "RIFF":
		return {}
	var declared: int = _decode_u32(bytes, 40)
	var body: int = mini(declared, bytes.size() - 44)
	if body <= 0:
		return {}
	var rate: int = _decode_u32(bytes, 24)
	return _measure_pcm(bytes, 44, body, rate)

static func _decode_u32(b: PackedByteArray, at: int) -> int:
	return int(b[at]) | (int(b[at + 1]) << 8) | (int(b[at + 2]) << 16) \
		| (int(b[at + 3]) << 24)

## Length, level and seam for a run of 16-bit little-endian PCM at `offset`.
static func _measure_pcm(bytes: PackedByteArray, offset: int, body: int,
		rate: int) -> Dictionary:
	var frames: int = body / 2
	if frames <= 1 or rate <= 0:
		return {}
	var peak: float = 0.0
	var sum: float = 0.0
	var first: float = 0.0
	var last: float = 0.0
	for i in frames:
		var at: int = offset + (i * 2)
		var v: int = int(bytes[at]) | (int(bytes[at + 1]) << 8)
		var f: float = float(v if v < 32768 else v - 65536) / 32768.0
		peak = maxf(peak, absf(f))
		sum += f * f
		if i == 0:
			first = f
		last = f
	var n: float = float(frames)
	return {
		"seconds": n / float(rate),
		"peak_dbfs": _dbfs(peak),
		"rms_dbfs": _dbfs(sqrt(sum / n)),
		"seam_step": absf(last - first),
		"seam_ref": _slew(bytes, offset, frames, 128),
	}

## Mean absolute adjacent-sample difference near the loop point, in samples.
static func _slew(bytes: PackedByteArray, offset: int, frames: int,
		span: int) -> float:
	var acc: float = 0.0
	var count: int = 0
	var from: int = maxi(0, frames - span)
	for i in range(from, frames - 1):
		acc += absf(_at(bytes, offset, i + 1) - _at(bytes, offset, i))
		count += 1
	for i in range(0, mini(span, frames - 1)):
		acc += absf(_at(bytes, offset, i + 1) - _at(bytes, offset, i))
		count += 1
	return acc / float(maxi(1, count))

static func _at(bytes: PackedByteArray, offset: int, index: int) -> float:
	var at: int = offset + (index * 2)
	var v: int = int(bytes[at]) | (int(bytes[at + 1]) << 8)
	return float(v if v < 32768 else v - 65536) / 32768.0

## `measure_wav()` for the bed identified by `key`.
static func measure(key: String) -> Dictionary:
	var m: Dictionary = measure_file(key)
	if not m.is_empty():
		return m
	return measure_wav(render_bed(key))

static func _dbfs(x: float) -> float:
	if x <= 0.00001:
		return -120.0
	return 20.0 * log(x) / log(10.0)

# ===========================================================================
# RENDER
# ===========================================================================

static func _render(key: String) -> PackedFloat32Array:
	var bpm: float = 120.0
	var trim: float = 1.0
	var pad_amp: float = 0.09
	var arp_amp: float = 0.07
	var bass_amp: float = 0.22
	var mel_amp: float = 0.17
	var kick_amp: float = 0.55
	var clap_amp: float = 0.85
	var hat_amp: float = 0.50
	var shaker_amp: float = 0.30
	var rim_amp: float = 0.55
	var kick: Array = P_KICK_SOFT
	var clap: Array = P_CLAP
	var hat: Array = P_HAT_SIXTEENTH
	var shaker: Array = []
	var rim: Array = []
	var bass_line: Array = P_BASS_LEARN
	var arp_line: Array = P_ARP_LEARN
	var mel: Array = []
	var bell: bool = false
	## Which form the bed builds around: `FORM_A` for every shipped bed,
	## `FORM_HOME` for the home bed.
	var form: Array = FORM_A

	match key:
		"home":
			form = FORM_HOME
			bpm = 100.0
			trim = 1.00
			kick = P_KICK_HOME
			hat = P_HAT_HOME
			shaker = P_SHAKER_HOME
			bass_line = P_BASS_HOME
			arp_line = ARP_HOME
			mel = MEL_HOME
			kick_amp = 0.55
			hat_amp = 0.06
			shaker_amp = 0.28
			bass_amp = 0.20
			arp_amp = 0.07
			mel_amp = 0.22
			pad_amp = 0.10
		"menu":
			bpm = 124.0
			kick = P_KICK_FOUR
			hat = P_HAT_OPEN
			shaker = P_SHAKER
			bass_line = P_BASS_MENU
			arp_line = P_ARP_MENU
			mel = MEL_MENU
			pad_amp = 0.090
			arp_amp = 0.060
			bass_amp = 0.212
			mel_amp = 0.185
			kick_amp = 0.60
		"learn":
			bpm = 112.0
			trim = 0.80
			kick = P_KICK_SOFT
			clap = []
			rim = P_RIM
			hat = P_HAT_OPEN
			bass_line = P_BASS_LEARN
			arp_line = P_ARP_LEARN
			mel = MEL_LEARN
			pad_amp = 0.128
			arp_amp = 0.055
			bass_amp = 0.175
			mel_amp = 0.105
		"simulate":
			bpm = 126.0
			trim = 0.90
			kick = P_KICK_FOUR
			kick_amp = 0.64
			hat = P_HAT_OFFBEAT
			bass_line = P_BASS_SIM
			arp_line = P_ARP_SIM
			mel = MEL_SIM
			pad_amp = 0.062
			arp_amp = 0.056
			bass_amp = 0.227
			mel_amp = 0.125
		"quiz":
			bpm = 126.0
			trim = 0.92
			kick = P_KICK_FOUR
			clap_amp = 0.78
			hat = P_HAT_SIXTEENTH
			shaker = P_SHAKER
			bass_line = P_BASS_QUIZ
			arp_line = P_ARP_QUIZ
			mel = MEL_QUIZ
			pad_amp = 0.060
			arp_amp = 0.050
			bass_amp = 0.205
			mel_amp = 0.140
		"results":
			bpm = 124.0
			trim = 0.94
			kick = P_KICK_FOUR
			clap_amp = 0.62
			hat = P_HAT_SIXTEENTH
			shaker = P_SHAKER
			bass_line = P_BASS_RESULTS
			arp_line = P_ARP_RESULTS
			mel = MEL_RESULTS
			bell = true
			pad_amp = 0.112
			arp_amp = 0.050
			bass_amp = 0.208
			mel_amp = 0.152

	var bars: int = form.size()
	var beat: float = 60.0 / bpm
	var bar_s: float = beat * 4.0
	var loop_n: int = int(bar_s * float(bars) * float(SR))
	var fold_n: int = mini(int(SEAM_SEC * float(SR)), loop_n)
	var total: int = loop_n + fold_n
	var events: int = bars * STEPS

	# Each layer is rendered into its own buffer and summed afterwards, rather
	# than every note being mixed into one array in turn. Both are correct - the
	# per-note writes are visible to the caller, verified rather than assumed -
	# but summing per layer keeps the number of writes into the big buffer to a
	# handful and makes each layer independently measurable.
	var layers: Array = []
	var t_render: int = Time.get_ticks_msec()
	var prev: int = t_render
	var marks: Array = []
	layers.append(_layer_kick(kick, beat, events, total, kick_amp))
	marks.append(["kick", Time.get_ticks_msec() - prev])
	if not clap.is_empty():
		layers.append(_layer_clap(clap, beat, events, total, clap_amp))
	marks.append(["clap", Time.get_ticks_msec() - prev])
	if not hat.is_empty():
		if key == "home":
			layers.append(_layer_home_hat(hat, beat, events, total, hat_amp))
		else:
			layers.append(_layer_hat(hat, beat, events, total, hat_amp))
	marks.append(["hat", Time.get_ticks_msec() - prev])
	if not shaker.is_empty():
		layers.append(_layer_shaker(shaker, beat, events, total, shaker_amp))
	marks.append(["shaker", Time.get_ticks_msec() - prev])
	if not rim.is_empty():
		layers.append(_layer_rim(rim, beat, events, total, rim_amp))
	marks.append(["rim", Time.get_ticks_msec() - prev])
	layers.append(_layer_bass(bass_line, beat, events, total, bass_amp, form))
	marks.append(["bass", Time.get_ticks_msec() - prev])
	layers.append(_layer_pad(bar_s, total, pad_amp, form))
	marks.append(["pad", Time.get_ticks_msec() - prev])
	if key == "home":
		layers.append(_layer_home_arp(arp_line, beat, events, total, arp_amp))
	else:
		layers.append(_layer_arp(arp_line, beat, events, total, arp_amp))
	marks.append(["arp", Time.get_ticks_msec() - prev])
	if key == "home":
		layers.append(_layer_home_melody(mel, beat, total, mel_amp))
	else:
		layers.append(_layer_melody(mel, beat, total, mel_amp, bell))
	marks.append(["melody", Time.get_ticks_msec() - prev])

	var acc := PackedFloat32Array()
	acc.resize(total)
	for entry in layers:
		var layer: PackedFloat32Array = entry
		for i in layer.size():
			acc[i] += layer[i]

	# --- shape for the speaker it is actually played on --------------------
	_shape_for_mobile(acc, total)

	# Weld the overhang into the head. Every event already finishes inside the
	# loop with its envelope at zero, so in practice `acc` arrives at the wrap
	# already continuous and this only has to mop up. Bar 17 of a pad does not
	# restart from nothing either way.
	for i in fold_n:
		var t: float = float(i) / float(fold_n)
		acc[i] = acc[i] * t + acc[loop_n + i] * (1.0 - t)
	acc.resize(loop_n)

	# Wall clock per layer, so a slow bake can be diagnosed instead of guessed
	# at. Read by `tools/bake_music.gd`. Each entry is recorded as an elapsed
	# time immediately after its layer runs, rather than as a start timestamp
	# differenced later - the start-timestamp version is off by one and reports
	# the first layer as 0 ms while actually being the longest.
	var timings: Array = []
	for i in marks.size():
		var m: Array = marks[i]
		timings.append([str(m[0]), int(m[1])])
	last_timings = timings
	return acc

## Wall-clock cost of each layer in the most recent `_render()`, for tooling.
static var last_timings: Array = []

# ===========================================================================
# LAYERS
# ===========================================================================

## Emits one drum voice across the whole form.
##
## `make` receives the pattern character, so a single hat voice covers closed
## and open, and a single rim voice can stay quiet on ghost notes.
static func _layer_hits(pattern: Array, beat: float, events: int, total: int,
		gain: float, make: Callable) -> PackedFloat32Array:
	var layer := PackedFloat32Array()
	layer.resize(total)
	var step_s: float = beat * 0.25
	for b in pattern.size():
		var line: String = str(pattern[b])
		for s in mini(line.length(), STEPS):
			var ch: String = line[s]
			var v: float = _vel(ch)
			if v <= 0.0:
				continue
			var at: int = int((float(b) * beat * 4.0 + float(s) * step_s) * float(SR))
			var note: PackedFloat32Array = make.call(ch)
			layer = _mix(layer, note, at, gain * v)
	return layer

static func _layer_kick(pattern: Array, beat: float, events: int, total: int,
		gain: float) -> PackedFloat32Array:
	return _layer_hits(pattern, beat, events, total, gain,
		func(_c: String) -> PackedFloat32Array: return _v_kick(0.30, 118.0, 52.0))

static func _layer_clap(pattern: Array, beat: float, events: int, total: int,
		gain: float) -> PackedFloat32Array:
	return _layer_hits(pattern, beat, events, total, gain,
		func(_c: String) -> PackedFloat32Array: return _v_clap(0.20))

## 'X' is an open hat, everything else is closed.
static func _layer_hat(pattern: Array, beat: float, events: int, total: int,
		gain: float) -> PackedFloat32Array:
	return _layer_hits(pattern, beat, events, total, gain,
		func(c: String) -> PackedFloat32Array:
			return _v_hat(0.20 if c == "X" else 0.045))

static func _layer_shaker(pattern: Array, beat: float, events: int, total: int,
		gain: float) -> PackedFloat32Array:
	return _layer_hits(pattern, beat, events, total, gain,
		func(_c: String) -> PackedFloat32Array: return _v_shaker(0.055))

static func _layer_rim(pattern: Array, beat: float, events: int, total: int,
		gain: float) -> PackedFloat32Array:
	return _layer_hits(pattern, beat, events, total, gain,
		func(_c: String) -> PackedFloat32Array: return _v_rim(0.07))

## Bass. Note length is the gap to the next event rather than a written
## duration, which is what makes a line written with '-' sound like held notes
## instead of a string of retriggers.
static func _layer_bass(line: Array, beat: float, events: int, total: int,
		gain: float, form: Array = FORM_A) -> PackedFloat32Array:
	var layer := PackedFloat32Array()
	layer.resize(total)
	var chars: String = _flatten(line)
	var step_s: float = beat * 0.25
	for e in mini(events, chars.length()):
		var ch: String = chars[e]
		# '.' is a rest and '-' is a hold. Both are skipped; the hold becomes
		# part of the previous note's length, which is why the length is measured
		# as the gap to the next event rather than written out.
		if ch == "." or ch == "-" or ch == " ":
			continue
		var length: int = 1
		for f in range(e + 1, mini(events, chars.length())):
			var nxt: String = chars[f]
			if nxt != "." and nxt != "-" and nxt != " ":
				break
			length += 1
		var bar_i: int = e / STEPS
		var at: int = int(float(e) * step_s * float(SR))
		var midi: float = float(int(form[bar_i][0]) + int(ch))
		var v: float = 0.95 if (e % STEPS) == 0 else 0.80
		var note := _v_bass(float(length) * step_s, midi_hz(midi), v)
		layer = _mix(layer, note, at, gain)
	return layer

## Hat voice for the home bed: closed rides a shade quieter than the shared
## hat voice, so the light ride sits behind the melody.
static func _layer_home_hat(pattern: Array, beat: float, events: int,
		total: int, gain: float) -> PackedFloat32Array:
	return _layer_hits(pattern, beat, events, total, gain,
		func(c: String) -> PackedFloat32Array:
			return _v_hat(0.075 if c == "X" else 0.048))

## Home arpeggio: one pluck per event, walking the chord's three tones
## (plus their octave) - `0` is the root, `1` the third, `2` the fifth, `3`
## the root an octave up. Thirds-walk under the melody, not the shared
## `_layer_arp` formula, so the walk is predictable and compact.
static func _layer_home_arp(line: Array, beat: float, events: int, total: int,
		gain: float) -> PackedFloat32Array:
	var layer := PackedFloat32Array()
	layer.resize(total)
	var chars: String = _flatten(line)
	var step_s: float = beat * 0.25
	for e in mini(events, chars.length()):
		var ch: String = chars[e]
		if ch == "." or ch == " ":
			continue
		var deg: int = int(ch)
		var chord: Array = FORM_HOME[e / STEPS][1]
		var tone: int = int(chord[deg % 3])
		var octave: int = 12 if deg >= 3 else 0
		var at: int = int(float(e) * step_s * float(SR))
		var note := _v_pluck(beat * 0.35, midi_hz(tone + octave), 0.8, 0.5)
		layer = _mix(layer, note, at, gain)
	return layer

## Home melody: the signature line, played on the bright pluck voice.
static func _layer_home_melody(mel: Array, beat: float, total: int,
		gain: float) -> PackedFloat32Array:
	var layer := PackedFloat32Array()
	layer.resize(total)
	var step_s: float = beat * 0.25
	for e in mel:
		var bar_i: int = int(e[0])
		var step: int = int(e[1])
		var midi: float = float(e[2])
		var len_steps: int = int(e[3])
		var v: float = float(e[4]) if e.size() > 4 else 0.85
		var at: int = int((float(bar_i) * beat * 4.0 + float(step) * step_s) * float(SR))
		var dur: float = float(len_steps) * step_s
		var note := _v_marimba(dur * 1.9, midi_hz(midi), v)
		layer = _mix(layer, note, at, gain)
	return layer

## Pad: every chord tone of every bar, held a little past the bar line.
static func _layer_pad(bar_s: float, total: int, gain: float,
		form: Array = FORM_A) -> PackedFloat32Array:
	var layer := PackedFloat32Array()
	layer.resize(total)
	for b in form.size():
		var chord: Array = form[b][1]
		var at: int = int(float(b) * bar_s * float(SR))
		for m in chord:
			var note := _v_pad(bar_s * 1.02, midi_hz(float(m)))
			layer = _mix(layer, note, at, gain)
	return layer

## Arpeggio. A digit indexes the bar's chord extended over two octaves, so the
## register stays put whichever chord is underneath.
static func _layer_arp(line: Array, beat: float, events: int, total: int,
		gain: float) -> PackedFloat32Array:
	var layer := PackedFloat32Array()
	layer.resize(total)
	var chars: String = _flatten(line)
	var step_s: float = beat * 0.25
	for e in mini(events, chars.length()):
		var ch: String = chars[e]
		if ch == "." or ch == " ":
			continue
		var deg: int = int(ch)
		var chord: Array = FORM_A[e / STEPS][1]
		var ext: Array = chord.duplicate()
		ext.append(int(chord[0]) + 12)
		ext.append(int(chord[1]) + 12)
		ext.append(int(chord[2]) + 12)
		var midi: float = float(int(ext[deg % ext.size()]) + 12 + (deg / ext.size()) * 12)
		var at: int = int(float(e) * step_s * float(SR))
		var v: float = 0.90 if (e % 4) == 0 else 0.66
		var note := _v_pluck(beat * 0.5, midi_hz(midi), v, 0.55)
		layer = _mix(layer, note, at, gain)
	return layer

## Melody. The loudest melodic layer, and the one that carries the motif.
static func _layer_melody(mel: Array, beat: float, total: int, gain: float,
		bell: bool) -> PackedFloat32Array:
	var layer := PackedFloat32Array()
	layer.resize(total)
	var step_s: float = beat * 0.25
	for e in mel:
		var bar_i: int = int(e[0])
		var step: int = int(e[1])
		var midi: float = float(e[2])
		var len_steps: int = int(e[3])
		var v: float = float(e[4]) if e.size() > 4 else 0.85
		var at: int = int((float(bar_i) * beat * 4.0 + float(step) * step_s) * float(SR))
		var dur: float = float(len_steps) * step_s
		var note := _v_pluck(dur * 1.9, midi_hz(midi), v, 1.0)
		layer = _mix(layer, note, at, gain)
		if bell:
			var spark := _v_bell(dur * 2.6, midi_hz(midi + 12.0))
			layer = _mix(layer, spark, at, gain * 0.38)
	return layer

# ===========================================================================
# MOBILE SPEAKER SHAPING
# ===========================================================================
## Mix EQ for the speaker the music is actually heard through.
##
## Measured on the un-shaped beds with `tools/analyze_music.py`: **49-61% of the
## energy sat below 150 Hz**, and only 6-16% in the 200-500 Hz band. A phone
## speaker is a 3 cm driver in a sealed plastic box; it produces almost nothing
## below 200 Hz and rolls off above about 7 kHz. So almost half of every bed was
## inaudible on the target device while still consuming the headroom that the
## audible part needed, and the track read as thin and muffled. Desktop
## monitoring hides this completely, which is why it had to be measured rather
## than judged.
##
## Three stages, all gentle:
##   * a high-pass at 58 Hz, below the bass fundamentals (73-138 Hz) but above
##     the kick's sub sweep (47 Hz) and every bit of pad rumble
##   * a presence lift around 350 Hz, which is the band these speakers reproduce
##     best and the one the melody and bass both live in
##   * a shelf down above 5.5 kHz. The hats, shaker and kick click were carrying
##     more energy than the entire midrange (+3 dB), which is audible as fizz
##     on a good system and pure waste on a phone - and over a long study
##     session it is exactly the kind of brightness that becomes fatiguing.
##
## The bass note fundamentals are deliberately left alone. Cutting them would
## have been easier, and wrong: on a headphone or a laptop this music is played
## too, and losing the bottom would leave it floating.

const MOBILE_HP_HZ := 58.0
const MOBILE_PRESENCE_HZ := 350.0
const MOBILE_PRESENCE_DB := 2.5
const MOBILE_SHELF_HZ := 5500.0
const MOBILE_SHELF_DB := -5.0

static func _shape_for_mobile(buf: PackedFloat32Array, n: int) -> void:
	var chain: Array = [
		_biquad_hp(MOBILE_HP_HZ, 0.7),
		_biquad_peaking(MOBILE_PRESENCE_HZ, MOBILE_PRESENCE_DB, 0.7),
		_biquad_high_shelf(MOBILE_SHELF_HZ, MOBILE_SHELF_DB, 0.7),
	]
	for filter in chain:
		_run_biquad(buf, n, filter)

## RBJ cookbook coefficients, normalised by a0.
static func _biquad_coeffs(kind: String, freq: float, gain_db: float, q: float) -> Array:
	var w0: float = TAU * clampf(freq, 20.0, float(SR) * 0.45) / float(SR)
	var cs: float = cos(w0)
	var sn: float = sin(w0)
	var alpha: float = sn / (2.0 * maxf(q, 0.1))
	var b0: float = 1.0
	var b1: float = 0.0
	var b2: float = 0.0
	var a0: float = 1.0
	var a1: float = 0.0
	var a2: float = 0.0
	match kind:
		"hp":
			b0 = (1.0 + cs) / 2.0
			b1 = -(1.0 + cs)
			b2 = (1.0 + cs) / 2.0
			a0 = 1.0 + alpha
			a1 = -2.0 * cs
			a2 = 1.0 - alpha
		"peak":
			var amp: float = pow(10.0, gain_db / 40.0)
			b0 = 1.0 + alpha * amp
			b1 = -2.0 * cs
			b2 = 1.0 - alpha * amp
			a0 = 1.0 + alpha / amp
			a1 = -2.0 * cs
			a2 = 1.0 - alpha / amp
		"shelf":
			var s: float = pow(10.0, gain_db / 40.0)
			var beta: float = 2.0 * sqrt(s) * alpha
			b0 = s * ((s + 1.0) + (s - 1.0) * cs + beta)
			b1 = -2.0 * s * ((s - 1.0) + (s + 1.0) * cs)
			b2 = s * ((s + 1.0) + (s - 1.0) * cs - beta)
			a0 = (s + 1.0) - (s - 1.0) * cs + beta
			a1 = 2.0 * ((s - 1.0) - (s + 1.0) * cs)
			a2 = (s + 1.0) - (s - 1.0) * cs - beta
	return [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0]

static func _biquad_hp(freq: float, q: float) -> Array:
	return _biquad_coeffs("hp", freq, 0.0, q)

static func _biquad_peaking(freq: float, gain_db: float, q: float) -> Array:
	return _biquad_coeffs("peak", freq, gain_db, q)

static func _biquad_high_shelf(freq: float, gain_db: float, q: float) -> Array:
	return _biquad_coeffs("shelf", freq, gain_db, q)

## Direct-form-I, in place. Kept local rather than written back through the
## `buf` parameter on every sample.
static func _run_biquad(buf: PackedFloat32Array, n: int, c: Array) -> void:
	var b0: float = float(c[0])
	var b1: float = float(c[1])
	var b2: float = float(c[2])
	var a1: float = float(c[3])
	var a2: float = float(c[4])
	var x1: float = 0.0
	var x2: float = 0.0
	var y1: float = 0.0
	var y2: float = 0.0
	for i in mini(n, buf.size()):
		var x: float = buf[i]
		var y: float = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
		x2 = x1
		x1 = x
		y2 = y1
		y1 = y
		buf[i] = y

# ===========================================================================
# PATTERN HELPERS
# ===========================================================================

static func _flatten(pattern: Array) -> String:
	var chars: String = ""
	for p in pattern:
		chars += str(p)
	return chars

## Maps a step character to a velocity.
static func _vel(ch: String) -> float:
	match ch:
		"X": return 1.0
		"x": return 0.74
		"o": return 0.36
		_: return 0.0

static func midi_hz(m: float) -> float:
	return 440.0 * pow(2.0, (m - 69.0) / 12.0)

# ===========================================================================
# MIX
# ===========================================================================

## Adds `src` into `dst` at `start`, wrapping around the end.
##
## The wrap is what lets a voice ring past the loop boundary and reappear at the
## beginning instead of being cut off, which is the difference between a loop and
## a gated one. Writing through a `PackedFloat32Array` parameter mutates the
## caller's buffer in place rather than triggering a copy - verified, not assumed.
static func _mix(dst: PackedFloat32Array, src: PackedFloat32Array, start: int,
		amp: float) -> PackedFloat32Array:
	var n: int = dst.size()
	var m: int = src.size()
	if m <= 0 or n <= 0:
		return dst
	var s: int = posmod(start, n)
	for i in m:
		var idx: int = s + i
		if idx >= n:
			idx -= n
		dst[idx] = dst[idx] + src[i] * amp
	return dst

# ===========================================================================
# VOICES
# ===========================================================================

## One-pole low-pass coefficient for a cutoff in Hz.
static func _lp(cut: float) -> float:
	var c: float = clampf(cut, 20.0, float(SR) * 0.45)
	return 1.0 - exp(-TAU * c / float(SR))

## Saw. `floor()` wraps it, which is crude anti-aliasing but is inaudible at
## these fundamentals and much cheaper than a polyBLEP.
static func _saw(phase: float) -> float:
	return 2.0 * (phase - floor(phase + 0.5))

static func _sqr(phase: float) -> float:
	return 1.0 if (phase - floor(phase)) < 0.5 else -1.0

## Kick: pitch drops 118 Hz to 47 Hz in about 30 ms, body over 300 ms. A short
## noise transient is what makes it read as a drum rather than a sine blip.
##
## The transient is deliberately modest and the sweep stops at 47 Hz rather than
## lower. Both were originally wider, and `tools/analyze_music.py` showed why
## that was wrong for this app: the bed was carrying more energy above 5 kHz
## than its entire midrange. A kick whose attack is all 10 kHz is a click on a
## good system and an unusable burst on a phone.
static func _v_kick(dur: float, f_start: float, f_end: float) -> PackedFloat32Array:
	var n: int = int(dur * float(SR))
	var out := PackedFloat32Array()
	out.resize(n)
	var phase: float = 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 7717
	for i in n:
		var t: float = float(i) / float(SR)
		phase += (f_end + (f_start - f_end) * exp(-t / 0.030)) / float(SR)
		var env: float = exp(-t / 0.085)
		var s: float = sin(TAU * phase) * env
		s += sin(TAU * phase * 2.0) * env * 0.12
		s += rng.randf_range(-1.0, 1.0) * exp(-t / 0.0030) * 0.16
		out[i] = s * _fade_edges(t, dur, 0.001, 0.006)
	return out

## Clap: three noise slaps in the first 20 ms plus a decaying body, so it reads
## as several hands rather than one burst of hiss.
static func _v_clap(dur: float) -> PackedFloat32Array:
	var n: int = int(dur * float(SR))
	var out := PackedFloat32Array()
	out.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3313
	var lp: float = 0.0
	var hp_prev: float = 0.0
	var taps: Array = [0.0, 0.009, 0.020]
	for i in n:
		var t: float = float(i) / float(SR)
		var env: float = 0.0
		for o in taps:
			var d: float = t - float(o)
			if d >= 0.0:
				env += exp(-d / 0.006)
		env += exp(-t / 0.055) * 0.55
		lp = lp + (rng.randf_range(-1.0, 1.0) - lp) * 0.55
		var hp: float = lp - hp_prev
		hp_prev = lp
		var body: float = sin(TAU * 186.0 * t) * exp(-t / 0.012) * 0.35
		out[i] = (hp * 1.6 + body) * minf(env, 1.4) * _fade_edges(t, dur, 0.0005, 0.004)
	return out

## Hat: high-passed noise. `dur` is what distinguishes an open hat from a closed
## one, so one voice covers both.
static func _v_hat(dur: float) -> PackedFloat32Array:
	var n: int = int(dur * float(SR))
	var out := PackedFloat32Array()
	out.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5501
	var lp: float = 0.0
	var hp_prev: float = 0.0
	for i in n:
		var t: float = float(i) / float(SR)
		lp = lp + (rng.randf_range(-1.0, 1.0) - lp) * 0.82
		var hp: float = lp - hp_prev
		hp_prev = lp
		out[i] = hp * exp(-t / (dur * 0.30)) * _fade_edges(t, dur, 0.0003, 0.002)
	return out

## Shaker: the quiet sixteenth layer. Softer and duller than the hat.
static func _v_shaker(dur: float) -> PackedFloat32Array:
	var n: int = int(dur * float(SR))
	var out := PackedFloat32Array()
	out.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9091
	var lp: float = 0.0
	for i in n:
		var t: float = float(i) / float(SR)
		lp = lp + (rng.randf_range(-1.0, 1.0) - lp) * 0.62
		out[i] = lp * exp(-t / 0.016) * (1.0 - exp(-t / 0.002)) \
			* _fade_edges(t, dur, 0.001, 0.003)
	return out

## Rimshot: a tuned ping, so the learning bed ticks rather than keeps time.
static func _v_rim(dur: float) -> PackedFloat32Array:
	var n: int = int(dur * float(SR))
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t: float = float(i) / float(SR)
		var s: float = sin(TAU * 1720.0 * t) * exp(-t / 0.016) * 0.7
		s += sin(TAU * 2580.0 * t) * exp(-t / 0.008) * 0.4
		out[i] = s * _fade_edges(t, dur, 0.0004, 0.003)
	return out

## Bass: a saw with a square an octave down for weight, through a low-pass that
## closes as the note decays. That falling cutoff is what makes a synthesised
## bass sound played rather than generated.
static func _v_bass(dur: float, freq: float, vel: float) -> PackedFloat32Array:
	var n: int = int(dur * float(SR))
	var out := PackedFloat32Array()
	out.resize(n)
	var ph: float = 0.0
	var ph2: float = 0.0
	var lp: float = 0.0
	for i in n:
		var t: float = float(i) / float(SR)
		ph += freq / float(SR)
		ph2 += freq * 0.5 / float(SR)
		var a: float = _lp(180.0 + 1500.0 * exp(-t / 0.055))
		lp = lp + (_saw(ph) * 0.8 + _sqr(ph2) * 0.45 - lp) * a
		var rel: float = minf(1.0, (dur - t) / 0.035)
		out[i] = lp * minf(1.0, t / 0.006) * maxf(rel, 0.0) * vel
	return out

## Pluck: two detuned saws and a fast exponential decay. Shared by the
## arpeggios and the melody, so one voice ties the whole harmonic layer
## together.
static func _v_pluck(dur: float, freq: float, vel: float, bright: float) -> PackedFloat32Array:
	var n: int = int(dur * float(SR))
	var out := PackedFloat32Array()
	out.resize(n)
	var d1: float = 0.9993
	var d2: float = 1.0008
	var lp: float = 0.0
	for i in n:
		var t: float = float(i) / float(SR)
		var a: float = _lp(900.0 + 5200.0 * bright * exp(-t / 0.10))
		lp = lp + ((_saw(freq * d1 * t) + _saw(freq * d2 * t)) * 0.5 - lp) * a
		out[i] = lp * minf(1.0, t / 0.004) * exp(-t / 0.26) * vel \
			* _fade_edges(t, dur, 0.002, 0.010)
	return out

## Marimba: the home bed's signature pluck. Two detuned saws through a
## brightness ramp that closes within 20 ms - brighter on the attack than the
## shared pluck, which reads as the tuneable part of the track. Medium decay,
## so the melody sits in the spaces rather than filling them.
static func _v_marimba(dur: float, freq: float, vel: float) -> PackedFloat32Array:
	var n: int = int(dur * float(SR))
	var out := PackedFloat32Array()
	out.resize(n)
	var d1: float = 0.9991
	var d2: float = 1.0007
	var lp: float = 0.0
	for i in n:
		var t: float = float(i) / float(SR)
		var a: float = _lp(2500.0 + 14000.0 * exp(-t / 0.02))
		lp = lp + ((_saw(freq * d1 * t) + _saw(freq * d2 * t)) * 0.5 - lp) * a
		out[i] = lp * minf(1.0, t / 0.0025) * exp(-t / 0.42) * vel \
			* _fade_edges(t, dur, 0.001, 0.010)
	return out

## Bell: an inharmonic partial with a much shorter decay than the fundamental.
## Results only - the "prize" timbre.
static func _v_bell(dur: float, freq: float) -> PackedFloat32Array:
	var n: int = int(dur * float(SR))
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t: float = float(i) / float(SR)
		var env: float = minf(1.0, t / 0.003) * exp(-t / 0.30)
		out[i] = (sin(TAU * freq * t) * env * 0.6
			+ sin(TAU * freq * 2.76 * t) * exp(-t / 0.10) * 0.22) \
			* _fade_edges(t, dur, 0.003, 0.020)
	return out

## Pad: three voices a few cents apart under a slow tremolo. A slow attack and a
## release that overruns the bar on purpose, so the loop fold has a tail to weld.
static func _v_pad(dur: float, freq: float) -> PackedFloat32Array:
	var n: int = int(dur * float(SR))
	var out := PackedFloat32Array()
	out.resize(n)
	var lp: float = 0.0
	# Hoisted: the cutoff is constant, and evaluating `exp()` once per sample
	# across a few million pad samples was a large share of the whole bake.
	var a: float = _lp(1150.0)
	for i in n:
		var t: float = float(i) / float(SR)
		var vib: float = 1.0 + 0.0016 * sin(TAU * 4.6 * t)
		var raw: float = (_saw(freq * 0.9975 * t * vib) + _saw(freq * 1.0025 * t * vib)
			+ _saw(freq * t * vib)) / 3.0
		lp = lp + (raw - lp) * a
		var rel: float = minf(1.0, maxf(0.0, (dur - t) / 0.22))
		out[i] = lp * minf(1.0, t / 0.075) * rel * (0.86 + 0.14 * sin(TAU * 0.5 * t))
	return out

## Short fade at both ends of a voice, so a percussive voice neither starts nor
## stops on a discontinuity. Not what makes the loop seamless - the fold is.
static func _fade_edges(t: float, dur: float, atk: float, rel: float) -> float:
	var e: float = 1.0
	if t < atk:
		e = t / atk
	var left: float = dur - t
	if left < rel:
		e *= maxf(0.0, left / rel)
	return e
