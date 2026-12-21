# Cyber Ruder Plan · UI design notes

This is a working design record for the iPhone app, written after the 0.19–0.20
redesign pass. The product is a daily-use personal memory tool (**Operate** mode)
with one expressive moment: the pendant floating in the sky on the status tab.

## Direction

**Indigo dusk / morning mist.** One continuous atmosphere from the top of the
status tab to the page canvas: no bright band in dark mode, no hard cut to black.
Everything else is quiet porcelain and readable text. The goal is not a new
identity; it is to make the existing identity hold up in both appearances.

## Color tokens

| Role | Light | Dark |
| --- | --- | --- |
| canvas | `#EEF0F6` | `#0C0E14` |
| primary ink | `#111827` | `#F3F5FA` |
| secondary ink | `#5B6478` | `#98A2B8` |
| faint ink | `#8892A6` | `#677188` |
| accent | `#5146E5` | `#8A85FF` |
| on-accent text/dot | `#FFFFFF` | `#111827` |
| accent soft fill | accent @ 10% | accent @ 16% |
| card | `#FFFFFF` @ 94% | `#181B26` @ 92% |
| soft fill | `#E6E9F2` | `#212536` |

### Hero sky

- **Light**: `#1A2038 → #29314F → #4C547E → #7179A2 → #9298BA → #B0B5D0 → #CED1E2 → #E2E4EF → canvas (#EEF0F6)`.
- **Dark**: `#0D1224 → #131A31 → #1D2745 → #253057 → #2B365F → #252E51 → #1A213A → #111522 → canvas (#0C0E14)`.
- A low-opacity indigo radial glow sits only behind the pendant; it is never a
  bright wash in dark mode.
- Overscroll/pull-to-refresh above the hero extends the hero's **top color**
  (light `#1A2038`, dark `#0D1224`) with the measured pull distance. It must
  never reveal the page background as a sudden black/white block.

### Day-summary surface

- **Light**: `#FFFFFF → #F2F2FF`, accent hairline at 22%.
- **Dark**: `#1A1E2D → #20243A`, accent hairline at 28%.
- Text stays on semantic tokens (`ink`, `sub`, `accent`) and is never hard-coded
  white/black. Measured contrast on the dark gradient: headline ≥ 13:1,
  secondary body ≥ 5.5:1, accent/tip ≥ 4.6:1; light is higher.

## Typography

- **Chinese UI / body**: iOS system PingFang SC (`Font.system`), because this is
  a native Chinese reading surface and system faces track Dynamic Type and
  language punctuation well.
- **Brand**: Georgia is reserved for the single wordmark on the status hero.
  Do not use it for body copy or section titles.
- **Numbers / timestamps**: tabular digits (`monospacedDigit`) so times and
  counts don't jitter.
- Scale: page title 30 bold, section 18 bold, row title 16 semibold, body 15.5,
  caption 12 medium. The day-summary headline is 18 bold with generous leading.

## Layout & motion

- The hero is the one place to spend boldness. Connection cards and transcript
  rows stay calm, aligned to a single 18pt gutter.
- Only one non-user-triggered motion: the existing pendant float/breathe
  WebGL rotation. Do not add entrance animations to every section.
- State changes answer a user action: filter switches, segmented controls and
  hidden/undo use short ease-out feedback (≈150–200ms); sheets keep native
  presentation. Motion must remain interruptible. With Reduce Motion the
  pendant's auto-rotation is turned off while the model stays visible.
- Do not rely on color alone: selected filters/date cells carry shape/fill and
  accessibility traits; icon buttons keep explicit labels (e.g. “Edit transcript”,
  “Hide this transcript”).

## Accessibility & verification

- Text contrast checked against actual gradient endpoints (WCAG AA body, AAA for
  primary dark-mode headline).
- Interactive controls use plain `Button`s with labels; dynamic values use
  `monospacedDigit` and `.minimumScaleFactor` where the layout is tight.
- Verify light and dark simulator screenshots for: hero→canvas continuity, no
  black/white overscroll cap and readable day-summary surface. Check calendar
  selection, tap targets and labelled controls. Test in the iPhone Air iOS 26
  simulator; real-device check follows.
