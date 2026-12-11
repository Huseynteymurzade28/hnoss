// Tutorial, step 2: a list of todos. See docs/tutorial.html.
package main

import "core:fmt"
import "core:os"
import hnoss "../../.."

Todo :: struct {
	text: string,
	done: bool,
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
	defer delete(todos)
	append(&todos, Todo{"Read the hnoss guide", true})
	append(&todos, Todo{"Write a todo app", false})
	append(&todos, Todo{"Water the plants", false})

	list: hnoss.List_State

	events: []hnoss.Event
	loop: for {
		f := hnoss.begin_frame(&term)
		ui := hnoss.ui(f, events)

		inner := hnoss.box(ui, f.area, "[b]Todo[/]", {focused = true})
		rows := make([]string, len(todos), context.temp_allocator)
		for todo, i in todos {
			rows[i] = row(todo)
		}
		hnoss.focus(ui, &list)
		hnoss.list(ui, inner, rows, &list, {markup = true, scrollbar = true})
		if list.activated {
			toggle(todos[:], list.selected)
		}

		for ev in hnoss.unhandled(ui) {
			switch {
			case hnoss.is_char(ev, 'q'), hnoss.is_char(ev, 'c', {.Ctrl}):
				break loop
			case hnoss.is_char(ev, ' '):
				toggle(todos[:], list.selected)
			case hnoss.is_char(ev, 'd'):
				if list.selected < len(todos) {
					ordered_remove(&todos, list.selected)
				}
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

toggle :: proc(todos: []Todo, i: int) {
	if i < len(todos) {
		todos[i].done = !todos[i].done
	}
}

// A todo as markup for the list.
row :: proc(todo: Todo) -> string {
	if todo.done {
		return fmt.tprintf("[green]✓[/] [dim s]%s[/]", todo.text)
	}
	return fmt.tprintf("○ %s", todo.text)
}
