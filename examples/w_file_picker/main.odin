// Widget example: file picker. Enter opens a directory or chooses a file,
// Backspace goes up, Alt+H shows dotfiles, typing filters. Ctrl+O opens a
// second picker in a modal, for .odin files only.
//   Esc  quit (once the filter is empty) · Ctrl+C  quit
package main

import "core:fmt"
import "core:os"
import "core:strings"
import hnoss "../.."
import "../../backend"

main :: proc() {
	context.assertion_failure_proc = backend.assertion_failure_proc

	term, err := hnoss.init(hnoss.DEFAULT_OPTIONS + {.Mouse_Capture})
	if err != .None {
		fmt.eprintfln("hnoss: init failed: %v", err)
		os.exit(1)
	}
	defer hnoss.deinit(&term)

	browser, dialog: hnoss.File_Picker_State
	defer hnoss.file_picker_destroy(&browser)
	defer hnoss.file_picker_destroy(&dialog)
	picking := false
	chosen: string
	defer delete(chosen)
	events: []hnoss.Event
	loop: for {
		f := hnoss.begin_frame(&term)
		ui := hnoss.ui(f, events)
		area := hnoss.inset(f.area, 1)
		footer := hnoss.cut_bottom(&area, 1)
		hnoss.label(ui, footer, "[dim]Enter open · Backspace up · Alt+H hidden · type to filter · Ctrl+O .odin dialog · Esc quit[/]")
		cols := hnoss.split(area, .Horizontal, [?]hnoss.Size{hnoss.fill(2), hnoss.fill()}, gap = 1)

		inner := hnoss.box(ui, cols[0], "[b]Files[/]", {focused = !picking})
		if !picking { hnoss.focus(ui, &browser) }
		if path, ok := hnoss.file_picker(ui, inner, &browser, {columns = {.Size, .Modified}, filter = true}); ok {
			delete(chosen)
			chosen = strings.clone(path)
		}

		info := hnoss.box(ui, cols[1], "selection")
		if e, path, ok := hnoss.file_picker_selected(&browser); ok {
			kind := "directory" if e.is_dir else "file"
			if e.is_link { kind = fmt.tprintf("link to a %s", kind) }
			hnoss.label(ui, info, fmt.tprintf("[b]%s[/]\n%s, %d bytes\n\n[dim]%s[/]\n\nchosen: [b green]%s[/]", e.name, kind, e.size, path, chosen))
		} else {
			hnoss.label(ui, info, fmt.tprintf("chosen: [b green]%s[/]", chosen))
		}

		if picking {
			d := hnoss.modal(ui, hnoss.center(f.area, 60, 18), &picking, "[b]Open an .odin file[/]")
			hnoss.focus(ui, &dialog)
			if path, ok := hnoss.file_picker(ui, d, &dialog, {extensions = {".odin"}, columns = {.Size}}); ok {
				delete(chosen)
				chosen = strings.clone(path)
				picking = false
			}
		}

		for ev in hnoss.unhandled(ui) {
			switch {
			case hnoss.is_char(ev, 'o', {.Ctrl}):
				picking = true
			case hnoss.is_key(ev, .Esc) && !picking, hnoss.is_char(ev, 'c', {.Ctrl}):
				break loop
			}
		}
		hnoss.end_frame(&term)
		free_all(context.temp_allocator)
		events = hnoss.poll_events(&term, -1)
		if term.error != .None {
			break
		}
	}
}
