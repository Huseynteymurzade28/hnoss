// Widget example: menu_bar and context_menu. Alt+letter, F10 or a click
// opens a menu; ↑↓ move, → opens a submenu or the next menu, ← goes back,
// Enter, a letter or a click chooses, Esc closes. Right-click a city for
// its context menu, or press m for the selected one's.
//   q  quit
package main

import "core:fmt"
import "core:os"
import hnoss "../.."
import "../../backend"

Action :: enum {
	None,
	New, Open, Save, Save_As, Quit,
	Undo, Redo, Cut, Copy, Paste,
	Theme_Default, Theme_Light, Theme_Odlar_Yurdu, Theme_Xezer, Zoom_In, Zoom_Out,
	About,
	Visit, Pin, Remove,
}

main :: proc() {
	context.assertion_failure_proc = backend.assertion_failure_proc

	term, err := hnoss.init(hnoss.DEFAULT_OPTIONS + {.Mouse_Capture})
	if err != .None {
		fmt.eprintfln("hnoss: init failed: %v", err)
		os.exit(1)
	}
	defer hnoss.deinit(&term)

	id :: proc(a: Action) -> int { return int(a) }
	themes := []hnoss.Menu_Item{
		{label = "&Default", id = id(.Theme_Default)},
		{label = "&Light", id = id(.Theme_Light)},
		{label = "&Odlar Yurdu", id = id(.Theme_Odlar_Yurdu)},
		{label = "&Xəzər", id = id(.Theme_Xezer)},
	}
	file := []hnoss.Menu_Item{
		{label = "&New", id = id(.New), shortcut = "Ctrl+N"},
		{label = "&Open…", id = id(.Open), shortcut = "Ctrl+O"},
		{label = "&Save", id = id(.Save), shortcut = "Ctrl+S"},
		{label = "Save &As…", id = id(.Save_As), disabled = true},
		{separator = true},
		{label = "&Quit", id = id(.Quit), shortcut = "q"},
	}
	edit := []hnoss.Menu_Item{
		{label = "&Undo", id = id(.Undo), shortcut = "Ctrl+Z"},
		{label = "&Redo", id = id(.Redo), shortcut = "Ctrl+Y", disabled = true},
		{separator = true},
		{label = "Cu&t", id = id(.Cut), shortcut = "Ctrl+X"},
		{label = "&Copy", id = id(.Copy), shortcut = "Ctrl+C"},
		{label = "&Paste", id = id(.Paste), shortcut = "Ctrl+V"},
	}
	view := []hnoss.Menu_Item{
		{label = "&Theme", submenu = themes},
		{separator = true},
		{label = "Zoom &In", id = id(.Zoom_In), shortcut = "Ctrl++"},
		{label = "Zoom &Out", id = id(.Zoom_Out), shortcut = "Ctrl+-"},
	}
	help := []hnoss.Menu_Item{{label = "&About hnoss", id = id(.About)}}
	menus := []hnoss.Menu{{"&File", file}, {"&Edit", edit}, {"&View", view}, {"&Help", help}}
	city_menu := []hnoss.Menu_Item{
		{label = "&Visit", id = id(.Visit), shortcut = "Enter"},
		{label = "&Pin", id = id(.Pin)},
		{separator = true},
		{label = "&Remove", id = id(.Remove), shortcut = "Del"},
	}

	cities := []string{"Bakı", "Gəncə", "Sumqayıt", "Mingəçevir", "Şəki", "Lənkəran", "Quba", "Qəbələ", "Şamaxı", "Naxçıvan"}
	theme := hnoss.DEFAULT_THEME
	bar, ctx: hnoss.Menu_State
	list: hnoss.List_State
	last_buf: [64]u8
	last := "nothing yet"
	redraw := false
	events: []hnoss.Event
	loop: for {
		f := hnoss.begin_frame(&term)
		ui := hnoss.ui(f, events, theme)
		area := f.area
		chosen := Action.None

		if i, ok := hnoss.menu_bar(ui, hnoss.cut_top(&area, 1), menus, &bar); ok { chosen = Action(i) }
		footer := hnoss.cut_bottom(&area, 1)
		hnoss.label(ui, footer, "[dim] Alt+F/E/V/H or F10 menus · right-click or m on a city · q quit[/]")

		inner := hnoss.box(ui, hnoss.inset(area, 1), "[b]Cities[/]", {focused = true})
		status := hnoss.cut_bottom(&inner, 1)
		hnoss.focus(ui, &list)
		hnoss.list(ui, inner, cities, &list)
		// The list selects the row a right press is on and leaves the press to
		// the context menu, drawn after it. m opens it on the selected row.
		for ev in hnoss.unhandled(ui) {
			if hnoss.is_char(ev, 'm') {
				hnoss.context_menu_open(&ctx, inner.x + 4, inner.y + list.selected - list.offset + 1)
			}
		}
		if i, ok := hnoss.context_menu(ui, inner, city_menu, &ctx); ok { chosen = Action(i) }

		// A choice is made while drawing: draw once more right away to show it.
		redraw = chosen != .None
		#partial switch chosen {
		case .None:
		case .Quit:
			break loop
		case .Theme_Default:     theme = hnoss.DEFAULT_THEME
		case .Theme_Light:       theme = hnoss.LIGHT_THEME
		case .Theme_Odlar_Yurdu: theme = hnoss.ODLAR_YURDU_THEME
		case .Theme_Xezer:       theme = hnoss.XEZER_THEME
		case .Visit, .Pin, .Remove:
			last = fmt.bprintf(last_buf[:], "%v %s", chosen, cities[list.selected])
		case:
			last = fmt.bprintf(last_buf[:], "%v", chosen)
		}
		hnoss.label(ui, status, fmt.tprintf("[dim]last:[/] [b]%s[/]", last))

		for ev in hnoss.unhandled(ui) {
			if hnoss.is_char(ev, 'q') || hnoss.is_char(ev, 'c', {.Ctrl}) {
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
