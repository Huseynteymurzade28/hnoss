// Tutorial, step 1: an empty frame loop. See docs/tutorial.html.
package main

import "core:fmt"
import "core:os"
import hnoss "../../.."

main :: proc() {
	context.assertion_failure_proc = hnoss.assertion_failure_proc

	term, err := hnoss.init(hnoss.DEFAULT_OPTIONS + {.Mouse_Capture})
	if err != .None {
		fmt.eprintfln("todo: %v", err)
		os.exit(1)
	}
	defer hnoss.deinit(&term)

	events: []hnoss.Event
	loop: for {
		f := hnoss.begin_frame(&term)
		ui := hnoss.ui(f, events)

		hnoss.box(ui, f.area, "[b]Todo[/]")

		for ev in hnoss.unhandled(ui) {
			switch {
			case hnoss.is_char(ev, 'q'), hnoss.is_char(ev, 'c', {.Ctrl}):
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
