// Widget example: code view. Shows its own source, highlighted as Odin;
// d switches to a diff. ↑↓ jk PgUp PgDn g G move, ←→ hl scroll sideways,
// click picks a line, the wheel scrolls.
//   q / Esc  quit
package main

import "core:fmt"
import "core:os"
import hnoss "../.."
import "../../backend"

SOURCE :: #load("main.odin", string)

DIFF :: `--- a/greet.odin
+++ b/greet.odin
@@ -1,7 +1,8 @@
 package greet

 import "core:fmt"

-greet :: proc(name: string) {
-	fmt.println("Hello,", name)
+greet :: proc(name: string, times := 1) {
+	for _ in 0 ..< times {
+		fmt.println("Salam,", name)
+	}
 }
`

main :: proc() {
	context.assertion_failure_proc = backend.assertion_failure_proc

	term, err := hnoss.init(hnoss.DEFAULT_OPTIONS + {.Mouse_Capture})
	if err != .None {
		fmt.eprintfln("hnoss: init failed: %v", err)
		os.exit(1)
	}
	defer hnoss.deinit(&term)

	source, diff: hnoss.Code_State
	show_diff := false

	events: []hnoss.Event
	loop: for {
		f := hnoss.begin_frame(&term)
		ui := hnoss.ui(f, events)
		area := hnoss.inset(f.area, 1)
		footer := hnoss.cut_bottom(&area, 1)
		hnoss.label(ui, footer, "[dim]↑↓ jk · PgUp PgDn · g G · ←→ hl · d diff/source · q quit[/]")

		st := &diff if show_diff else &source
		hnoss.focus(ui, st)
		title := "[b]greet.odin[/] diff" if show_diff else fmt.tprintf("[b]main.odin[/] line %d/%d", st.line + 1, hnoss.code_line_count(SOURCE))
		inner := hnoss.box(ui, area, title, {focused = true})
		if show_diff {
			hnoss.code_view(ui, inner, DIFF, st, {diff = true, no_line_numbers = true})
		} else {
			hnoss.code_view(ui, inner, SOURCE, st, {language = hnoss.LANG_ODIN, scrollbar = true})
		}

		redraw := false // the view was drawn before the switch
		for ev in hnoss.unhandled(ui) {
			switch {
			case hnoss.is_char(ev, 'd'):
				show_diff = !show_diff
				redraw = true
			case hnoss.is_char(ev, 'q'), hnoss.is_key(ev, .Esc), hnoss.is_char(ev, 'c', {.Ctrl}):
				break loop
			}
		}
		hnoss.end_frame(&term)
		free_all(context.temp_allocator)
		events = hnoss.poll_events(&term, 0 if redraw else -1)
		if term.error != .None {
			break
		}
	}
}
