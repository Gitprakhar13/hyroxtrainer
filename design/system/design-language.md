# HyroxTrainer

**A coach in your pocket: clear pictures, small calm screens, plain words.**

This is the design language of the HyroxTrainer iOS app. One answer for each part, so two screens can't solve the same thing in two ways. `scripts/design-lint.sh` checks what a script can check, on every pull request.

Prakhar's picks: electric blue hero (2026-12-07), Quiet type (2026-12-24), Solid icons, Timeline workout day and electric blue workout screens (2026-12-25), and smaller sizes with sharper icons (2026-12-25), open pages without cards, and bright electric blue, orange and green (2026-12-25).

## The eight principles

1. **The track is our signature.** A race is 16 parts: eight thin runs and eight thick stations. The ring or line of those parts is what people recognise us by. Use it for race progress only.
2. **One bold thing on each screen.** Everything else is quiet. Start is easy to reach, but it never shouts over the workout.
3. **Icons show the real thing.** The sled, the ball, the move. Never a symbol that needs explaining, such as a bolt or a leaf.
4. **Colour always means the same.** Electric blue is running and action, orange is strength, magenta is race practice, green is easy and recovery, and green with a tick is done. Bright, never muted.
5. **Small and close.** A screen shows as much of the workout as it can while staying easy to read. Nothing is bigger than its job needs. Touch areas stay at least 44 points even when the thing you see is smaller.
6. **Loud when you act, calm when you plan.** The workout and finish screens are full electric blue. Today, Plan and Progress are a clean page with bright colour only where it means something.
7. **Big moments build, then land.** One movement, one tap of the phone, done. No sparkles or confetti, and nothing makes you wait.
8. **Plain words.** Say what to do first and why last, behind a tap. No slogans, and no short forms: "easy effort (4 of 10)", "per km", "seconds".

## Typography

