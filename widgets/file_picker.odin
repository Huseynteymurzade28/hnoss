package widgets

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"
import "core:time/datetime"
import "core:time/timezone"
import "core:unicode"
import "core:unicode/utf8"
import "../buffer"
import "../input"
import "../layout"
import "../pen"
import "../text"

File_Picker_State :: struct {
	// First, so the picker's address is the list's: hnoss.focus(ui, &picker)
	// focuses it.
	list:        List_State,
	dir:         string,              // the directory shown, absolute (owned); see file_picker_open
	show_hidden: bool,                // list dotfiles too; Alt+H toggles it
	err:         os.Error,            // why the last move failed (shown in place of the path until the next one)
	err_name:    string,              // what it failed on (owned)
	entries:     [dynamic]File_Entry, // what `dir` holds: directories first, then by name
	shown:       [dynamic]int,        // the entries listed in the last frame (-1 is "..")
	tz:          ^datetime.TZ_Region, // for the Modified column, loaded on first use
	tz_tried:    bool,
	want:        string,              // the name to select once listed (owned)
}

File_Entry :: struct {
	name:     string,    // owned
	is_dir:   bool,      // a directory, or a link to one
	is_link:  bool,      // a symbolic link (size and time are its target's)
	size:     i64,
	modified: time.Time,
}

File_Column :: enum u8 {
	Size,     // "4.2 K"; nothing for directories
	Modified, // "2026-11-30 14:02", local time
}

File_Picker_Options :: struct {
	extensions: []string,           // only the files ending in one of these (".odin"), case ignored; directories always
	columns:    bit_set[File_Column],
	filter:     bool,               // typing narrows the entries, as in `list`
}

// A directory browser built on `list`: the path on the top row, then
// "../", the directories (with a trailing "/") and the files. Every key of
// `list` works; Enter or a double click opens a directory or chooses a
// file, Backspace (on an empty filter) goes up, Alt+H shows or hides the
// dotfiles. Returns the chosen file's path (temp allocator).
//
// It starts in the working directory unless file_picker_open picked
// another. A directory it can't read leaves it where it was, with the
// error on the top row. Its entries are read when the directory changes;
// file_picker_reload reads them again. In a dialog:
//
//	if picking {
//		inner := hnoss.modal(ui, hnoss.center(f.area, 60, 20), &picking, "Open")
//		hnoss.focus(ui, &picker)
//		if path, ok := hnoss.file_picker(ui, inner, &picker, {columns = {.Size}}); ok {
//			open_file(path)
//			picking = false
//		}
//	}
file_picker :: proc(ui: ^Ui, area: Rect, state: ^File_Picker_State, opts := File_Picker_Options{}) -> (path: string, ok: bool) {
	if state.dir == "" {
		file_picker_open(state, ".")
	}
	if area.width <= 0 || area.height <= 0 {
		return
	}

	// Drawn again (once) when a key or a click moved it, so this frame
	// shows where it went: the events are all handled by then. The second
	// time starts from what was under it.
	under := save_cells(ui.buf, area)
	for pass in 0 ..< 2 {
		if pass > 0 { restore_cells(ui.buf, area, under) }
		moved := false
		body := area
		draw_dir_row(ui, layout.cut_top(&body, 1), state)
		items, hints := picker_rows(state, opts)
		if state.want != "" {
			for idx, i in state.shown {
				if idx >= 0 && state.entries[idx].name == state.want {
					state.list.selected = i
					state.list.offset = max(i - body.height / 2, 0) // in the middle; the list clamps it
					break
				}
			}
			delete(state.want)
			state.want = ""
		}
		list(ui, body, items, &state.list, {scrollbar = true, filter = opts.filter, hints = hints})

		if state.list.activated && state.list.selected < len(state.shown) {
			idx := state.shown[state.list.selected]
			switch {
			case idx < 0:
				file_picker_up(state)
			case state.entries[idx].is_dir:
				name := strings.clone(state.entries[idx].name, context.temp_allocator)
				if next, err := os.join_path({state.dir, name}, context.temp_allocator); err == nil {
					file_picker_open(state, next)
				}
			case:
				joined, err := os.join_path({state.dir, state.entries[idx].name}, context.temp_allocator)
				return joined, err == nil
			}
			moved = true
		}

		// What the list left: Backspace on an empty filter, Alt+H.
		if focused(ui, state) {
			for e, i in ui.events {
				if ui.handled[i] { continue }
				k, is_key := e.(input.Key)
				if !is_key || k.kind == .Release { continue }
				switch {
				case k.code == .Backspace && k.mods == {}:
					file_picker_up(state)
				case k.code == .Char && k.mods == {.Alt} && (k.char == 'h' || k.char == 'H'):
					keep := -2
					if s := state.list.selected; s >= 0 && s < len(state.shown) { keep = state.shown[s] }
					state.show_hidden = !state.show_hidden
					picker_select(state, opts, keep)
				case:
					continue
				}
				consume(ui, i)
				moved = true
			}
		}
		if !moved { break }
	}
	return
}

