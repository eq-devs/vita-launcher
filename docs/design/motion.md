# Motion design

Measured on a 1920×1080 reference recording that stores only changed frames (1045 frames over
19.2 s, gaps mostly 16.7 ms), so motion is sampled at ~60 Hz with real timestamps.

## Paging (5 gestures: 0.3–1.1, 1.25–1.95, 1.95–2.75, 14.0–14.95, 15.1–16.5 s)

Every bubble of pages 1–4 tracked in every frame (median of up to 22 bubbles per frame). The page moves as one rigid sheet: rows differ by ≤ ±5 px,
which is the idle bob, so there is no row phase delay. The finger part is 1:1 (peak speeds
7 600–21 700 px/s); after release the motion is a damped spring:

| gesture | overshoot past rest | settled (< 2 px) | spring fit (from release) |
|---|---|---|---|
| 0.3–1.1 s | 32 px at 0.68 s | 0.89 s | ω 13.7, ζ 0.69 |
| 1.25–1.95 s | 66 px at 1.53 s | 1.82 s | ω 12.2, ζ 0.79 |
| 1.95–2.75 s | 52 px at 2.23 s | 2.51 s | ω 12.5, ζ 0.77 |
| 14.0–14.95 s | 27 px at 14.44 s | 14.63 s | ω 12.9, ζ 0.56 |

Joint fit over all segments: stiffness 160, damping 19.5 (ω 12.6/s, ζ 0.77), rms 6.4 px;
the previous k 140 / c 18 gives 8.5 px.

## Edge pull (3.0–4.0 s)

Down to 380 px (35% of the screen) in 0.13 s, released at 3.20 s, back across rest at 3.50 s,
overshoot 8 px at 3.63 s, settled by 3.75 s. The new spring from the release state: rms 1.9 px
(was 8.0). The rubber-band factor 0.35 stays.

## Disc tip on braking

Bubble height ÷ width (median over the tracked bubbles) dips to 0.74–0.80 as the page brakes
(≈37–42°), back to ~0.96 within ~0.15 s, then a second dip to 0.88–0.92 (≈23–28°) about 0.31 s
after the first; on the edge-pull return 0.74. Matches the existing tilt spring (period 0.58 s,
37° → 23° → 14°), kept unchanged.

## Hover (Calculator, 4.72 s)

Grows 116 → 133–137 px (1.15–1.18×) with its name moving down with it. Progress per 1/60 s frame:
12, 25, 44, 56, 69, 81, 94, 94, 100% (done in ~0.14 s); no shadow or brightness change seen.
A critically damped spring with ω 30/s gives 9, 26, 44, 59, 71, 80, 87, 91%. Hover-out
could not be isolated (the drag starts from the hovered bubble).

## Drag to reorder (5.0–7.6 s)

- The dragged bubble keeps its hover size (1.15×), stays opaque, and passes over other bubbles
  without pushing them.
- Neighbours slide to their new slot (320 px) with no overshoot: 90% in ~0.2 s, settled by
  ~0.33 s; a critically damped spring with ω ≈ 19/s fits (k 360, ζ 1). Was k 260, ζ 0.6
  (≈ 9% overshoot).
- On drop the bubble flies into its slot in ~0.08 s and shrinks back once the pointer leaves.

## Idle bob (7.8–9.9 s)

A sine fits every bubble to 0.03 px rms: amplitude ±3.2–3.9 px (±3.0% of d), period 4.5–5.1 s,
each its own phase. Now: ±3.0% d, half-period 2.25–2.55 s, sine-shaped timing.

## Not measurable from the reference

How far the fingers moved vs the page (the trackpad is not visible) and so the exact release
threshold; the page simply follows the fingers 1:1 and the snap rules stay as they were.
