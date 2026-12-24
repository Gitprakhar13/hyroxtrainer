# HyroxTrainer

**A coach in your pocket: calm screens, clear numbers, plain words.**

This is the design system for the HyroxTrainer iOS app. It keeps the Harbor palette (blue, teal, green), adds one electric blue hero card per screen (Prakhar's pick from the Pixlpin step-counter share card), and adds the rules that make every screen feel like the same app: one type scale, one family of curves, colour that always means something, and one way to move. It follows Apple's Human Interface Guidelines and iOS 26 conventions.

Inspiration came from the fitness section of Pixlpin (Apple Fitness, Bevel, Strava, Nike Run Club and others). We took patterns, not looks:
- A saturated electric blue card with one huge white number that rolls in digit by digit, and a white sheet below it with the detail (the step-counter share card Prakhar picked).
- Big numbers with a small plain label under them, coloured by what they measure (Apple Fitness, Bevel).
- A quiet neutral ground where only meaningful things carry colour (Bevel).
- One bold question or answer per screen, one capsule action pinned at the bottom (Strava onboarding).
- Content first, chrome last: generous space, few lines, no boxes inside boxes (Pixlpin's own layout).

Status: **draft for Prakhar's approval.** Nothing in the app changes until it is approved. The issues found in today's code, and the PRs that would fix them, are in the "Issues and fixes" section.

## The eight principles

1. **One screen, one job.** Every screen answers one question (What do I do today? Am I on track?) and has at most one primary action. Everything else is secondary or text buttons.
2. **Numbers are the hero.** The thing a user came for is a number: give the one that matters most `number-hero`, and keep the rest quiet, beside a plain-word unit. Never bury a number in a sentence when it can stand alone.
3. **Colour means something.** The ground is neutral (`bg`, `surface`, `ink`). Colour is spent only on: the action (`accent`), the kind of work (`run`, `strength`, `stations`, `recovery`), and state (`success` with a check, `danger` with an icon). No decorative colour, no orange, no particles or sparkles.
4. **One hero per screen.** Each screen gets at most one electric blue `hero` card: white text, one huge rolling number, one white button. Today's session, the live workout, the finish and milestone cards, the Progress headline. Everything else sits on neutral cards. The old blue-to-teal gradient stays only on the splash and app icon.
5. **Curves nest.** Corners are continuous and concentric: an inner corner = outer corner − the padding between them. Five radii cover the app (`radius-card` 28, `radius-row` 20, `radius-tile` 12, `radius-icon` 10, `radius-capsule`). Anything pressable that is not a card is a capsule.
6. **Show it all, in order.** Full information stays on the surface (the whole workout on Today), grouped by what you do first: what, how much, how. Use headers and space to group, not lines and boxes.
7. **Plain words, coach's voice.** Short, warm, second person, one sentence of why. No abbreviations: write "easy effort (4 of 10)", "beats a minute", "per km", "seconds", never RPE, HR, HRV, bpm, /km or "s".
8. **Motion explains, then gets out of the way.** Three springs only. Things move to show where they came from or that something happened. Every animation becomes a 200 ms fade with Reduce Motion on.

## Typography

The scale is **Quiet** (Prakhar's pick, 2026-12-24): six sizes, one width, regular by default. Size and space set the order of a screen; weight only marks names.

SF Pro at its standard width for words and numbers. Three weights: **regular** for reading, **semibold** for names, titles and buttons, **bold** for the screen title only. Heavy, black, medium and Expanded are retired.

Every style maps to a Dynamic Type text style, so it scales. Fixed `size:` fonts are allowed only inside fixed-size art (avatars, emoji, the share card), marked `// fixed art`.

| Style | SwiftUI | Use |
|---|---|---|
| `number-hero` 48 semibold | `HeroNumber` | One per screen, on the hero card |
| `number-lg` 34 semibold | `Typo.numberLarge` | A number inside a ring or a tile |
| `large-title` 34 bold | `Typo.largeTitle` | The screen's title |
| `title` 20 semibold | `Typo.title` | Session names, card and section titles |
| `headline` 17 semibold | `Typo.headline` | Exercise names, row titles, buttons |
| `body` 17 | `Typo.body` | Coach notes, how-to, the unit beside the big number |
| `subheadline` 15 | `Typo.subhead` | Exercise numbers, row details, the line above a screen title |
| `subheadline-strong` 15 semibold | `Typo.subheadStrong` | Small buttons, names in compact rows |
| `footnote` 13 | `Typo.caption` | Labels, chips, week letters, timestamps. The smallest size |

Rules:

- One 48 point number per screen. Any other number takes the style of the words around it, with monospaced digits.
- Exercise numbers read as one line, "4 sets · 8 reps · 40 kg weight": numbers in `ink`, units in `ink-2`.
- Whole sentences are never semibold.
- Do not add a size between two of these. If something needs to stand out, give it space or move it up.
- Sentence case for text, Title Case for buttons (Start Workout, Save Workout). No all-caps labels. Line length under 60 characters in coach notes.

## Colour

Light and dark values for every token are in Colors. Roles:

- **Ground:** `bg` under everything, `surface` for cards, `surface-2` for tiles inside cards, `fill` for tracks.
- **Ink:** `ink` for text and neutral numbers, `ink-2` for units and details. `ink-3` is for placeholders only.
- **Action:** `accent` fills one primary button per screen; `accent-tint` fills secondary buttons; `accent-text` for links.
- **Kind of work (metric colours):** `run` blue, `strength` teal, `stations` indigo-blue, `recovery` sky. Colour marks the kind of work on icons, figures, charts and tile numbers; the numbers in an exercise row stay `ink`. Each has a tint for tiles and a `-text` variant where small text needs more contrast.
- **State:** `success` (done, on pace, always with a check), `danger` (behind, errors, always with an icon). The amber "caution" state is retired: "worth watching" uses neutral `ink-2` with an eye icon, so green and red keep their weight.
- **Stations:** the eight-step ramp `station-1` … `station-8` in race order, for the logo, the station ring and station charts only.
- **Hero:** `hero` electric blue #2F3CF4 with `on-hero` white and `on-hero-2` for details; `hero-deep` for pressed and chart tracks. Identical in light and dark, so it is the one constant in the app.
- **Brand gradient:** `brand-1` → `brand-2` → `brand-3`, splash and app icon only.

Contrast: all text pairs pass 4.5:1 in both themes; `recovery` and `strength` reach 3:1+ at 24 pt and use their `-text` variants below that.

## Curves and layout

- Screen margin `space-5` (20). Cards are separated by `space-4` (16), sections by `space-8` (32).
- Card padding `space-4`; hero cards `space-6`.
- Concentric corners: card 28 → tile 12 (16 padding); row 20 → icon well 10 (10 inset). Always `RoundedRectangle(cornerRadius:, style: .continuous)`.
- No hairline dividers between cards. Inside a card, a 0.5 pt `separator` only between repeating items.
- Shadows: `shadow-card` in light mode only; dark mode relies on `surface` against black.

## Components

The Components tab has a live preview of each. In SwiftUI they live in `DesignSystem/Components.swift`.

- **Hero card:** `hero` fill, `radius-card`, a title with one line under it, one `number-hero` with its unit beside them, and one white capsule button. Keep it under 170 points tall.
- **Button:** Primary (accent capsule, 52 tall), On hero (white capsule with `hero` label, Start Workout), Secondary (accent-tint capsule), Text. Pressed: scale 0.97.
- **Metric:** a number in its metric colour over a plain unit. Comes as a tile (in a `surface-2` well) or inline (in rows).
- **Card:** `surface`, `radius-card`, optional title row with a trailing text button.
- **List row:** a small card (`radius-row`) with a 40 pt icon well, title, detail and a trailing value or chevron.
- **Header button:** one 36 pt `accent-tint` circle at the end of a tab's title (`HeaderIcon`), the same on every tab.
- **Sheets:** Cancel and Save when there is something to save; an X at the top right when you only read, or changes save as you make them.
- **How it felt:** three buttons, Easy, Just right, Hard (`FeelPicker`), wherever a workout is logged.
- **Exercise row:** one design everywhere (Today, Plan, session sheet): 40 pt figure, name, its numbers on one 15 point line ("4 sets · 8 reps · 40 kg"), a one-line note. A tap opens the full note, the effort and how-to.
- **Chip:** 32 pt capsule; neutral, tinted (kind), or state with icon.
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
- **Outline words.** Share and milestone cards carry one huge outlined word (DONE, ON A ROLL) behind the number, sliding up 12 pt as the card settles. Texture, never information.
- **Swipe cards.** After a workout, the finish summary and milestones are a horizontal stack of hero cards (scroll-snapping, the side cards scaled to 0.92) with Share under them. Haptics: light impact on Start, success notification on Finish. With Reduce Motion: a 200 ms fade, no bounce, figures pause. No confetti, sparkles or particles.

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

SF Symbols only, in the weight of the text beside them (semibold next to headlines). Icons sit in a tinted well (`radius-icon`) in rows, and bare in chips and buttons. The logo (eight station segments around a chevron) is the only custom mark; exercise figures are the only illustrations.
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
