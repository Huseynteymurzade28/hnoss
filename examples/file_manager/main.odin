// Example: a small file manager. A file picker beside a preview of the
// highlighted entry (text with highlighting, or a hex dump for binaries),
// in a resizable split. Copy, move and delete ask first.
//   ↑↓ Enter Backspace  browse (Alt+H dotfiles) · Tab  focus the preview
//   c copy · m move · d / Delete delete · r reload · q quit
package main

import "core:fmt"
import "core:os"
import "core:strings"
import "core:unicode/utf8"
import hnoss "../.."
import "../../backend"

TEXT_LIMIT :: 256 * 1024 // bytes of a text file previewed
HEX_LIMIT  :: 4 * 1024   // bytes of a binary file previewed

Op :: enum { None, Copy, Move, Delete }

Preview :: struct {
	path:      string, // what it shows (owned); "" for nothing
	text:      string, // the text, or the hex dump (owned)
	binary:    bool,
	truncated: bool,
	language:  ^hnoss.Language,
	err:       os.Error,
	code:      hnoss.Code_State,
}

App :: struct {
	picker:    hnoss.File_Picker_State,
	split:     hnoss.Split_State,
	preview:   Preview,
	op:        Op,
	open:      bool,   // the dialog is showing
	src:       string, // what the dialog is about (owned)
	dest:      hnoss.Input_State,
	cancel:    hnoss.Button_State,
	confirm:   hnoss.Button_State,
}

main :: proc() {
	context.assertion_failure_proc = backend.assertion_failure_proc

	term, err := hnoss.init(hnoss.DEFAULT_OPTIONS + {.Mouse_Capture})
	if err != .None {
		fmt.eprintfln("hnoss: init failed: %v", err)
		os.exit(1)
	}
	defer hnoss.deinit(&term)

	app := App{split = {ratio = 0.4}}
	defer app_destroy(&app)
	if len(os.args) > 1 {
		hnoss.file_picker_open(&app.picker, os.args[1])
	}

	events: []hnoss.Event
	loop: for {
		f := hnoss.begin_frame(&term)
		ui := hnoss.ui(f, events)
		area := f.area
		footer := hnoss.cut_bottom(&area, 1)
		hnoss.key_hints(ui, footer, {{"Enter", "open"}, {"⌫", "up"}, {"Tab", "preview"}, {"c", "copy"}, {"m", "move"}, {"d", "delete"}, {"r", "reload"}, {"Alt+H", "hidden"}, {"q", "quit"}})
		if !app.open {
			hnoss.focus_order(ui, {&app.picker, &app.preview.code})
		}

		inner := hnoss.box(ui, area, "[b]Files[/]")
		left, right := hnoss.split_pane(ui, inner, .Horizontal, &app.split, {min_first = 20, min_second = 20, join = true})
		hnoss.file_picker(ui, hnoss.pad(left, 0, 1, 0, 0), &app.picker, {columns = {.Size}}) // a chosen file is just previewed
		draw_preview(ui, hnoss.pad(right, 0, 0, 0, 1), &app.preview, &app.picker)

		if app.open {
			draw_dialog(ui, f.area, &app)
		}

		for ev in hnoss.unhandled(ui) {
			switch {
			case hnoss.is_char(ev, 'q'), hnoss.is_char(ev, 'c', {.Ctrl}):
				break loop
			case hnoss.is_char(ev, 'c'): start(ui, &app, .Copy)
			case hnoss.is_char(ev, 'm'): start(ui, &app, .Move)
			case hnoss.is_char(ev, 'd'), hnoss.is_key(ev, .Delete): start(ui, &app, .Delete)
			case hnoss.is_char(ev, 'r'):
				hnoss.file_picker_reload(&app.picker)
				preview_forget(&app.preview)
			}
		}
		hnoss.end_frame(&term)
		free_all(context.temp_allocator)
		events = hnoss.poll_events(&term, hnoss.timeout(&term, -1))
		if term.error != .None {
			break
		}
	}
}