// The cells of `area` (temp allocator), row by row, for restore_cells.
@(private)
save_cells :: proc(b: ^buffer.Buffer, area: Rect) -> []buffer.Cell {
	r := layout.rect_intersection(area, b.area)
	out := make([]buffer.Cell, max(r.width * r.height, 0), context.temp_allocator)
	for y in 0 ..< r.height {
		for x in 0 ..< r.width {
			out[y * r.width + x] = buffer.get(b, r.x + x, r.y + y)^
		}
	}
	return out
}

@(private)
restore_cells :: proc(b: ^buffer.Buffer, area: Rect, cells: []buffer.Cell) {
	r := layout.rect_intersection(area, b.area)
	for y in 0 ..< r.height {
		for x in 0 ..< r.width {
			buffer.get(b, r.x + x, r.y + y)^ = cells[y * r.width + x]
		}
	}
}

// Shows `dir` (relative to the working directory, or absolute) from its
// top, with an empty filter. When it can't be read, the picker stays where
// it was and the error is returned (and shown).
file_picker_open :: proc(state: ^File_Picker_State, dir: string) -> os.Error {
	abs, aerr := os.get_absolute_path(dir, context.temp_allocator)
	if aerr == nil {
		aerr = picker_load(state, abs)
	}
	if aerr != nil {
		picker_fail(state, dir, aerr)
		return aerr
	}
	state.list.selected, state.list.offset = 0, 0
	list_set_query(&state.list, "")
	return nil
}

// Reads the directory again (after files changed), keeping the selection
// on the same name where it can.
file_picker_reload :: proc(state: ^File_Picker_State) -> os.Error {
	if state.dir == "" {
		return file_picker_open(state, ".")
	}
	name := ""
	if s := state.list.selected; s >= 0 && s < len(state.shown) && state.shown[s] >= 0 {
		name = strings.clone(state.entries[state.shown[s]].name, context.temp_allocator)
	}
	if err := picker_load(state, strings.clone(state.dir, context.temp_allocator)); err != nil {
		picker_fail(state, state.dir, err)
		return err
	}
	picker_select_name(state, name)
	return nil
}

// The highlighted entry and its path (temp allocator), e.g. for a preview;
// not ok on "../" or when nothing is listed. As of the last frame drawn.
file_picker_selected :: proc(state: ^File_Picker_State) -> (entry: File_Entry, path: string, ok: bool) {
	s := state.list.selected
	if s < 0 || s >= len(state.shown) || state.shown[s] < 0 {
		return
	}
	entry = state.entries[state.shown[s]]
	joined, err := os.join_path({state.dir, entry.name}, context.temp_allocator)
	return entry, joined, err == nil
}

file_picker_destroy :: proc(state: ^File_Picker_State) {
	picker_clear(state)
	delete(state.entries)
	delete(state.shown)
	delete(state.dir)
	delete(state.err_name)
	delete(state.want)
	if state.tz != nil { timezone.region_destroy(state.tz) }
	state^ = {}
}

// Goes to the parent directory, with the one it came from selected.
@(private)
file_picker_up :: proc(state: ^File_Picker_State) {
	parent := os.dir(state.dir)
	if parent == state.dir { return }
	from := strings.clone(os.base(state.dir), context.temp_allocator)
	if file_picker_open(state, parent) == nil {
		picker_select_name(state, from)
	}
}

@(private)
picker_fail :: proc(state: ^File_Picker_State, name: string, err: os.Error) {
	delete(state.err_name)
	state.err_name = strings.clone(name)
	state.err = err
}

@(private)
picker_clear :: proc(state: ^File_Picker_State) {
	for e in state.entries { delete(e.name) }
	clear(&state.entries)
	clear(&state.shown)
}

// Replaces the entries with those of `dir` (absolute); on an error nothing changes.
@(private)
picker_load :: proc(state: ^File_Picker_State, dir: string) -> os.Error {
	infos := os.read_all_directory_by_path(dir, context.temp_allocator) or_return
	picker_clear(state)
	for fi in infos {
		e := File_Entry{
			name     = strings.clone(fi.name),
			is_dir   = fi.type == .Directory,
			is_link  = fi.type == .Symlink,
			size     = fi.size,
			modified = fi.modification_time,
		}
		if e.is_link {
			if target, err := os.stat(fi.fullpath, context.temp_allocator); err == nil {
				e.is_dir = target.type == .Directory
				e.size, e.modified = target.size, target.modification_time
			}
		}
		append(&state.entries, e)
	}
	slice.sort_by(state.entries[:], proc(a, b: File_Entry) -> bool {
		if a.is_dir != b.is_dir { return a.is_dir }
		if c := fold_compare(a.name, b.name); c != 0 { return c < 0 }
		return a.name < b.name
	})
	if dir != state.dir {
		delete(state.dir)
		state.dir = strings.clone(dir)
	}
	state.err = nil
	return nil
}

