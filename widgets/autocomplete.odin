package widgets

import "core:strings"
import "core:unicode/utf8"
import ev "../input"
import "../layout"
import "../pen"
import "../style"

Autocomplete_State :: struct {
	input:    Input_State, // the field: input_text(&state.input), input_set(&state.input, s)
	open:     bool,        // the suggestions are showing
	selected: int,         // the highlighted suggestion (a position in the ranked matches)
	offset:   int,         // first suggestion shown
}

// Where the suggestions come from when they depend on what is typed (the
// files in a directory, say): called with the text `before` the token being
// completed (the directory) and the `token` itself, after every edit, maybe
// more than once a frame. What it returns must last until the frame ends
// (the temp allocator will do); it is ranked by the token like `items`.
Autocomplete_Source :: #type proc(data: rawptr, before, token: string) -> []string

Autocomplete_Options :: struct {
	placeholder: string, // shown (muted) while the field is empty
	// Characters that end a token: only the token around the cursor is
	// completed, and accepting replaces just it. "" completes the whole text;
	// " " a word at a time (commands, tags), "/" a path one directory at a time.
	separators:  string,
	max_rows:    int,    // suggestions shown at once (default 8); the rest scroll
	width:       int,    // of the popup (default: the field's)
	no_ghost:    bool,   // don't preview the highlighted suggestion in the field
	source:      Autocomplete_Source, // when set, it gives the suggestions instead of `items`
	source_data: rawptr,
}