app_destroy :: proc(app: ^App) {
	hnoss.file_picker_destroy(&app.picker)
	hnoss.input_destroy(&app.dest)
	preview_forget(&app.preview)
	delete(app.src)
}

// Opens the dialog for `op` on the highlighted entry. It is focused now,
// not when it is first drawn: keys that come before that frame would go
// to the picker, which is drawn first.
start :: proc(ui: ^hnoss.Ui, app: ^App, op: Op) {
	_, path, ok := hnoss.file_picker_selected(&app.picker)
	if !ok { return }
	delete(app.src)
	app.src = strings.clone(path)
	app.op, app.open = op, true
	hnoss.input_set(&app.dest, path)
	hnoss.focus(ui, &app.cancel if op == .Delete else rawptr(&app.dest))
}

draw_dialog :: proc(ui: ^hnoss.Ui, frame: hnoss.Rect, app: ^App) {
	name := os.base(app.src)
	if app.op == .Delete {
		what := "[b red]and everything in it[/]" if os.is_dir(app.src) else ""
		d := hnoss.modal(ui, hnoss.center(frame, 50, 7), &app.open, "[b]Delete[/]")
		hnoss.focus_order(ui, {&app.cancel, &app.confirm})
		hnoss.label(ui, hnoss.cut_top(&d, 2), fmt.tprintf("Delete [b]%s[/] %s?", name, what), align = .Center)
		cols := hnoss.split(hnoss.cut_top(&d, 1), .Horizontal, [?]hnoss.Size{hnoss.fill(), hnoss.fill()}, gap = 2)
		if hnoss.button(ui, cols[0], "Cancel", &app.cancel) {
			app.open = false
		}
		if hnoss.button(ui, cols[1], "[red]Delete[/]", &app.confirm) {
			finish(ui, app)
		}
		return
	}

	verb := "Copy" if app.op == .Copy else "Move"
	d := hnoss.modal(ui, hnoss.center(frame, min(frame.width - 4, 70), 6), &app.open, fmt.tprintf("[b]%s[/]", verb))
	hnoss.focus(ui, &app.dest)
	hnoss.label(ui, hnoss.cut_top(&d, 1), fmt.tprintf("%s [b]%s[/] to:", verb, name))
	hnoss.input(ui, hnoss.cut_top(&d, 1), &app.dest)
	hnoss.cut_top(&d, 1)
	hnoss.label(ui, d, "[dim]Enter confirm · Esc cancel[/]")
	if app.dest.submitted {
		finish(ui, app)
	}
}

// Does what the dialog asked, says how it went and closes it.
finish :: proc(ui: ^hnoss.Ui, app: ^App) {
	app.open = false
	name := os.base(app.src)
	dest := strings.trim_space(hnoss.input_text(&app.dest))
	err: os.Error
	switch app.op {
	case .None:
		return
	case .Delete:
		err = os.remove_all(app.src) if os.is_dir(app.src) else os.remove(app.src)
	case .Copy, .Move:
		switch {
		case dest == "" || dest == app.src:
			return
		case os.exists(dest):
			hnoss.toast(ui, fmt.tprintf("[b]%s[/] already exists", os.base(dest)), .Error)
			return
		case app.op == .Move:
			err = os.rename(app.src, dest)
		case os.is_dir(app.src):
			err = os.copy_directory_all(dest, app.src)
		case:
			err = os.copy_file(dest, app.src)
		}
	}
	if err != nil {
		hnoss.toast(ui, fmt.tprintf("%v [b]%s[/]: %v", app.op, name, err), .Error)
	} else {
		done := [Op]string{.None = "", .Copy = "Copied", .Move = "Moved", .Delete = "Deleted"}
		hnoss.toast(ui, fmt.tprintf("%s [b]%s[/]", done[app.op], name), .Success)
	}
	hnoss.file_picker_reload(&app.picker)
	preview_forget(&app.preview)
}