The scale is **Quiet** (Prakhar's pick, 2026-12-24): six sizes, one width, regular by default. Size and space set the order of a screen; weight only marks names.

SF Pro at its standard width for words and numbers. Three weights: **regular** for reading, **semibold** for names, titles and buttons, **bold** for the screen title only. Heavy, black, medium and Expanded are retired.

Every style maps to a Dynamic Type text style, so it scales. Fixed `size:` fonts are allowed only inside fixed-size art (avatars, emoji, the share card), marked `// fixed art`.

| Style | SwiftUI | Use |
|---|---|---|
| `number-hero` 40 semibold | `HeroNumber` | One per screen, on the hero card |
| `number-lg` 28 semibold | `Typo.numberLarge` | A number inside a ring or a tile |
| `large-title` 28 bold | `Typo.largeTitle` | The screen's title |
| `title` 20 semibold | `Typo.title` | Session names, card and section titles |
| `headline` 16 semibold | `Typo.headline` | Exercise names, row titles, buttons |
| `body` 16 | `Typo.body` | Coach notes, how-to, the unit beside the big number |
| `subheadline` 15 | `Typo.subhead` | Exercise numbers, row details, the line above a screen title |
| `subheadline-strong` 15 semibold | `Typo.subheadStrong` | Small buttons, names in compact rows |
| `footnote` 13 | `Typo.caption` | Labels, chips, week letters, timestamps. The smallest size |

Rules:

- One 40 point number per screen. The live workout and the finish are the exception: one larger number, because you read it from the floor. Any other number takes the style of the words around it, with monospaced digits.
- Exercise numbers read as one line, "4 sets · 8 reps · 40 kg weight": numbers in `ink`, units in `ink-2`.
- Whole sentences are never semibold.
- Do not add a size between two of these. If something needs to stand out, give it space or move it up.
- Sentence case for text, Title Case for buttons (Start Workout, Save Workout). No all-caps labels. Line length under 60 characters in coach notes.

## Colour

Light and dark values for every token are in Colors. Roles:

- **Ground:** `bg` under everything. Content sits on it directly. `surface` is only for things that float, `surface-2` for things you fill in or pick, `fill` for tracks.
- **Ink:** `ink` for text and neutral numbers, `ink-2` for units and details. `ink-3` is for placeholders only.
- **Action:** `accent` fills one primary button per screen; `accent-tint` fills secondary buttons; `accent-text` for links.
- **Kind of work (metric colours):** `run` electric blue, `strength` orange, `stations` magenta, `recovery` green. Colour marks the kind of work on icons, figures, lines and charts; the numbers in an exercise row stay `ink`. Words use the `-text` variant (`TrainingKind.textColor`).
- **State:** `success` (done, on pace, always with a check), `danger` (behind, errors, always with an icon). The amber "caution" state is retired: "worth watching" uses neutral `ink-2` with an eye icon, so green and red keep their weight.
- **Stations:** the eight-step ramp `station-1` … `station-8` in race order, blue to green to orange, for the station ring, station icons and station charts only. The week bars take four of its steps, one per phase.
- **Hero:** `hero` electric blue #2F3CF4 with `on-hero` white and `on-hero-2` for details; `hero-deep` for pressed and chart tracks. Identical in light and dark, so it is the one constant in the app.
- **Brand gradient:** `brand-1` → `brand-2` → `brand-3`, electric blue, splash and app icon only.

Contrast: text passes 4.5:1 in both themes. `strength` and `recovery` fills are 3:1 against the page and under white icons, so words in those colours always use the `-text` variant.

## Curves and layout

- Screen margin 16. **No cards:** content sits on the page and space does the separating, 32 between sections on Progress and 12 to 24 elsewhere. At most one solid colour block (`HeroCard`) per screen.
- Padding 16 inside the colour block, 12 inside a warning.
- Concentric corners: card 22 → tile 10 (12 padding); row 16 → icon well 9 (8 inset). Always `RoundedRectangle(cornerRadius:, style: .continuous)`.
- No outlines or shadows to group things. A 0.5 pt `separator` only between items in a form.
- Shadows only under things that float.

## Components

The Components tab has a live preview of each. In SwiftUI they live in `DesignSystem/Components.swift`.

- **Hero card:** `hero` fill, `radius-card`, a title with one line under it, one `number-hero` with its unit, and one white capsule button. For Progress, sharing and milestones; Today plans, so it has none.
- **Button:** Primary (accent capsule, 44 tall), On hero (white capsule with `hero` label, Start Workout), Secondary (accent-tint capsule), Text. Pressed: scale 0.97.
- **Metric:** a number in its metric colour over a plain unit. Comes as a tile (in a `surface-2` well) or inline (in rows).
- **Section** (`Card`, `SectionCard`): a title and its content on the page, no box. A tinted background is for a warning that must stand out.
- **List row:** on the page, a 34 pt icon tile, title, detail and a trailing value or chevron. No box.
- **Week line** (`WeekList`): the week as one line down the page, a stop per day. Each stretch has the colour of that day's work and turns green when done. Today has an electric blue ring. A tap opens the day in place.
- **Header button:** one 32 pt `accent-tint` circle at the end of a tab's title (`HeaderIcon`), the same on every tab.
- **Sheets:** Cancel and Save when there is something to save; an X at the top right when you only read, or changes save as you make them.
- **How it felt:** three buttons, Easy, Just right, Hard (`FeelPicker`), wherever a workout is logged.
- **Workout timeline** (`WorkoutTimeline`): one design on Today, Plan and the session sheet. Three parts, Warm-up, Main work and Cool-down, each on a 3 pt line with a dot. Warm-up and cool-down moves are one line each. Main exercises have a 48 pt moving figure, the name, one line of numbers ("3 × 10 reps · 10 kg · rest 60 seconds") and one line that says what to do. A tap opens the steps, what you should feel, an easier way, and why last.
- **Start Workout** (`PinnedStart`): a pale capsule pinned above the tab bar. Move, Skip and Invite are behind the "…" button.
- **Moving figure** (`MoveFigure`): thick rounded people in two tones of one colour, one for each move, with the kit in ink. Joint positions live in `FigureMotions.swift`. A new exercise needs a figure; a test checks it.
- **Track** (`TrackLine`, `TrackRing`): the session's parts, runs thin and everything else thick, white on electric blue. A line at the top of the live workout, a ring on the finish.
- **Live workout:** deep electric blue, with a lighter blue rising up the whole screen as the step's time goes by. The figure on a white tile, the name, one 76 pt number, one line on how. Buttons are 56 pt. The last one is Hold to Finish: 0.8 seconds, so a stray tap can't end a workout.
- **Finish** (`FinishPoster`): electric blue in both themes. Outlined DONE, the track closing part by part, the time landing with one heavy tap of the phone, up to three facts, and a white Share. The same poster is the picture you share.
- **Chip:** 28 pt capsule; neutral, tinted (kind), or state with icon.
- **Progress:** capsule bar and ring, track in `fill`, fill in the metric colour; complete turns `success` with a check.
- **Notice:** what is waiting on Today, one 44 pt line each (symbol, one line, chevron); a tap opens it in full.

## Motion

Three springs, named by feel:
- **Snappy** `.spring(response: 0.3, dampingFraction: 0.85)`: button presses, chips, toggles.
- **Smooth** `.spring(response: 0.45, dampingFraction: 0.9)`: cards rising in, sheets, layout changes. Rows stagger 40 ms.
- **Bouncy** `.spring(response: 0.5, dampingFraction: 0.65)`: completion only (a check landing, a ring closing, the hero number settling).
- **Draw** `.timingCurve(0.3, 0.7, 0.2, 1, duration: 0.6)`: rings and lines drawing.

From the share card:
- **Rolling numbers.** Hero numbers roll in digit by digit like an odometer, right to left, over 700 ms (`.contentTransition(.numericText(value:))` inside `withAnimation(.smooth)`, counting from 0 on first appear). Every other number uses the same transition when it changes.
- **Bars rise.** Charts on hero grow from the baseline with a 30 ms stagger per bar.
- **Hero to sheet.** Tapping a hero card expands it into its full screen with the zoom transition (`.navigationTransition(.zoom)`), and the white detail sheet slides up under the number.
- **Outline words.** The finish poster carries one outlined word (DONE) above the ring.
- **Haptics:** light on Start, medium on each step, heavy when the finish lands. With Reduce Motion: a 200 ms fade, no bounce, figures pause. No confetti, sparkles or particles.

## Voice and copy

| Instead of | Write |
|---|---|
| RPE 6 | Moderate effort (6 of 10) |
| HR 150 bpm | 150 beats a minute |
| HRV down 12% | Your recovery signal is lower than usual |
| 5:30/km | 5:30 per km |
| 90s rest | 90 seconds rest |
| 30 min, 2 h ago | 30 minutes, 2 hours ago |
| Great job!!! 🎉 | Nice. That's 3 of 5 this week. |
| Workout failed to sync | We couldn't save that yet. We'll try again when you're online. |

Dates keep the standard short forms (Mon, 6 Dec), because that is how iOS writes them everywhere.

The coach speaks in second person, gives the why in one sentence, and suggests rather than orders ("Try an easier run tomorrow"). Errors say what happened and what happens next.

## Iconography

Our own set, in one style: a white drawing that fills about three quarters of a solid tile, with a slight shade towards the bottom of the tile.

- **Drawings** are SVGs in `design/system/icons`, on a 48 by 48 grid. White is the main shape, white at 55% is the quiet part, black is cut out. `scripts/build-icons.py` turns them into `GlyphPaths.swift`; the lint fails when the two differ.
- **What each shows:** the eight stations (each with its own step of the station ramp), run, strength, race prep, recovery, rest, bike, coach, and the five tabs.
- **In SwiftUI:** `IconTile(.sledPush)`, `KindBadge(kind)` for a session (`done:` gives the green tick), `GlyphView` for a bare icon. Rest days are the only quiet grey tile.
- **Tile sizes:** 34 in lists, 40 in headers, 30 in settings. The corner is always 27% of the size.
- **A new icon** needs one clear object or move, no more than three shapes that matter, gaps of at least 2 units, and it must read at 24 points.
- **SF Symbols** are for small controls only (back, close, share, more, play, a tick) and for things that aren't training (bell, heart, lock).

# Issues and fixes

What the code on main (19aaf62) does today against this system, and how the fixes would ship. Counts come from a scan of `ios/Packages/HyroxKit/Sources`.

## Issues found

| # | Issue | Where | Fix |
|---|---|---|---|
| 1 | **75 fixed-size fonts** (`.system(size: 15, weight: .bold)` and others) that ignore Dynamic Type, in 44 different size/weight combinations | 20 files | Replace with the type tokens; fixed art uses `@ScaledMetric` |
| 2 | **Five weights mixed** (regular, medium, semibold, bold, heavy, black); titles use heavy | Theme `Typo`, 219 ad hoc `.font(.system…)` calls | Regular, semibold, bold only; heavy and black retired |
| 3 | **Numbers in the default font** on most screens, with no shared style | Today, Progress, Workout | Shared number styles with monospaced digits and the rolling transition (Expanded until 2026-12-24, standard width since) |
| 4 | **Nine corner radii** (8, 9, 11, 12, 13, 14, 16, 18, 20) besides the two theme ones, not nested | Throughout | Five concentric radii tokens |
| 5 | **Eight spring variants and nine ease-out durations** | AppFeature | Snappy, smooth, bouncy, draw |
| 6 | **Off-palette colours**: amber caution (`#F5A623`), Health red `#E5484D` used as a tile colour, ad hoc greys and blues hard-coded | ProgressInsightCards, CoachViews, ProfileView, WorkoutView | Caution becomes neutral with an icon; Health uses `health` only for the Health link; all hex moves into tokens |
| 7 | **Seven different shadows** | Components and screens | `shadow-card` and `shadow-float` |
| 8 | **Padding values from 2 to 60** in 19 steps | Throughout | 4-point steps from the spacing tokens; 20 pt screen margin |
| 9 | **White text on the teal end of the gradient** is 3.0:1 | Brand and card gradients | Gradient ends at `brand-3` #0B8478 (4.6:1) |
| 10 | **Gradient used in several places on one screen** (day card, buttons, header) | Today, session sheet, workout | One electric blue hero card per screen; gradient kept for splash and icon only |
| 11 | **Small text in `recovery` sky and light teal** below 4.5:1 | Progress, Plan | `recovery-text`, `strength-text` |
| 12 | **Leftover short forms** in places the plain-words pass didn't reach (server text is cleaned, some labels are not) | To be checked screen by screen | Copy sweep with the table in Voice and copy |

## How it shipped

1. **Tokens PR.** Rewrite `Theme.swift`: colour roles, type tokens, spacing, radii, shadows, springs. Old names stay as aliases, so nothing looks different yet. Small and safe.
2. **Components PR.** Rebuild `Components.swift` on the tokens: Button styles, Metric, Card, ListRow, ExerciseRow, Chip, ProgressBar, CoachNote. Add a component gallery preview for quick review in Xcode.
3. **Hero card and rolling numbers PR.** The new `HeroCard`, the rolling number view and the finish and milestone share cards.
4. **Today and Plan PR.** Move both screens to the components; the mockups in Screens are the target.
5. **Progress, Friends and Profile PR.**
6. **Workout, Welcome and setup PR**, then remove the old aliases and add a lint check that fails on `.system(size:` and raw hex outside `Theme.swift`.

Each PR is app-only (no server or database change) and ships in the next TestFlight build.

In practice the six steps landed as one PR (#57), so the app never shows half of each system. Old aliases are gone, and `scripts/design-lint.sh` runs in CI: it fails on fixed font sizes, raw text styles, wide type, medium, heavy or black weights, raw corner radii, ad hoc springs, raw colours, off-grid spacing and short forms in copy. Deliberate artwork (emoji, avatars, share card texture) carries a `// fixed art` comment.

## Buttons

One family, all capsules: `.primary` (blue, one per screen outside the hero), `.secondary` (blue tint) and `.secondarySmall`, `.outline` (neutral), `.destructive` (with an icon), and `.onHero` / `.onHeroSecondary` on the electric blue card. All share the same press (scale 0.97, snappy) and a light tap haptic on Start.