// A text field with suggestions: typing ranks `items` by fuzzy_score
// against the token being typed and opens a list of the matches under the
// field (or above it, where there is more room), the matched characters in
// theme.match. The highlighted one is previewed after the caret in
// theme.muted (a "ghost") when the caret is at the end. While it is open
//   ↑ ↓  Ctrl+P Ctrl+N  PgUp PgDn       move
//   Tab Enter, a click                  accept: the token becomes the suggestion
//   Esc, a click outside                close it
// and every other key edits the field (see `input`). Keys it doesn't use,
// such as Ctrl+C, are left to the app even while the list is open. While
// closed, ↓ opens it with every suggestion for the token, even an empty
// one; Enter sets state.input.submitted. Returns true when the text
// changed, by typing or by accepting.
//
//	commands := []string{"commit", "checkout", "cherry-pick", "push", "pull"}
//	cmd: hnoss.Autocomplete_State
//	defer hnoss.autocomplete_destroy(&cmd)
//	...
//	hnoss.autocomplete(ui, row, commands, &cmd, {separators = " "})
//	if cmd.input.submitted { run(hnoss.input_text(&cmd.input)) }
autocomplete :: proc(ui: ^Ui, area: Rect, items: []string, state: ^Autocomplete_State, opts := Autocomplete_Options{}) -> (changed: bool) {
	field := &state.input
	field.submitted = false
	if area.width <= 0 || area.height <= 0 {
		state.open = false
		return false
	}
	field.cursor = clamp(field.cursor, 0, len(field.text))
	max_rows := opts.max_rows if opts.max_rows > 0 else 8

	// Open last frame: the list had every event, and hands back the ones it
	// doesn't use to the widgets after it and to `unhandled`.
	popup_frame := state.open && ui.popup == &state.open
	if popup_frame {
		ui.popup = nil
		ui.events = ui.popup_events
	}
	has_focus := focused(ui, field)
	if !has_focus { state.open = false }

	shown := autocomplete_matches(items, state, opts)
	follow := false // the selection moved: scroll it into view
	refresh := proc(items: []string, state: ^Autocomplete_State, opts: Autocomplete_Options, shown: ^[]int, opened: bool) {
		shown^ = autocomplete_matches(items, state, opts)
		state.open = opened && len(shown) > 0
		state.selected, state.offset = 0, 0
	}

	for event, i in ui.events {
		if ui.handled[i] || released(event) { continue }
		switch e in event {
		case ev.Key:
			if !has_focus { continue }
			n := len(shown)
			nav := true
			if state.open {
				#partial switch e.code {
				case .Up:        state.selected -= 1
				case .Down:      state.selected += 1
				case .Page_Up:   state.selected -= max(max_rows - 1, 1)
				case .Page_Down: state.selected += max(max_rows - 1, 1)
				case .Esc:       state.open = false
				case .Enter:
					if autocomplete_accept(state, opts, items, shown) { changed = true }
				case .Tab:
					if e.mods != {} { nav = false; break }
					if autocomplete_accept(state, opts, items, shown) { changed = true }
				case .Char:
					switch {
					case e.char == 'p' && e.mods == {.Ctrl}: state.selected -= 1
					case e.char == 'n' && e.mods == {.Ctrl}: state.selected += 1
					case: nav = false
					}
				case:
					nav = false
				}
				state.selected = clamp(state.selected, 0, max(n - 1, 0))
				follow = true
			} else if e.code == .Down && e.mods == {} {
				refresh(items, state, opts, &shown, true)
				nav = state.open // nothing to show: the key is left to the app
			} else {
				nav = false
			}
			if nav {
				consume(ui, i)
				continue
			}
			used, edited := edit_key(ui.mem, field, e)
			if used { consume(ui, i) }
			if edited {
				changed = true
				refresh(items, state, opts, &shown, autocomplete_token(field, opts) != "")
			} else if used {
				state.open = false // the caret moved off what was being completed
			}
		case ev.Paste:
			if !has_focus { continue }
			if insert(field, single_line(e.text)) {
				changed = true
				refresh(items, state, opts, &shown, autocomplete_token(field, opts) != "")
			}
			consume(ui, i)
		case ev.Mouse:
			if !popup_frame { continue } // the field's, below
			popup, rows := autocomplete_popup(ui, area, len(shown), max_rows, opts.width)
			in_rows := state.open && layout.rect_contains(rows, e.x, e.y)
			row := state.offset + e.y - rows.y
			switch {
			case layout.rect_contains(area, e.x, e.y):
				// the field's: a press there places the caret and closes the list
				if e.kind == .Press { state.open = false }
				continue
			case in_rows && e.kind == .Press && e.button == .Left:
				if row < len(shown) {
					state.selected = row
					if autocomplete_accept(state, opts, items, shown) { changed = true }
				}
			case in_rows && (e.kind == .Move || e.kind == .Drag):
				if row < len(shown) { state.selected = row }
			case state.open && e.kind == .Scroll && layout.rect_contains(popup, e.x, e.y):
				#partial switch e.button {
				case .Wheel_Up:   state.offset -= 3
				case .Wheel_Down: state.offset += 3
				}
				state.offset = clamp(state.offset, 0, max(len(shown) - rows.height, 0))
			case e.kind == .Press && !(state.open && layout.rect_contains(popup, e.x, e.y)):
				state.open = false // a click anywhere else
			}
			consume(ui, i)
		case ev.Resize, ev.Focus:
		}
	}

	// The field: drawing, the caret, and its mouse (Enter's `submitted`
	// was set above, and `input` clears it).
	submitted := field.submitted
	input(ui, area, field, {placeholder = opts.placeholder})
	field.submitted = submitted

	n := len(shown)
	if !state.open || n == 0 {
		state.open = false
		return changed
	}
	popup, rows := autocomplete_popup(ui, area, n, max_rows, opts.width)
	state.selected = clamp(state.selected, 0, n - 1)
	if follow && state.selected < state.offset { state.offset = state.selected }
	if follow && state.selected >= state.offset + rows.height { state.offset = state.selected - rows.height + 1 }
	state.offset = clamp(state.offset, 0, max(n - rows.height, 0))

	list := autocomplete_items(items, field, opts)
	from, to := autocomplete_token_range(field, opts)
	token := string(field.text[from:field.cursor])
	if !opts.no_ghost && token != "" && to == len(field.text) && field.cursor == to {
		if _, _, sel := selection_range(field); !sel {
			draw_ghost(ui, area, field, list[shown[state.selected]], token)
		}
	}
	ui.mem.popup = &state.open
	ui.overlay = List_Overlay{popup, list, state.selected, state.offset, false, shown, token}
	return changed
}

