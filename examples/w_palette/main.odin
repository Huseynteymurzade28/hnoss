// Widget example: command palette. Ctrl+P or : opens it; type to rank the
// commands, ↑↓ move, Enter or a click runs one, Esc closes it.
//   q  quit
package main

import "core:fmt"
import "core:slice"
import "core:os"
import hnoss "../.."
import "../../backend"

Command :: enum {
	Theme_Default,
	Theme_Xezer,
	Theme_Odlar,
	Theme_Light,
	Theme_High_Contrast,
	Toggle_Border,
	Counter_Add,
	Counter_Reset,
	Toast_Hello,
	Quit,
}

main :: proc() {
	context.assertion_failure_proc = backend.assertion_failure_proc

	term, err := hnoss.init(hnoss.DEFAULT_OPTIONS + {.Mouse_Capture})
	if err != .None {
		fmt.eprintfln("hnoss: init failed: %v", err)
		os.exit(1)
	}
	defer hnoss.deinit(&term)

	names := [Command]string{
		.Theme_Default       = "Theme: Default",
		.Theme_Xezer         = "Theme: Xəzər",
		.Theme_Odlar         = "Theme: Odlar Yurdu",
		.Theme_Light         = "Theme: Light",
		.Theme_High_Contrast = "Theme: High Contrast",
		.Toggle_Border       = "View: Toggle Border",
		.Counter_Add         = "Counter: Add One",
		.Counter_Reset       = "Counter: Reset",
		.Toast_Hello         = "Notifications: Say Hello",
		.Quit                = "Quit",
	}
	hints := #partial [Command]string{
		.Counter_Add = "+",
		.Quit        = "q",
	}
	pal: hnoss.Palette_State
	defer hnoss.palette_destroy(&pal)
	theme := hnoss.DEFAULT_THEME
	border := true
	counter := 0
	last := "nothing yet"

	events: []hnoss.Event
	loop: for {
		f := hnoss.begin_frame(&term)
		ui := hnoss.ui(f, events, theme)
		area := f.area
		footer := hnoss.cut_bottom(&area, 1)
		hnoss.label(ui, footer, " [dim]Ctrl+P or : commands · + add · q quit[/]")
		inner := hnoss.box(ui, area, "[b]Palette[/]", {border = nil if border else hnoss.Border.None})
		hnoss.label(ui, hnoss.inset(inner, 1), fmt.tprintf(
			"Counter: [b]%d[/]\nLast command: [b]%s[/]\n\n[dim]Try typing \"tc\", \"light\" or \"say\".[/]", counter, last))

		run: Maybe(Command)
		if i, ok := hnoss.palette(ui, slice.enumerated_array(&names), &pal, {hints = slice.enumerated_array(&hints)}); ok {
			run = Command(i)
		}
		for ev in hnoss.unhandled(ui) {
			switch {
			case hnoss.is_char(ev, 'p', {.Ctrl}), hnoss.is_char(ev, ':'):
				hnoss.palette_open(ui, &pal)
			case hnoss.is_char(ev, '+'):
				run = .Counter_Add
			case hnoss.is_char(ev, 'q'), hnoss.is_char(ev, 'c', {.Ctrl}):
				run = .Quit
			}
		}
		if c, ok := run.?; ok {
			last = names[c]
			switch c {
			case .Theme_Default:       theme = hnoss.DEFAULT_THEME
			case .Theme_Xezer:         theme = hnoss.XEZER_THEME
			case .Theme_Odlar:         theme = hnoss.ODLAR_YURDU_THEME
			case .Theme_Light:         theme = hnoss.LIGHT_THEME
			case .Theme_High_Contrast: theme = hnoss.HIGH_CONTRAST_THEME
			case .Toggle_Border:       border = !border
			case .Counter_Add:         counter += 1
			case .Counter_Reset:       counter = 0
			case .Toast_Hello:         hnoss.toast(ui, "Salam!", .Success)
			case .Quit:                break loop
			}
		}
		hnoss.end_frame(&term)
		free_all(context.temp_allocator)
		// The text above was drawn before the command ran: draw it again now.
		_, ran := run.?
		events = hnoss.poll_events(&term, 0 if ran else hnoss.timeout(&term, -1))
		if term.error != .None {
			break
		}
	}
}
