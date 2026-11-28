# HyroxTrainer V4 design spec (for SwiftUI)

Screens: https://claude.ai/artifact/YP1ggnxvxs534PQVEX8YSA (page "V4: cool colors, playful"). Status: draft, not yet approved by Prakhar.
Assets in this folder: `app-icon.svg` (full-bleed 1024 square, iOS masks the corners), `logo-mark.svg` (ring + chevron on transparent).

## Color tokens

| Token | Light | Dark | Use |
|---|---|---|---|
| background | #F5F7FB | #000000 | screen background |
| card | #FFFFFF | #1C1C1E | cards, rows |
| textPrimary | #1D1D1F | #F5F5F7 | |
| textSecondary | #6E6E73 | #98989D | |
| fill / track | #E8ECF2 | #2C2C2E | capsules, ring track |
| accent (blue) | #0A66D8, white label | #4C9AFF, black label | primary buttons, selection, tab tint |
| accentText | #0A5BC4 | #6AAEFF | links, text buttons |
| blueTint | #E6F0FD | #0F2A4D | run tiles, pills |
| teal | #0B8478 (icon) / #0B6F65 (text) | #4FD8C8 | strength, secondary button text |
| tealTint | #E0F5F2 | #0B3833 | Sign Up button, strength tiles |
| green (on target) | #248A3D, text #1E7A36 | #30D158 | done and on-pace checks only |
| greenTint | #E3F5E8 | #0F3319 | |
| sim (stations) | #3D5BD9 on #E8EEFF | | Hyrox sim tiles |
| rest | #8E8E93 on #F2F2F7 | | rest-day tiles |
| warning | #B4261A, border #F5C9C4 | | "behind" stations only |

Station ring colors in race order (SkiErg, sled push, sled pull, burpee broad jumps, row, farmers carry, sandbag lunges, wall balls):
#1E6FE0, #1688D8, #0E9FCB, #0BA8B5, #0FAE9C, #1AAF82, #26AC68, #2F9E4F

Brand gradient (splash, today's session card, session header, icon): 160° #0A4FB8 → #0A66D8 (40%) → #0FA89A. Cards use 135° #0A66D8 → #0E8FC9 → #0FA89A.

Plan phases: Base #7FB2F0, Build #0A66D8, Peak #0FAE9C, Taper #2F9E4F.

## Type and shape
- SF Pro (system). Large title 34 bold/heavy, title 28 heavy, headline 17 semibold, body 17, subhead 15, footnote 13, caption 12. Nothing under 11 pt. Support Dynamic Type.
- Buttons: capsule (fully rounded), 50–52 pt tall. Title case labels.
- Cards: 22–24 pt corner radius (continuous). List rows are separate cards, 6 pt apart, with a 40 pt icon tile (13 pt radius, tinted background, colored SF Symbol).
- Pills/tags: 26–30 pt tall capsules.

## Logo
Eight ring segments (one per station) around an upward chevron. In the 100-unit box: ring radius 30, stroke 8, round caps, 8 equal segments with dash 12; chevron path M37 56 l13 -13 13 13, stroke 8.

## Flow
Launch: Splash (about 1.5 s), then:
- Signed in (valid saved session): go straight to Today (home). No intro, no Welcome.
- Signed out, first launch: 3-page Intro (Skip available), then Welcome.
- Signed out, later launches: straight to Welcome.
- Guest who chose Explore the App: back to the sample Today.

Welcome buttons, top to bottom: Sign Up (primary blue capsule), Sign In (teal tint capsule), Explore the App (text button with arrow, sample plan, no account).
Sign Up: 3 plan steps, then create the account with Apple or Google, or stay a guest. Sign In: Apple or Google, then Today.
Tabs: Today, Plan, Progress, Friends, Profile (all five have V4 screens).
Start Workout (on Today and Session detail) opens the live workout: full-screen gradient (blue for runs, teal for station rounds), one block at a time, a white ring that fills over the block, elapsed time, an Up next card, Pause and Next. On the last block, Next becomes Finish. Finish shows a summary: a check pops with a small confetti burst, 3 stat tiles, a "How did it feel?" choice (Easy, Just right, Hard), an optional "Something hurt?" report, and Save Workout.

## Motion (all fall back to a 200 ms fade when Reduce Motion is on)
- Splash: logo pops (scale 0.6 → 1.06 → 1, 520 ms, spring); ring segments draw in one by one (380 ms each, 55 ms stagger, from 180 ms); chevron draws at 640 ms (360 ms); wordmark rises 8 pt at 820 ms.
- Intro pages slide in from 24 pt right (300 ms). Page dots stretch to 24 pt wide when active (260 ms).
- Today ring: on-pace segments draw in (600 ms, 60 ms stagger); session card rises at 420 ms; week tiles pop (360 ms, 40 ms stagger); session icon bobs 4 pt every 2.8 s.
- Lists: rows rise 8 pt and fade (320 ms, 40–45 ms stagger). Tiles and badges pop with a slight overshoot (spring, about 0.36 s, damping 0.7).
- Progress chart: line draws (700 ms), area fades, end dot pops.
- Check-in Accept: check draws (250 ms), then the card folds away (250 ms).
- Setup steps slide in (280 ms); progress bar width animates (280 ms).
- Plan ready: ring fills (700 ms, 50 ms stagger).
- Live workout: each new block slides in (300 ms); the ring fills linearly over the block and stops when paused. Finish: check pops (520 ms), 10 confetti dots burst outward (900 ms), stat tiles pop (50 ms stagger).
- Friends: the team bar grows (700 ms), friend rings draw in, and the kudos heart pops when tapped.
Suggested SwiftUI: `.spring(response: 0.35, dampingFraction: 0.7)` for pops, `.easeOut(duration: 0.3)` for rises, `trim(from:to:)` for ring and line drawing.
