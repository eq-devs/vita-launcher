# Design measurements

Sizes, colours and timings the launcher is tuned to, measured on a 1920×1080 reference
recording (static frame at 5.0 s). Everything scales with screen height from 1080.

## Grid

- 4-5-4-5-4. Bubble outer diameter about 116 px (bright disc 107).
- Row centres y ≈ 137, 325, 507, 690, 878 (pitch about 185).
- 4-row x ≈ 480, 800, 1119, 1438; 5-row x ≈ 320, 640, 960, 1279, 1598 (pitch 320). Centred at x 959.
- First bubble top y 79, last label bottom y 990.
- Idle bob shows as ±3–5 px y variation within a row.
- Hovered bubble is 133 px (1.15×); its label moves down with it.

## Labels

Centred 100 px below the bubble centre (42 px below its bottom edge); white, SF medium, cap height
about 13 px (about 18 px font), soft dark shadow.

## Page dots

x ≈ 27, 7 dots 31 px apart, first at y 415 (vertically centred). Active: filled white disc 14 px.
Inactive: 10 px light semi-transparent ring.

## Wallpaper profile (x = 100), y: RGB

| y | RGB |
|---|---|
| 0–60 | 0, 22, 74 |
| 180 | 0, 27, 85 |
| 300 | 0, 35, 102 |
| 420 | 0, 48, 126 |
| 480 | 1, 57, 138 |
| 540 | 44, 101, 171 |
| 600 | 131, 184, 220 |
| 660 | 149, 203, 232 |
| 720 | 108, 177, 216 (darker streak) |
| 780 | 150, 204, 228 |
| 840 | 156, 208, 233 |
| 900 | 90, 170, 214 |
| 960 | 41, 137, 195 |
| 1020 | 9, 121, 187 |

Deep navy top; a bright, cloudy, wavy cyan-white band at y 580–880 with soft streaks, slightly
brighter on the right; mid-blue bottom.

## Motion segments (s)

0.32–1.03, 1.25–1.88, 1.95–2.67, 3.08–3.77 (edge pull), 5.51–6.37, 6.6–6.9, 7.1–7.5 (drag),
9.9–10.7 and 11.0–11.5 (Calculator open), 12.6–13.6, 14.1–14.8, 15.2–16.4, 16.9–17.6 and
18.1–18.5 (Weather open).

## Paging

Vertical and rigid. A flick covers most of the distance in about 0.2 s with a strong ease-out,
overshoots 25–32 px peaking 0.30–0.35 s after release, and settles by about 0.6 s with no second
bounce. The edge pull at the first page (3.08–3.55 s) goes down to about 1/3 of the screen in
0.12 s and springs back in about 0.35 s without overshoot.