draw_preview :: proc(ui: ^hnoss.Ui, area: hnoss.Rect, p: ^Preview, picker: ^hnoss.File_Picker_State) {
	body := area
	head := hnoss.cut_top(&body, 1)
	e, path, ok := hnoss.file_picker_selected(picker)
	if !ok {
		hnoss.label(ui, head, "[dim]nothing selected[/]")
		return
	}
	if e.is_dir {
		hnoss.label(ui, head, fmt.tprintf("[b]%s/[/]  [dim]directory[/]", e.name))
		return
	}
	if path != p.path {
		preview_load(p, path, e.size)
	}

	info := "text"
	switch {
	case p.err != nil:   info = fmt.tprintf("[red]%v[/]", p.err)
	case p.binary:       info = "binary, first 4 KiB"
	case p.truncated:    info = "text, first 256 KiB"
	case p.language != nil: info = p.language.name
	}
	hnoss.label(ui, head, fmt.tprintf("[b]%s[/]  [dim]%d bytes · %s[/]", e.name, e.size, info))
	if p.err == nil {
		hnoss.code_view(ui, body, p.text, &p.code, {language = p.language, no_line_numbers = p.binary, scrollbar = true})
	}
}

preview_forget :: proc(p: ^Preview) {
	delete(p.path)
	delete(p.text)
	p^ = {}
}

// Reads the start of the file: as text when it is UTF-8 without NULs,
// else as a hex dump.
preview_load :: proc(p: ^Preview, path: string, size: i64) {
	preview_forget(p)
	p.path = strings.clone(path)
	f, err := os.open(path)
	if err != nil {
		p.err = err
		return
	}
	defer os.close(f)
	buf := make([]u8, TEXT_LIMIT, context.temp_allocator)
	n, rerr := os.read(f, buf)
	if rerr != nil && rerr != .EOF {
		p.err = rerr
		return
	}
	data := buf[:n]
	p.binary = !utf8.valid_string(string(whole_runes(data))) || strings.index_byte(string(data), 0) >= 0
	if p.binary {
		data = data[:min(n, HEX_LIMIT)]
		p.text = hex_dump(data)
		p.truncated = size > i64(len(data))
		return
	}
	p.text = strings.clone(string(data))
	p.truncated = size > i64(n)
	p.language = language_for(path)
}

// `data` without its last rune, which a read may have cut in half.
whole_runes :: proc(data: []u8) -> []u8 {
	for k in 1 ..= min(4, len(data)) {
		if utf8.rune_start(data[len(data) - k]) { return data[:len(data) - k] }
	}
	return data
}

// "00000010  7f 45 4c 46 02 01 01 00  00 00 00 00 00 00 00 00  |.ELF............|"
hex_dump :: proc(data: []u8) -> string {
	sb := strings.builder_make()
	for off := 0; off < len(data); off += 16 {
		row := data[off:min(off + 16, len(data))]
		fmt.sbprintf(&sb, "%08x  ", off)
		for i in 0 ..< 16 {
			if i < len(row) { fmt.sbprintf(&sb, "%02x ", row[i]) } else { strings.write_string(&sb, "   ") }
			if i == 7 { strings.write_byte(&sb, ' ') }
		}
		strings.write_string(&sb, " |")
		for b in row {
			strings.write_byte(&sb, b if b >= 0x20 && b < 0x7f else '.')
		}
		strings.write_string(&sb, "|\n")
	}
	return strings.to_string(sb)
}

language_for :: proc(path: string) -> ^hnoss.Language {
	switch strings.to_lower(os.ext(path), context.temp_allocator) {
	case ".odin":                      return hnoss.LANG_ODIN
	case ".c", ".h", ".cpp", ".hpp":   return hnoss.LANG_C
	case ".go":                        return hnoss.LANG_GO
	case ".py":                        return hnoss.LANG_PYTHON
	case ".js", ".ts", ".mjs":         return hnoss.LANG_JAVASCRIPT
	case ".sh", ".bash", ".zsh":       return hnoss.LANG_SHELL
	}
	return nil
}
