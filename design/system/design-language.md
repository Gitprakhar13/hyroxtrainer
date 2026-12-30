# HyroxTrainer

**A coach in your pocket: clear pictures, small calm screens, plain words.**

This is the design language of the HyroxTrainer iOS app. One answer for each part, so two screens can't solve the same thing in two ways. `scripts/design-lint.sh` checks what a script can check, on every pull request.

Prakhar's picks: electric blue hero (2026-12-07), Quiet type (2026-12-24), Solid icons, Timeline workout day and electric blue workout screens (2026-12-25), and smaller sizes with sharper icons (2026-12-25), open pages without cards, and a colour top on every tab in Sunrise blends with a quiet page below (2026-12-25).

## The eight principles

1. **The track is our signature.** A race is 16 parts: eight thin runs and eight thick stations. The ring or line of those parts is what people recognise us by. Use it for race progress only.
2. **One bold thing on each screen.** Everything else is quiet. Start is easy to reach, but it never shouts over the workout.
3. **Icons show the real thing.** The sled, the ball, the move. Never a symbol that needs explaining, such as a bolt or a leaf.
4. **Colour on top, quiet below.** Each tab opens with a bright blend of its own, edge to edge. The page under it is black, white and grey, and uses that one colour only for what you tap, today and what is done.
5. **Small and close.** A screen shows as much of the workout as it can while staying easy to read. Nothing is bigger than its job needs. Touch areas stay at least 44 points even when the thing you see is smaller.
6. **Loud when you act, calm when you plan.** The workout and finish screens are electric blue from edge to edge. On the tabs the colour stops where the plan begins.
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
- **App Colors** (`ColorTheme`): the person picks one of six themes in Profile: Electric (the default), Ocean, Blossom, Lime, Sunrise and Graphite. A theme sets each tab's screen colour and the `main` colour (the live workout, sheets, sign-up, the lock screen, the Watch). It never changes done, danger or the Apple Health heart. Read colours from `Palette` and `ScreenColor` where they are drawn, never into a `static let`, or they won't follow. The Watch gets the theme with the schedule, the lock screen with each update. `ColorThemeTests` checks the contrast of every theme.
- **Screen colour** (`ScreenColor`): one blend for each tab, left to right, the same in light and dark. It fills the top (`colorTop`), the primary button and today's icon. Views read it from `\.screenColor`, so a shared button takes the colour of the tab it is on.

Electric:

| Tab | Blend | Words on it |
|---|---|---|
| Today, and `main` | #2F3CF4 electric blue to #8B3DF5 violet | White |
| Plan and Profile | #3FC8FF sky to #7F9BFF periwinkle | Ink |
| Progress | #3FE0B0 mint to #C5F25A lime | Ink |
| Friends | #FF7AB8 pink to #B98BFF lilac | Ink |

- **On the page:** `accent` of the screen colour for bars, rings and dots; `text` for links; `tint` behind a secondary button.
- **On the top:** words and icons are always `onTop` at full strength, never faded. Quiet fills are `onTopFill`. The clock and battery follow (`clockStyle`).
- **Everything else is ink and grey:** icons, moving figures, timelines, numbers. The one exception is how much to do on an exercise row, in the tab's `amount` colour. The kind of work is shown by its icon and its name, never by a colour.
- **State:** done is a green tick (`success`), in every theme. `danger` (behind, errors) always has an icon. "Worth watching" is `ink-2` with an eye icon.
- **Hero:** the `main` blend with `onHero` words, for the live workout, the finish and sign-up. The same in light and dark. `onHero` is white, or ink in Lime. Words on an `onHero` button are `onHeroLabel`.
- **Brand gradient:** electric blue to violet, splash and app icon only.

Contrast: text passes 4.5:1 in both themes, on the page and at both ends of every blend.

## Curves and layout

- Screen margin 16. **No cards:** content sits on the page and space does the separating, 32 between sections on Progress and 12 to 24 elsewhere. The top is the only block of colour on a tab.
- Padding 16 inside the colour block, 12 inside a warning.
- Concentric corners: card 22 → tile 10 (12 padding); row 16 → icon well 9 (8 inset). Always `RoundedRectangle(cornerRadius:, style: .continuous)`.
- No outlines or shadows to group things. A 0.5 pt `separator` only between items in a form.
- Shadows only under things that float.