// Compares ignoring case, rune by rune.
@(private)
fold_compare :: proc(a, b: string) -> int {
	i, j := 0, 0
	for i < len(a) && j < len(b) {
		ra, na := utf8.decode_rune(a[i:])
		rb, nb := utf8.decode_rune(b[j:])
		ra, rb = unicode.to_lower(ra), unicode.to_lower(rb)
		if ra != rb { return -1 if ra < rb else 1 }
		i, j = i + na, j + nb
	}
	return (len(a) - i) - (len(b) - j)
}

// Rebuilds state.shown and returns the list's items and hints (temp allocator).
@(private)
picker_rows :: proc(state: ^File_Picker_State, opts: File_Picker_Options) -> (items, hints: []string) {
	picker_filter(state, opts)
	items = make([]string, len(state.shown), context.temp_allocator)
	if opts.columns != {} {
		hints = make([]string, len(state.shown), context.temp_allocator)
	}
	for idx, i in state.shown {
		if idx < 0 {
			items[i] = "../"
			continue
		}
		e := &state.entries[idx]
		items[i] = fmt.tprintf("%s/", e.name) if e.is_dir else e.name
		if hints == nil { continue }
		size := "" if e.is_dir else format_size(e.size)
		switch opts.columns {
		case {.Size}:     hints[i] = size
		case {.Modified}: hints[i] = picker_time(state, e.modified)
		case:             hints[i] = fmt.tprintf("%5s  %s", size, picker_time(state, e.modified))
		}
	}
	return
}

// The entries to list: "..", then those that pass the hidden and extension filters.
@(private)
picker_filter :: proc(state: ^File_Picker_State, opts: File_Picker_Options) {
	clear(&state.shown)
	if os.dir(state.dir) != state.dir {
		append(&state.shown, -1)
	}
	outer: for e, i in state.entries {
		if !state.show_hidden && strings.has_prefix(e.name, ".") { continue }
		if !e.is_dir && len(opts.extensions) > 0 {
			for ext in opts.extensions {
				if len(e.name) > len(ext) && strings.equal_fold(e.name[len(e.name) - len(ext):], ext) {
					append(&state.shown, i)
					continue outer
				}
			}
			continue
		}
		append(&state.shown, i)
	}
}

// Selects the entry `keep` (an index into entries, -1 for "..") after the
// listing changed, or the nearest one listed before it.
@(private)
picker_select :: proc(state: ^File_Picker_State, opts: File_Picker_Options, keep: int) {
	picker_filter(state, opts)
	sel := 0
	for idx, i in state.shown {
		if idx <= keep { sel = i }
		if idx == keep { break }
	}
	state.list.selected = sel
}

// Selects the entry called `name` once the next frame has listed it.
@(private)
picker_select_name :: proc(state: ^File_Picker_State, name: string) {
	delete(state.want)
	state.want = strings.clone(name)
}

// "4.2 K", "812 B", "1.0 G": at most five columns.
@(private)
format_size :: proc(n: i64) -> string {
	if n < 1024 {
		return fmt.tprintf("%d B", n)
	}
	units := "KMGTPE"
	v := f64(n) / 1024
	u := 0
	for v >= 1023.95 && u < len(units) - 1 {
		v /= 1024
		u += 1
	}
	if v < 9.95 {
		return fmt.tprintf("%.1f %c", v, rune(units[u]))
	}
	return fmt.tprintf("%d %c", int(v + 0.5), rune(units[u]))
}

// "2026-11-30 14:02" in local time (UTC when the zone can't be loaded).
@(private)
picker_time :: proc(state: ^File_Picker_State, t: time.Time) -> string {
	if !state.tz_tried {
		state.tz_tried = true
		state.tz, _ = timezone.region_load("local")
	}
	dt, ok := time.time_to_datetime(t)
	if !ok {
		return "?"
	}
	if state.tz != nil {
		if local, lok := timezone.datetime_to_tz(dt, state.tz); lok { dt = local }
	}
	return fmt.tprintf("%04d-%02d-%02d %02d:%02d", dt.year, dt.month, dt.day, dt.hour, dt.minute)
}

// The directory, its start cut off with "…" when it doesn't fit; or the error.
@(private)
draw_dir_row :: proc(ui: ^Ui, row: Rect, state: ^File_Picker_State) {
	if state.err != nil {
		p := pen.begin(ui.buf, row, .Ellipsis, base = ui.theme.error)
		pen.write(&p, fmt.tprintf("%s: %v", os.base(state.err_name), state.err))
		pen.finish(&p)
		return
	}
	s := state.dir
	if text.width(s) > row.width && row.width > 1 {
		for text.width(s) > row.width - 1 {
			_, n := utf8.decode_rune(s)
			s = s[n:]
		}
		buffer.set_string(ui.buf, row.x, row.y, "…", ui.theme.muted, 1)
		buffer.set_string(ui.buf, row.x + 1, row.y, s, ui.theme.title, row.width - 1)
		return
	}
	buffer.set_string(ui.buf, row.x, row.y, s, ui.theme.title, row.width)
}
