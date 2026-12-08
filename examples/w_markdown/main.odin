// Widget example: markdown_view. Shows the file given on the command line,
// or a built-in sample. ↑↓ PgUp PgDn Home End or the wheel scroll.
//   w  a readable width (72) / the full width
//   q  quit
package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import hnoss "../.."
import "../../backend"

SAMPLE :: #load("sample.md", string)

main :: proc() {
	context.assertion_failure_proc = backend.assertion_failure_proc

	src, title := SAMPLE, "sample.md"
	if len(os.args) > 1 {
		data, err := os.read_entire_file(os.args[1], context.allocator)
		if err != nil {
			fmt.eprintfln("w_markdown: %s: %v", os.args[1], err)
			os.exit(1)
		}
		src, title = string(data), filepath.base(os.args[1])
	}
	doc: hnoss.Markdown
	hnoss.markdown_parse(&doc, src)
	defer hnoss.markdown_destroy(&doc)

	term, err := hnoss.init(hnoss.DEFAULT_OPTIONS + {.Mouse_Capture})
	if err != .None {
		fmt.eprintfln("hnoss: init failed: %v", err)
		os.exit(1)
	}
	defer hnoss.deinit(&term)

	scroll: hnoss.Scroll_State
	narrow := true
	events: []hnoss.Event
	loop: for {
		f := hnoss.begin_frame(&term)
		ui := hnoss.ui(f, events)
		hnoss.focus(ui, &scroll)
		area := hnoss.inset(f.area, 1)
		footer := hnoss.cut_bottom(&area, 1)
		inner := hnoss.box(ui, area, fmt.tprintf("[b]%s[/]", title), {focused = true})
		hnoss.cut_left(&inner, 1)
		lines := hnoss.markdown_view(ui, inner, &doc, &scroll, {scrollbar = true, max_width = 72 if narrow else 0})
		hnoss.label(ui, footer, fmt.tprintf("[dim]↑↓ PgUp PgDn Home End scroll · w width · q quit · line %d of %d[/]", scroll.offset + 1, lines))

		for ev in hnoss.unhandled(ui) {
			switch {
			case hnoss.is_char(ev, 'q') || hnoss.is_char(ev, 'c', {.Ctrl}): break loop
			case hnoss.is_char(ev, 'w'):                                    narrow = !narrow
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