## Components

The Components tab has a live preview of each. In SwiftUI they live in `DesignSystem/Components.swift`.

- **Colour top** (`Screen(top:)`): the title and the one thing the tab is for. Today has the week and the workout's name, Plan has the week and its bars, Progress has the predicted finish, Friends has the people you follow, Profile has you. It runs up behind the clock and scrolls away with the page.
- **Button:** Primary (the screen's blend, 44 tall), Secondary (its tint), On top (white on the deep blend, black on the light ones), Text. Pressed: scale 0.97.
- **Metric:** a number in ink over a plain unit. Comes as a tile (in a `surface-2` well) or inline (in rows).
- **Section** (`Card`, `SectionCard`): a title and its content on the page, no box. A tinted background is for a warning that must stand out.
- **List row:** on the page, a 34 pt icon tile, title, detail and a trailing value or chevron. No box.
- **Week line** (`WeekList`): the week as one grey line down the page, a stop per day. Today's icon is filled with the screen's blend, a done day is a tick. A tap opens the day in place.
- **Header button:** one 32 pt see-through circle at the end of a tab's title (`HeaderIcon`), the same on every tab.
- **Sheets:** Cancel and Save when there is something to save; an X at the top right when you only read, or changes save as you make them.
- **How it felt:** choice capsules for Easy, Just right, Hard (`FeelPicker`), wherever a workout is logged.
- **Workout timeline** (`WorkoutTimeline`): one design on Today, Plan and the session sheet, with no headings between exercises. Every exercise is the same row: a 48 pt moving figure, the name in ink (semibold), and right under it how much to do. The dose is semibold in the tab's `amount` colour ("8 reps each side"), and the rest is grey (", 4 sets · 40 kg"). A grey line gives the rest and one line of help. A 24 pt numbered circle on a 2 pt line counts the exercises. Moves that belong together share a number and sit 8 pt apart, with 20 pt between groups. On a day with main exercises, the warm-up and the cool-down are one row each ("5 minutes, 5 moves"); a tap lists their moves. On a day of only stretching every move is shown. A tap on any other row opens the steps, what you should feel, an easier way, and why last.
- **Amounts**: the dose first, then how often. Say "sets" for reps with a main exercise and "rounds" for everything else. Never use "3 × 10".
- **Start Workout** (`PinnedStart`): a capsule in the Today blend, pinned above the tab bar. Move, Skip and Invite are behind the "…" button.
- **Moving figure** (`MoveFigure`): thick rounded people in ink, one for each move, with the kit in grey. Joint positions live in `FigureMotions.swift`. A new exercise needs a figure; a test checks it.
- **Track** (`TrackLine`, `TrackRing`): the session's parts, runs thin and everything else thick, `onHero` on the `main` blend. A line at the top of the live workout, a ring on the finish.
- **Live workout:** the deep `main` colour, with the `main` blend rising up the whole screen as a timed step goes by. A step without a time has the blend from the start. The move plays large in the top half, in `onHero`, straight on the colour: no tile. Below it, one 96 pt number: what ends the step (reps, metres or time left), with what it counts under it. Then the name, the dose and one line on how. A break already shows the next move. The button says what it does: Done, Skip, I’m Ready, Go. Buttons are 64 pt. The last one is Hold to Finish: 0.8 seconds, so a stray tap can't end a workout.
- **Lock screen and Dynamic Island:** the same words and number, at most 160 pt tall, with a still figure (iOS plays no looping animation there) and one button. The clock and its bar run by themselves. No heart rate. The Dynamic Island is always black.
- **Watch, live workout:** the number that ends the step, the words under it, one button. On a steady run, a bar shows the range that fits the effort and a dot for now, with "Ease off a little" or "Pick it up a little". Never a heart rate to work out.
- **The guide's voice** (`WorkoutVoice`): one short line for each moment, the same on iPhone and Watch: what to do, how much, when to stop, what comes next. Off until the person turns it on, then in headphones only unless they also turn on Out Loud. Vibration on the iPhone and the Watch marks every moment by itself. No beeps, anywhere: the last three seconds are felt as vibration.
- **Finish** (`FinishPoster`): the `main` blend in light and dark. Outlined DONE, the track closing part by part, the time landing with one heavy tap of the phone, up to three facts, and Share. The same poster is the picture you share.
- **Waiting for a plan** (`BuildingView`): the `main` blend edge to edge, one moving picture at a time of what goes into the plan, from the person's own answers. The line under it is the server's real status; pictures never claim progress. Minimize (or swipe down) leaves it running as a bar above the tabs (`PlanBuildBar`): building, ready with a tick, or try again.
- **Chip:** 28 pt capsule; neutral, or state with icon.
- **Progress:** capsule bar and ring, track in `fill`, fill in the screen's `accent`; complete adds a check.
- **Today snapshot** (`TodaySnapshot`): under Today's top, above the workout, never more than about 60 pt. One line about today in plain words ("Two done this week. Today makes three."), then two facts side by side, each a few words over an 8 pt bar. Recovery: all body signs as dots on one bar, whose darker middle is your own normal range; a dot outside it is off and takes the tab's `amount` colour. Never a score, a ring, or red, yellow and green. Finish time: the bar fills toward the goal. Before there is data, the fact is the step that sets it up ("Connect Apple Health", "Add a 5 km time"). A tap opens the details. Today is the snapshot; charts and history belong on Progress. Offers that can wait (the coach, reminders) sit below the workout, never above it.
- **Week bars** (`TodayTop`): the week in the colour top. A taller bar is a longer workout (20 pt plus its share of the longest day, up to 38), a tick is done, the chosen day is filled. Rest days have an icon and no bar.
- **Easier today** (`EasierTodayOffer`): only when two or more signs are off and today is hard. No box: it sits on the page under the snapshot, with what would change, why, and two quiet buttons: Make It Easier (Secondary) and Keep the Plan (Outline). Swiping it right keeps the plan, as on a coach suggestion. Start Workout stays the only loud button. Accepting it changes the same workout timeline; it never swaps in a different layout.
- **Range bar** (`RangeBar`): a grey track, a dark band for the person's own normal range, and a dot for today, hollow when it is outside.
- **Page behind a line** (`ColorPage`): pushed from a tab, in that tab's blend, with the finding as its headline and one line under it. Recovery, Sleep and Training load use it.
- **Choice capsules** (`ChoiceCapsules`): two or three capsules with one chosen, in the screen's colour. How a workout felt and how you feel this morning.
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
| Strain 14.2 | 760 points this week (minutes × effort) |
| Recovery 41% | 2 of 4 body signs are normal for you |
| 5:30/km | 5:30 per km |
| 90s rest | 90 seconds rest |
| 30 min, 2 h ago | 30 minutes, 2 hours ago |
| Great job!!! 🎉 | Nice. That's 3 of 5 this week. |
| Workout failed to sync | We couldn't save that yet. We'll try again when you're online. |

Dates keep the standard short forms (Mon, 6 Dec), because that is how iOS writes them everywhere.

The coach speaks in second person, gives the why in one sentence, and suggests rather than orders ("Try an easier run tomorrow"). Errors say what happened and what happens next.

## Iconography

Our own set, in one style: an ink drawing that fills about three quarters of a light grey tile.

- **Drawings** are SVGs in `design/system/icons`, on a 48 by 48 grid. White is the main shape, white at 55% is the quiet part, black is cut out; the app draws it in one colour. `scripts/build-icons.py` turns them into `GlyphPaths.swift`; the lint fails when the two differ.
- **What each shows:** the eight stations , run, strength, race prep, recovery, rest, bike, coach, and the five tabs.
- **In SwiftUI:** `IconTile(.sledPush)`, `KindBadge(kind)` for a session (`done:` gives a tick, `today:` the screen's blend), `GlyphView` for a bare icon. A rest day has no tile.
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

One family, all capsules: `.primary` (the screen's blend, one per screen), `.secondary` (its tint) and `.secondarySmall`, `.outline` (neutral), `.destructive` (with an icon), and `.onHero` / `.onHeroSecondary` on a colour top or the live workout. All share the same press (scale 0.97, snappy) and a light tap haptic on Start.
