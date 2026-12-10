// Inline mode: a progress display in a few lines below the shell prompt,
// with a log printed above it. The last frame stays when it ends.
//   q / Esc / Ctrl+C  stop early
package main

import "core:fmt"
import "core:os"
import "core:time"
import hnoss "../.."

PACKAGES := [?]string{"anim", "backend", "buffer", "graphics", "input", "layout", "pen", "style", "text", "widgets"}
PER_PACKAGE :: 700 * time.Millisecond

main :: proc() {
	context.assertion_failure_proc = hnoss.assertion_failure_proc

	term, err := hnoss.init(inline_height = 4)
	if err != .None {
		fmt.eprintfln("hnoss: init failed: %v", err)
		os.exit(1)
	}
	defer hnoss.deinit(&term)

	start := time.tick_now()
	done := 0
	events: []hnoss.Event
	for {
		elapsed := time.tick_since(start)
		for done < len(PACKAGES) && elapsed >= PER_PACKAGE * time.Duration(done + 1) {
			hnoss.print_above(&term, fmt.tprintf("[green]✓[/] compiled [b]%s[/]", PACKAGES[done]))
			done += 1
		}
		ratio := min(f64(elapsed) / f64(PER_PACKAGE * len(PACKAGES)), 1)

		f := hnoss.begin_frame(&term)
		ui := hnoss.ui(f, events)
		inner := hnoss.box(ui, f.area, "Building")
		rows := hnoss.split(inner, .Vertical, [?]hnoss.Size{1, 1})
		if done < len(PACKAGES) {
			hnoss.spinner(ui, rows[0], elapsed, fmt.tprintf("[b]%s[/] [dim](%d/%d)  q stop[/]", PACKAGES[done], done + 1, len(PACKAGES)))
		} else {
			hnoss.label(ui, rows[0], "[green]✓[/] all done")
		}
		hnoss.gauge(ui, rows[1], ratio)

		stop := done == len(PACKAGES)
		for ev in hnoss.unhandled(ui) {
			if hnoss.is_char(ev, 'q') || hnoss.is_key(ev, .Esc) || hnoss.is_char(ev, 'c', {.Ctrl}) {
				stop = true
			}
		}
		hnoss.end_frame(&term)
		if stop || term.error != .None {
			break
		}
		free_all(context.temp_allocator)
		events = hnoss.poll_events(&term, 50)
	}
}
