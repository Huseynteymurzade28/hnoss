// A small todo app, built step by step in docs/tutorial.html. The state of
// the code after each step is in step1 to step4; this is step 5.
//   Space / Enter  done    a  add    d  delete    t  theme    Tab  move focus    q  quit
package main

import "core:fmt"
import "core:os"
import "core:strings"
import hnoss "../.."

Todo :: struct {
	text: string,
	done: bool,
}

THEMES := [?]hnoss.Theme {
	hnoss.DEFAULT_THEME,
	hnoss.ODLAR_YURDU_THEME,
	hnoss.XEZER_THEME,
	hnoss.LIGHT_THEME,
}

main :: proc() {
	context.assertion_failure_proc = hnoss.assertion_failure_proc

	term, err := hnoss.init(hnoss.DEFAULT_OPTIONS + {.Mouse_Capture})
	if err != .None {
		fmt.eprintfln("todo: %v", err)
		os.exit(1)
	}
	defer hnoss.deinit(&term)

	todos: [dynamic]Todo
	defer {
		for todo in todos { delete(todo.text) }
		delete(todos)
	}
	add(&todos, "Read the hnoss guide")
	add(&todos, "Write a todo app")
	add(&todos, "Water the plants")

	list: hnoss.List_State
	entry: hnoss.Input_State
	defer hnoss.input_destroy(&entry)

	confirm := false
	cancel, ok: hnoss.Button_State

	theme := 0

	events: []hnoss.Event
	loop: for {
		f := hnoss.begin_frame(&term)
		ui := hnoss.ui(f, events, THEMES[theme])

		if !confirm {
			hnoss.focus_order(ui, {&list, &entry})
		}

		area := f.area
		hnoss.key_hints(ui, hnoss.cut_bottom(&area, 1), {
			{"Space", "done"}, {"a", "add"}, {"d", "delete"},
			{"t", "theme"}, {"Tab", "focus"}, {"q", "quit"},
		})

		field := hnoss.box(ui, hnoss.cut_bottom(&area, 3), "New", {focused = hnoss.focused(ui, &entry)})
		hnoss.input(ui, field, &entry, {placeholder = "What needs doing?"})
		if entry.submitted && add(&todos, hnoss.input_text(&entry)) {
			hnoss.input_set(&entry, "")
			list.selected = len(todos) - 1
			list.offset = len(todos) // scroll to the end; list keeps it in range
		}

		inner := hnoss.box(ui, area, "[b]Todo[/]", {focused = hnoss.focused(ui, &list)})
		done := 0
		for todo in todos {
			if todo.done { done += 1 }
		}
		ratio := f64(done) / f64(max(len(todos), 1))
		hnoss.gauge(ui, hnoss.cut_top(&inner, 1), ratio, fmt.tprintf("%d of %d done", done, len(todos)))

		rows := make([]string, len(todos), context.temp_allocator)
		for todo, i in todos {
			rows[i] = row(todo)
		}
		hnoss.list(ui, inner, rows, &list, {markup = true, scrollbar = true})
		if list.activated {
			toggle(todos[:], list.selected)
		}

		if confirm {
			dialog := hnoss.modal(ui, hnoss.center(f.area, 40, 5), &confirm, "[b]Delete?[/]")
			hnoss.focus_order(ui, {&cancel, &ok})
			text := escape(todos[list.selected].text)
			hnoss.label(ui, hnoss.cut_top(&dialog, 2), text, align = .Center, wrap = .Ellipsis)
			cols := hnoss.split(dialog, .Horizontal, [?]hnoss.Size{hnoss.fill(), hnoss.fill()}, gap = 2)
			if hnoss.button(ui, cols[0], "Cancel", &cancel) {
				confirm = false
			}
			if hnoss.button(ui, cols[1], "[red]Delete[/]", &ok) {
				remove(&todos, list.selected)
				confirm = false
			}
		}

		for ev in hnoss.unhandled(ui) {
			switch {
			case hnoss.is_char(ev, 'c', {.Ctrl}):
				break loop
			case confirm:
				// the dialog is open: no other shortcuts
			case hnoss.is_char(ev, 'q'):
				break loop
			case hnoss.is_char(ev, ' '):
				toggle(todos[:], list.selected)
			case hnoss.is_char(ev, 'd'):
				confirm = list.selected < len(todos)
			case hnoss.is_char(ev, 'a'):
				hnoss.focus(ui, &entry)
			case hnoss.is_key(ev, .Esc):
				hnoss.focus(ui, &list)
			case hnoss.is_char(ev, 't'):
				theme = (theme + 1) % len(THEMES)
			}
		}

		hnoss.end_frame(&term)
		free_all(context.temp_allocator)
		// After input, draw once more to show what it changed, then sleep.
		events = hnoss.poll_events(&term, 0 if len(events) > 0 else -1)
		if term.error != .None {
			break
		}
	}
}

// Adds a todo with its own copy of `text`, unless that is blank.
add :: proc(todos: ^[dynamic]Todo, text: string) -> bool {
	trimmed := strings.trim_space(text)
	if trimmed == "" {
		return false
	}
	append(todos, Todo{text = strings.clone(trimmed)})
	return true
}

remove :: proc(todos: ^[dynamic]Todo, i: int) {
	delete(todos[i].text)
	ordered_remove(todos, i)
}

toggle :: proc(todos: []Todo, i: int) {
	if i < len(todos) {
		todos[i].done = !todos[i].done
	}
}

// A todo as markup for the list.
row :: proc(todo: Todo) -> string {
	if todo.done {
		return fmt.tprintf("[green]✓[/] [dim s]%s[/]", escape(todo.text))
	}
	return fmt.tprintf("○ %s", escape(todo.text))
}

// Text that shows as it is in markup: "[[" is a literal "[".
escape :: proc(text: string) -> string {
	escaped, _ := strings.replace_all(text, "[", "[[", context.temp_allocator)
	return escaped
}
