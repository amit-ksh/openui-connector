# OpenUI for PowerShell design system

`tokens.json` is the source of truth. `src/Wpf/Theme.cs` holds the same colours as two hex tables and the
test `Run-Wpf.ps1` ("design tokens: Theme.cs colours equal design/tokens.json") fails if they drift. Light is the
default theme (`Show-OpenUI -Theme Light`); Dark is `-Theme Dark`; `-Theme Auto` follows Windows.

Principles: calm canvas, white cards, one accent used for data and actions, numbers are the loudest thing on a
card, colour never carries meaning alone (icons and words too), everything readable at 1080p video scale.

## Foundations

**Colour** (light / dark). canvas #F2F4F7 / #0C0E12; surface #FFFFFF / #15181E; surface-muted #F7F8FA / #1B1F27;
border #E4E7EC / #2A2F3A; text #101828 / #F2F4F7; text-secondary #475467 / #A6AEBB; text-tertiary #667085 / #8891A0;
accent #2F6BFF / #5B8CFF; accent-strong (button fill) #2A62F0 / #5B8CFF; accent-hover; on-accent; accent-subtle and
accent-text for info; success, warning, danger each with a -subtle background (callouts, tags); focus-ring;
data-1..6 for series (accent first, then amber, green, violet, magenta, slate, so series also differ in lightness);
chart-muted (non-highlighted bars) and chart-strong (the largest bar); gridline.

**Contrast, checked in the test for both themes.** Text pairs need 4.5:1: text, text-secondary and text-tertiary on
canvas, surface and surface-muted; on-accent on accent-strong; on-danger on danger; accent-text on accent-subtle and
surface; success, warning and danger each on surface and on their -subtle background; text on every -subtle
background. Chart ink needs 3:1 on surface: chart-muted, chart-strong and data-1..6. The raw `accent` (#2F6BFF) is
4.50:1 on white, so it is used for data ink, focus and indicators, never for small text; button fills use accent-strong
(5.12:1 with white). Dark text-tertiary was lifted to #8891A0 (5.19:1 on surface-muted).

**Type.** Segoe UI Variable Display for numbers and headings, Segoe UI Variable Text for body, falling back to Segoe UI;
mono is Cascadia Mono falling back to Consolas. Scale (size/line): display 36/44 semibold (KPI values, tabular
figures), title 20/28 semibold, heading 16/24 semibold, body 14/20, label 12/16 medium (text-secondary), caption 12/16,
mono 13/20.

**Spacing** 4, 8, 12, 16, 20, 24, 32, 48. Cards pad 24; stacks gap 12 by default (16 / 20 / 28 / 36 for l / xl / 2xl),
page margin 24. **Radius** 6 controls, 12 cards and callouts, 999 pills (tags, segmented tabs, prompt bar).
**Elevation** card: 1 px down, 12 px blur, 6 % ink. popover: 6 px down, 24 px blur, 14 %.
**Motion** 150 / 200 / 300 ms; enter = fade + 10 px slide (200 ms); KPI count-up 300 ms; off with `OPENUI_NO_ANIMATION=1`.

## Components

**Metric / KPI.** Label (label style, text-secondary) above a display number; a trailing unit ("MB", "total") drops to 16 px
text-tertiary beside it; an optional delta line below in a semantic colour. Numbers animate up once and always end on the
exact value. A row of Metric or Card children shares the width equally (min 220 px per cell, wraps).

**Card.** surface, border hairline, radius 12, padding 24, card elevation. Title uses title style, subtitle caption
text-secondary. Cards never nest more than once.

**Stack / grid.** Gap from the scale. A row made only of Cards or Metrics becomes an equal-width grid.

**Button.** One primary per view: accent-strong fill, on-accent text, 40 px high, radius 6, semibold 14. Secondary: surface
with border. Destructive: danger fill (Stop, Delete). The accent, not near-black, is the primary because it is the only
colour the eye already associates with data and focus, so one hue means "this is live / this acts".

**Input / form field.** 40 px high, radius 6, border; focus draws the focus-ring colour. Label (label style) above, help text
(caption, text-tertiary) below. Single-line inputs are 280-520 px wide, never full width.

**Table.** Header in label style on the card, rows 14 px body with 1 px border dividers, numbers right
aligned and tabular, 9-10 px vertical cell padding.

**Charts.** Single series: bars in chart-muted, the largest in chart-strong; several series use data-1..6 in order.
Dashed gridlines, 12 px labels in text-secondary, rounded bar tops (radius up to 8), area charts fade data-1 from 43 % to 0,
line charts mark only the last point, donuts have a 68 % hole.

**Callout.** radius 12, a semantic -subtle background, icon (info, check, warning, cross) and title in the semantic text
colour, body in text. No left rule, no full-saturation fill. Variants: info (accent), success, warning, error.

**Tag.** Pill, mono 12, semantic -subtle background with the matching text colour; neutral uses surface-muted and text.

**Tabs.** Segmented control: surface-muted track with a border, the selected item is a surface pill; unselected items
are text-secondary.

**Prompt bar.** Pill input (surface, border) with a primary Send and a secondary Stop pill. The status bar is a surface strip
with a caption-size status and a dot (success = done, accent = working, danger = failed).

**Confirm dialog.** Window background canvas, 24 px padding, heading-style question, mono block on surface-muted for the tool name
and arguments, Cancel (secondary, default and Esc) and Run it (primary).

**Empty / streaming.** While a program streams, controls appear one at a time with the enter motion; a chart with no
rows says "No data" in text-secondary; fields are disabled until the stream ends.
