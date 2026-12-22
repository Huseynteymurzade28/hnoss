// Widget example: diff view. With no arguments it shows two versions of a
// small program; `w_diff old new` compares two files and `w_diff x.patch`
// shows a unified diff (git diff > x.patch).
//   s  side by side / unified      c  fold unchanged lines / show all
//   w  changed words on / off      x  code colors on / off
//   n N  next / previous change    ↑↓ PgUp PgDn Home End ←→ scroll
//   q  quit
package main

import "core:fmt"
import "core:os"
import hnoss "../.."
import "../../backend"

OLD :: `package main

import "core:fmt"

// Greets everyone on the list.
main :: proc() {
	names := []string{"Aysel", "Rəşad", "Nigar"}
	for name in names {
		fmt.println("Hello,", name)
	}
	total := len(names)
	fmt.printf("%d people\n", total)
}

helper :: proc(x: int) -> int {
	return x * 2
}
`

NEW :: `package main

import "core:fmt"
import "core:strings"

// Greets everyone on the list, loudly.
main :: proc() {
	names := []string{"Aysel", "Rəşad", "Nigar", "Elvin"}
	for name in names {
		fmt.println("Salam,", strings.to_upper(name))
	}
	total := len(names)
	fmt.printf("%d people\n", total)
}

helper :: proc(x: int) -> int {
	return x * 3
}
`

main :: proc() {
	context.assertion_failure_proc = backend.assertion_failure_proc

	lines: []hnoss.Diff_Line
	title := "two versions of main.odin"
	code := true
	switch len(os.args) {
	case 1:
		lines = hnoss.diff_lines(OLD, NEW)
	case 2:
		lines = hnoss.diff_parse(read(os.args[1]))
		title = os.args[1]
		code = false
	case:
		lines = hnoss.diff_lines(read(os.args[1]), read(os.args[2]))
		title = fmt.aprintf("%s → %s", os.args[1], os.args[2])
		code = false
	}
	defer delete(lines)

	term, err := hnoss.init(hnoss.DEFAULT_OPTIONS + {.Mouse_Capture})
	if err != .None {
		fmt.eprintfln("hnoss: init failed: %v", err)
		os.exit(1)
	}
	defer hnoss.deinit(&term)

	st: hnoss.Diff_State
	side, fold, words := true, true, true
	added, removed := hnoss.diff_stats(lines)
	events: []hnoss.Event
	loop: for {
		f := hnoss.begin_frame(&term)
		ui := hnoss.ui(f, events)
		area := f.area
		footer := hnoss.cut_bottom(&area, 1)
		hnoss.label(ui, footer, " [dim]s side by side · c fold · w words · x colors · n N changes · q quit[/]")
		inner := hnoss.box(ui, area, fmt.tprintf("[b]%s[/]  [green]+%d[/] [red]-%d[/]", title, added, removed), {focused = true})
		hnoss.focus(ui, &st)
		hnoss.diff_view(ui, inner, lines, &st, {
			side_by_side  = side,
			context_lines = 3 if fold else nil,
			no_words      = !words,
			language      = hnoss.LANG_ODIN if code else nil,
			scrollbar     = true,
		})

		for ev in hnoss.unhandled(ui) {
			switch {
			case hnoss.is_char(ev, 's'): side = !side
			case hnoss.is_char(ev, 'c'): fold = !fold
			case hnoss.is_char(ev, 'w'): words = !words
			case hnoss.is_char(ev, 'x'): code = !code
			case hnoss.is_char(ev, 'q'), hnoss.is_char(ev, 'c', {.Ctrl}): break loop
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

// A file's text; the program stops when it can't be read. It is kept for
// the whole run: the diff's lines point into it.
read :: proc(path: string) -> string {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintfln("w_diff: %s: %v", path, err)
		os.exit(1)
	}
	return string(data)
}
