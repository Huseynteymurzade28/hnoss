# Changelog

All notable changes to hnoss. Versions are git tags; pin one by checking it
out in the submodule (`git -C libs/hnoss checkout v0.3.1`).

## Unreleased

### Widgets

- **`autocomplete`**: a text field with suggestions (#96). Typing ranks the
  candidates by `fuzzy_score` against the word being typed and opens a list
  under the field; the highlighted one is shown dim after the caret, and
  Tab or Enter takes it. `separators` completes a token at a time (words,
  path components), and a `source` proc can supply candidates from what is
  typed, such as the files of the directory so far. Keys the open list has
  no use for still reach the app. Example: `w_autocomplete`.
- **`list_virtual` and `table_virtual`**: a list and a table over a row
  count and a procedure that gives only the rows on screen, so a million
  rows cost the same per frame as a hundred (#95). Selection, scrolling and
  sortable headers work as before; sorting the data is the app's, and the
  list's filter is not offered. `table` now runs on the same code.
  Example: `w_virtual`; benchmark: `bench/rows`, run by `./build.sh bench`.
- **`diff_view`**: a diff, unified or side by side, with line numbers, a
  + / - gutter, the changed words inside a changed line marked, unchanged
  runs folded to `context_lines`, code colors and n / N to jump between
  changes (#99). Its lines come from `diff_lines` (two texts; Myers, with a
  patience-style fallback for very different ones) or `diff_parse` (a
  unified diff such as git's). Example: `w_diff`.

### Theme

- `diff_add_word` and `diff_remove_word`: the changed words in a diff_view,
  set in every preset. A theme of your own that leaves them out gets no
  word marking until it sets them.

## v0.3.1 (2026-12-17)

Fixes from a code review of v0.3.0. Nothing is removed or renamed; two
procs are new, `text.is_control` and `buffer.fit_symbol`.

### Fixes

- **C1 controls and DEL no longer reach the terminal.** U+0080 to U+009F
  and DEL after a glyph were joined to it as combining marks, so text such
  as a file name with U+009B (CSI) could clear the screen. They are now
  clusters of their own with width 0, which drawing skips, and pastes into
  `input` and `text_area` drop them (#103).
- **A zero-width cell no longer shifts what follows it on screen.** `diff`
  took every cell to move the cursor at least one column, so the next
  changed cell landed one column left. It now moves the cursor explicitly
  after such a cell, and `input` no longer draws a lone combining mark as a
  cell of its own (#104).
- **Text drawn through a pen no longer holds invalid UTF-8.** A grapheme
  longer than a cell's 35 bytes (stacked combining marks, long ZWJ
  sequences) was cut mid-rune in labels, lists, logs and markdown. It is now
  cut at a rune boundary, as `set_string` already did; the shared helper is
  `buffer.fit_symbol` (#105).
- **`table_sort` no longer takes words such as "nano", "Nancy" or
  "info.txt" for NaN and Inf.** They sorted as numbers, and NaN broke the
  ordering, so the result depended on the rows' starting order. Only a
  cell that starts with a digit (after an optional sign or ".") counts as a
  number now (#106).
- **`palette` no longer locks up a small frame.** Under 7 rows or 14
  columns it took the focus but drew nothing, and Esc didn't close it. It
  now drops its margins to fit (5 rows and 10 columns are enough), and
  closes, giving the focus back, when even that doesn't fit (#107).
- **Held keys repeat through the keymap.** With `Key_Release_Events` a
  repeat (`kind = .Repeat`) matched no binding, so a key bound through
  `actions` fired once while held, and a repeat in the middle of a chord
  dropped it. `normalize_key` now clears `kind`, and `keymap_feed` ignores
  releases (#108).
- **`number_input` no longer changes a long value on focus.** Text past 32
  characters (1e40, or many digits with `decimals`) was cut when the field
  was focused and read back when it lost focus: 1e40 became 1e31. Such a
  value is now shown whole and only stepped, never typed into (#109).

## v0.3.0 (2026-12-16)

The biggest release yet: macOS and FreeBSD, images, inline mode, menus,
pickers, markdown, and a keymap layer, plus a tutorial and an API reference.

### Breaking changes

- **Struct literals written positionally no longer compile** where a struct
  gained fields, as Odin wants every field in a positional literal. Name the
  fields instead (`hnoss.Key{code = .Char, char = 'q'}`):
  - `Key`: `kind` (press, repeat or release)
  - `Mouse`: `clicks`
  - `Style`: `underline`, `underline_color`, `link`
  - `Column`: `min_width`
  - `Cursor`: `shape`, `blink`
  - `Theme`, `buffer.Cell` and `backend.Size` gained fields too
- **`DEFAULT_OPTIONS` now has `.Ctrl_Z_Suspends` and `.Query_Caps`.**
  Ctrl+Z suspends the program like in a shell, and `poll_events` swallows
  the key: leave the option out if the app uses Ctrl+Z (e.g. for undo). At
  startup hnoss asks the terminal what it supports and waits up to 100 ms
  for the answer.
- `Options` is a `bit_set` over `u16` instead of `u8`.
- `Table_State` is its own struct (with `using list: List_State`) instead of
  another name for `List_State`. Its fields and `&state` as a `^List_State`
  work as before; assigning a `List_State` to it does not.

### Platforms

- macOS backend (#31) and FreeBSD backend (#50), both in CI.
- Inline mode: draw in a few lines below the shell prompt instead of the
  alternate screen, with `print_above` for log lines (#89).
- Suspend and resume on Ctrl+Z (SIGTSTP / SIGCONT), with a full redraw.
- Query the terminal's capabilities at startup (XTVERSION, DA1, DECRQM,
  DECRQSS) to pick color depth, underline styles, images and grapheme
  clustering (#54).

### Rendering and text

- Colors are downsampled to the terminal's depth (truecolor, 256, 16), and
  `NO_COLOR` is honored.
- Underline shapes and colors, and OSC 8 hyperlinks (#53).
- Clipboard (OSC 52), window title and cursor shape.
- Grapheme clustering mode (DEC 2027) and corrected emoji widths (#90).
- Images: kitty graphics protocol, sixel, and half blocks everywhere else
  (#76, #88).
- Animation: easing, tweens tied to frame time, modal fade-in (#74).
- Reduced motion, by option or the `HNOSS_REDUCE_MOTION` environment
  variable (#101).
- Built-in themes: light, high contrast, Odlar Yurdu and Xəzər.

### Input

- Double and triple clicks (`Mouse.clicks`).
- Hover state for widgets (#51).
- Keymap with chords, rebinding and a generated help page (#72).
- Key release and repeat events with the kitty keyboard protocol, opt-in
  with `.Key_Release_Events` (#100).
- The input parser is fuzzed, and the bugs that found are fixed (#71).

### Widgets

- New: tree (with guides), log view that follows the tail, bar chart,
  slider and number input, toast notifications, key hints and help page,
  tooltip (#52), status bar (#65), heatmap (#66), braille canvas (#67),
  resizable split pane (#70), stepper (#75), form validation (#79),
  command palette with fuzzy matching (#80), code view with line numbers
  and highlighting (#82), file picker (#83), menu bar and context menu
  (#85), calendar and date picker (#86), markdown view (#87).
- List: type-to-filter, and hints on the right.
- Table: sorting and horizontal scroll with frozen columns (#81).
- Text input: selection, undo/redo and clipboard (#78).

### Docs, tools and examples

- Tutorial that builds a todo app step by step (#92).
- API reference generated from the doc comments (#91).
- Test helpers: `expect_screen` / `expect_style` text snapshots and a
  scripted input driver (#73).
- Examples: a small file manager (#84), and a seamless demo loop (#77).

### Fixes

- The overlay's scrollbar no longer takes `&offset` of a local (#69).
- Markdown: an indented code block followed by a line no longer panics or
  drops a line of code (#102).

## v0.2.0 (2026-11-02)

Forms, overlays and more input.

- New widgets: button; checkbox, toggle and radio; select / dropdown; text
  area for multi-line editing; modal dialog that dims the frame and holds
  input back from the widgets under it; scroll view that clips its content
  and keeps mouse events inside the viewport; spinner.
- Input: focus in/out events (DECSET 1004).
- Fix: list and table clamp the selection and offset after every event
  (#29).

## v0.1.0 (2026-10-30)

The first release.

- Terminal: raw mode, alternate screen, bracketed paste, mouse capture and
  the kitty keyboard protocol; restored on exit, panic and signals. Linux
  only.
- Input: an incremental escape-sequence parser for keys, modifiers, mouse,
  paste and resize.
- Rendering: a double-buffered diff with one write per frame.
- Text: Unicode widths, grapheme clusters, wrapping and `[b red]markup[/]`.
- Layout: edge cuts, proportional split, grid and center.
- Widgets: box, label, paragraph, scrollbar, list, table, tabs, gauge,
  sparkline, braille graph and text input, with focus and themes.
