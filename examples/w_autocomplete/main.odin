// Widget example: autocomplete. Tab moves between the fields. Typing opens
// the suggestions for the word under the cursor, the highlighted one shown
// dim after it; ↑↓ move, Tab or Enter take it, Esc closes, ↓ opens it on
// an empty word. The second field completes paths from this directory.
//   Ctrl+C  quit
package main

import "core:fmt"
import "core:os"
import "core:slice"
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

	commands := []string{
		"add", "branch", "checkout", "cherry-pick", "clone", "commit", "diff", "fetch",
		"init", "log", "merge", "pull", "push", "rebase", "reset", "restore", "show",
		"stash", "status", "switch", "tag",
	}
	cmd, path: hnoss.Autocomplete_State
	defer hnoss.autocomplete_destroy(&cmd)
	defer hnoss.autocomplete_destroy(&path)
	ran := strings.builder_make()
	defer strings.builder_destroy(&ran)
	strings.write_string(&ran, "nothing yet")

	events: []hnoss.Event
	loop: for {
		f := hnoss.begin_frame(&term)
		ui := hnoss.ui(f, events)
		area := hnoss.inset(f.area, 1)
		footer := hnoss.cut_bottom(&area, 1)
		hnoss.label(ui, footer, "[dim]Tab next · type to complete · ↑↓ move · Tab/Enter take · Esc close · Ctrl+C quit[/]")
		hnoss.focus_order(ui, {&cmd, &path})

		inner := hnoss.box(ui, area, "[b]Autocomplete[/]", {focused = true})
		field :: proc(ui: ^hnoss.Ui, r: ^hnoss.Rect, name: string) -> hnoss.Rect {
			row := hnoss.cut_top(r, 2)
			hnoss.label(ui, hnoss.cut_left(&row, 9), name)
			return {row.x, row.y, min(row.width, 40), 1}
		}
		hnoss.autocomplete(ui, field(ui, &inner, "git"), commands, &cmd, {separators = " ", placeholder = "a command: try ch, st, re"})
		if cmd.input.submitted {
			strings.builder_reset(&ran)
			fmt.sbprintf(&ran, "git %s", hnoss.input_text(&cmd.input))
			hnoss.input_set(&cmd.input, "")
		}
		hnoss.autocomplete(ui, field(ui, &inner, "path"), nil, &path, {
			separators  = "/",
			placeholder = "a path under here: try ex/w_",
			source      = list_dir,
			max_rows    = 6,
		})
		hnoss.label(ui, hnoss.cut_top(&inner, 2), fmt.tprintf("[dim]Ran:[/] [b]%s[/]", strings.to_string(ran)))

		for ev in hnoss.unhandled(ui) {
			if hnoss.is_char(ev, 'c', {.Ctrl}) {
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

// The entries of the directory typed so far (`before`, "" for this one),
// sorted, directories with a slash so taking one goes on into it.
list_dir :: proc(_: rawptr, before, _: string) -> []string {
	infos, err := os.read_all_directory_by_path(before if before != "" else ".", context.temp_allocator)
	if err != nil {
		return nil
	}
	out := make([dynamic]string, 0, len(infos), context.temp_allocator)
	for fi in infos {
		append(&out, fmt.tprintf("%s/", fi.name) if fi.type == .Directory else fi.name)
	}
	slice.sort(out[:])
	return out[:]
}