autocomplete_destroy :: proc(state: ^Autocomplete_State) {
	input_destroy(&state.input)
	state^ = {}
}

// The token being completed: from the separator before the cursor to it.
@(private)
autocomplete_token :: proc(field: ^Input_State, opts: Autocomplete_Options) -> string {
	from, _ := autocomplete_token_range(field, opts)
	return string(field.text[from:field.cursor])
}

// The token around the cursor, separator to separator: what accepting replaces.
@(private)
autocomplete_token_range :: proc(field: ^Input_State, opts: Autocomplete_Options) -> (from, to: int) {
	s := string(field.text[:])
	from, to = 0, len(s)
	if opts.separators == "" {
		return
	}
	if i := strings.last_index_any(s[:field.cursor], opts.separators); i >= 0 {
		_, w := utf8.decode_rune_in_string(s[i:])
		from = i + w
	}
	if i := strings.index_any(s[field.cursor:], opts.separators); i >= 0 {
		to = field.cursor + i
	}
	return
}

@(private)
autocomplete_items :: proc(items: []string, field: ^Input_State, opts: Autocomplete_Options) -> []string {
	if opts.source != nil {
		from, _ := autocomplete_token_range(field, opts)
		return opts.source(opts.source_data, string(field.text[:from]), string(field.text[from:field.cursor]))
	}
	return items
}

// The suggestions for the token, best first, as indexes into the items.
@(private)
autocomplete_matches :: proc(items: []string, state: ^Autocomplete_State, opts: Autocomplete_Options) -> []int {
	list := autocomplete_items(items, &state.input, opts)
	ranked := palette_matches(list, autocomplete_token(&state.input, opts))
	out := make([]int, len(ranked), context.temp_allocator)
	for m, i in ranked { out[i] = m.index }
	return out
}

// Replaces the token with the highlighted suggestion (one undo step) and closes.
@(private)
autocomplete_accept :: proc(state: ^Autocomplete_State, opts: Autocomplete_Options, items: []string, shown: []int) -> bool {
	state.open = false
	if len(shown) == 0 {
		return false
	}
	list := autocomplete_items(items, &state.input, opts)
	pick := list[shown[clamp(state.selected, 0, len(shown) - 1)]]
	from, to := autocomplete_token_range(&state.input, opts)
	if string(state.input.text[from:to]) == pick {
		move(&state.input, to, false)
		return false
	}
	return replace(&state.input, from, to, pick)
}

// The popup's place, and its rows inside the border.
@(private)
autocomplete_popup :: proc(ui: ^Ui, field: Rect, n, max_rows, width: int) -> (popup, rows: Rect) {
	w := width if width > 0 else field.width
	popup = place_popup(ui.area, field, max(w, 8), min(n, max_rows) + 2)
	return popup, layout.inset(popup, 1)
}

// The rest of `pick` after the typed `token`, muted, from the caret on; only
// when it starts with the token (ignoring case).
@(private)
draw_ghost :: proc(ui: ^Ui, area: Rect, field: ^Input_State, pick, token: string) {
	if len(pick) <= len(token) || !strings.equal_fold(pick[:len(token)], token) {
		return
	}
	x := area.x + cells_before(field, {}, field.cursor) - field.scroll
	room := layout.rect_right(area) - x
	if room <= 0 {
		return
	}
	p := pen.begin(ui.buf, {x, area.y, room, 1}, .Clip, base = style.patch(ui.theme.input, ui.theme.muted))
	pen.write(&p, single_line(pick[len(token):]))
	pen.finish(&p)
}
