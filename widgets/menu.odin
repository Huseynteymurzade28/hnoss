package widgets

import "core:strings"
import "core:unicode"
import "core:unicode/utf8"
import "../buffer"
import "../input"
import "../layout"
import "../pen"
import "../style"
import "../text"

// How many menus can be open at once: the first and its submenus.
MENU_MAX_DEPTH :: 8

// One row of a menu.
Menu_Item :: struct {
	// "&" marks the mnemonic: the letter that picks the item while its menu
	// is open, drawn underlined ("&Open", "Save &As…"; "&&" is a plain &).
	// Without one it is the first letter.
	label:     string,
	id:        int,         // what menu_bar and context_menu return when it is chosen
	shortcut:  string,      // shown on the right ("Ctrl+S"); only shown, bind it yourself
	disabled:  bool,        // drawn muted; can't be highlighted or chosen
	separator: bool,        // a rule between groups instead of an item
	submenu:   []Menu_Item, // opens beside it instead of being chosen
}

// A title in a menu bar and the items it opens. The title has a mnemonic
// like an item's: Alt with that letter opens it.
Menu :: struct {
	title: string,
	items: []Menu_Item,
}

Menu_State :: struct {
	open:      bool,
	menu:      int, // menu_bar: the open menu
	x, y:      int, // context_menu: where it opens
	level:     int, // how many submenus are open past the first menu
	highlight: [MENU_MAX_DEPTH]int, // the item under the cursor in each open menu (-1: none)
}

// What `end` draws for an open menu and its submenus.
@(private)
Menu_Overlay :: struct {
	root:   []Menu_Item,
	state:  Menu_State,
	popups: [MENU_MAX_DEPTH]Rect,
}

// The menu bar's part in the input of an open menu: its titles.
@(private)
Menu_Bar_Info :: struct {
	menus:  []Menu,
	titles: []Rect,
}

// A row of menu titles across `area` (usually the top row of the frame).
// Alt with a title's mnemonic, F10 (the first menu) or a click opens one as
// a dropdown under its title, over every other widget. While open it takes
// all input: ↑ ↓ Home End move, → opens a submenu or goes to the next menu,
// ← closes a submenu or goes to the previous one, Enter, Space, a letter
// (an item's mnemonic) or a click choose, Esc closes a submenu or the menu,
// and a click outside closes it. The pointer moves the highlight, opens
// submenus and, on another title, that menu. Returns the id of the item
// chosen this frame.
//
//	menus := []hnoss.Menu{
//		{"&File", {{label = "&Open", id = OPEN, shortcut = "Ctrl+O"}, {separator = true}, {label = "&Quit", id = QUIT}}},
//		{"&Edit", {{label = "&Undo", id = UNDO, disabled = !can_undo}}},
//	}
//	bar: hnoss.Menu_State
//	...
//	if id, ok := hnoss.menu_bar(ui, hnoss.cut_top(&area, 1), menus, &bar); ok { run(id) }
//
// Draw it before the widgets under it: it handles Alt+letter whether
// anything has focus or not, before they see the keys.
menu_bar :: proc(ui: ^Ui, area: Rect, menus: []Menu, state: ^Menu_State) -> (id: int, chosen: bool) {
	titles := make([]Rect, len(menus), context.temp_allocator)
	x := area.x
	for m, i in menus {
		w := min(text.width(menu_label(m.title).text) + 2, layout.rect_right(area) - x)
		titles[i] = {x, area.y, max(w, 0), min(area.height, 1)}
		x += max(w, 0)
	}
	if len(menus) == 0 || area.width <= 0 || area.height <= 0 {
		state.open = false
		return
	}
	state.menu = clamp(state.menu, 0, len(menus) - 1)
	bar := Menu_Bar_Info{menus, titles}

	if state.open && ui.popup == &state.open {
		ui.popup = nil
		id, chosen = menu_input(ui, state, bar, ui.popup_events)
	} else if !state.open {
		for ev, i in ui.events {
			if ui.handled[i] || released(ev) { continue }
			#partial switch e in ev {
			case input.Key:
				switch {
				case e.code == .F10 && e.mods == {}:
					menu_open_bar(state, bar, 0, true)
				case e.code == .Char && e.mods == {.Alt}:
					t := menu_title_for(menus, e.char)
					if t < 0 { continue }
					menu_open_bar(state, bar, t, true)
				case:
					continue
				}
			case input.Mouse:
				if e.kind != .Press || e.button != .Left || !layout.rect_contains(ui.buf.clip, e.x, e.y) { continue }
				t := menu_title_at(titles, e.x, e.y)
				if t < 0 { continue }
				menu_open_bar(state, bar, t, false)
			case:
				continue
			}
			consume(ui, i)
			break
		}
	}

	// The bar, with the open title in selected and the one under the pointer in hover.
	buffer.fill(ui.buf, area, ui.theme.status_bar)
	hot := -1
	if px, py, on := hover(ui, state, area); on {
		hot = menu_title_at(titles, px, py)
	}
	for m, i in menus {
		st := ui.theme.status_bar
		switch {
		case state.open && i == state.menu: st = style.patch(st, ui.theme.selected)
		case i == hot:                      st = style.patch(st, ui.theme.hover)
		}
		buffer.fill(ui.buf, titles[i], st)
		r := titles[i]
		layout.cut_left(&r, 1)
		draw_menu_label(ui, r, m.title, st)
	}

	if state.open {
		root := menus[state.menu].items
		menu_fix(root, state)
		ui.mem.popup = &state.open
		ui.overlay = Menu_Overlay{root, state^, menu_layout(ui.area, root, state, titles[state.menu], true)}
	}
	return
}

// A menu that opens where the right mouse button is pressed in `area`, over
// every other widget, shifted to stay on the screen. Its keys and mouse are
// those of an open menu_bar menu, without the titles: ← and Esc close a
// submenu, Esc the menu. Returns the id of the item chosen this frame.
//
//	if id, ok := hnoss.context_menu(ui, files_area, file_items, &ctx); ok { run(id, ctx.x, ctx.y) }
//
// state.x and state.y keep where it opened, to tell what it was opened on.
// Draw it after the widgets in `area`, so the ones that use the right
// button get it first. context_menu_open opens it from the keyboard.
context_menu :: proc(ui: ^Ui, area: Rect, items: []Menu_Item, state: ^Menu_State) -> (id: int, chosen: bool) {
	if len(items) == 0 {
		state.open = false
		return
	}
	if state.open && ui.popup == &state.open {
		ui.popup = nil
		id, chosen = menu_input(ui, state, {}, ui.popup_events, items)
	} else if !state.open {
		it: Key_Iter
		for m, i in next_mouse(ui, nil, area, &it) {
			if m.kind == .Press && m.button == .Right {
				context_menu_open(state, m.x, m.y)
				consume(ui, i)
				break
			}
		}
	}
	if state.open {
		menu_fix(items, state)
		ui.mem.popup = &state.open
		ui.overlay = Menu_Overlay{items, state^, menu_layout(ui.area, items, state, {state.x, state.y, 1, 1}, false)}
	}
	return
}

// Opens a context menu at x, y (a cell of the frame), with nothing
// highlighted: for the Menu key, Shift+F10, or a menu of the focused row.
context_menu_open :: proc(state: ^Menu_State, x, y: int) {
	state.open = true
	state.x, state.y = x, y
	state.level = 0
	state.highlight = -1
}

// One frame of input for an open menu. It takes every event; once the menu
// closes, the rest of the frame's events are dropped with it. `items` is a
// context menu's; a menu bar's come from bar.menus.
@(private)
menu_input :: proc(ui: ^Ui, state: ^Menu_State, bar: Menu_Bar_Info, events: []input.Event, context_items: []Menu_Item = nil) -> (id: int, chosen: bool) {
	is_bar := bar.menus != nil
	root := context_items
	if is_bar { root = bar.menus[state.menu].items }
	menu_fix(root, state)

	// Chooses `i` in the deepest menu, or opens its submenu.
	activate :: proc(state: ^Menu_State, items: []Menu_Item, i: int, keyboard: bool) -> (id: int, chosen: bool) {
		if i < 0 || i >= len(items) || !menu_selectable(items[i]) { return }
		state.highlight[state.level] = i
		if len(items[i].submenu) > 0 {
			if state.level + 1 < MENU_MAX_DEPTH {
				state.level += 1
				state.highlight[state.level] = menu_step(items[i].submenu, -1, 1) if keyboard else -1
			}
			return
		}
		state.open = false
		return items[i].id, true
	}

	for ev in events {
		if released(ev) { continue }
		anchor := Rect{state.x, state.y, 1, 1}
		if is_bar { anchor = bar.titles[state.menu] }
		popups := menu_layout(ui.area, root, state, anchor, is_bar)
		items := menu_items_at(root, state, state.level)
		h := &state.highlight[state.level]

		#partial switch e in ev {
		case input.Key:
			#partial switch e.code {
			case .Up:    h^ = menu_step(items, h^, -1)
			case .Down:  h^ = menu_step(items, h^, 1)
			case .Home:  h^ = menu_step(items, -1, 1)
			case .End:   h^ = menu_step(items, len(items), -1)
			case .Enter: id, chosen = activate(state, items, h^, true)
			case .Esc:
				if state.level > 0 { state.level -= 1 } else { state.open = false }
			case .F10:
				if is_bar { state.open = false }
			case .Right:
				if h^ >= 0 && h^ < len(items) && menu_selectable(items[h^]) && len(items[h^].submenu) > 0 {
					activate(state, items, h^, true)
				} else if is_bar {
					root = menu_open_bar(state, bar, (state.menu + 1) % len(bar.menus), true)
				}
			case .Left:
				if state.level > 0 {
					state.level -= 1
				} else if is_bar {
					root = menu_open_bar(state, bar, (state.menu + len(bar.menus) - 1) % len(bar.menus), true)
				}
			case .Char:
				switch {
				case e.char == ' ' && e.mods == {}:
					id, chosen = activate(state, items, h^, true)
				case e.mods == {.Alt} && is_bar:
					if t := menu_title_for(bar.menus, e.char); t >= 0 {
						root = menu_open_bar(state, bar, t, true)
					}
				case e.mods <= {.Shift}:
					id, chosen = activate(state, items, menu_item_for(items, e.char), true)
				}
			}
		case input.Mouse:
			// The deepest menu under the pointer, and the row in it (-1: its border).
			level, row := -1, -1
			for d := state.level; d >= 0; d -= 1 {
				p := popups[d]
				if layout.rect_contains(p, e.x, e.y) {
					level = d
					on_border := e.x == p.x || e.x == layout.rect_right(p) - 1 || e.y == p.y || e.y == layout.rect_bottom(p) - 1
					if r := e.y - p.y - 1; !on_border && r < len(menu_items_at(root, state, d)) { row = r }
					break
				}
			}
			title := menu_title_at(bar.titles, e.x, e.y) if is_bar else -1
			#partial switch e.kind {
			case .Move, .Drag:
				switch {
				case level >= 0 && row >= 0:
					at := menu_items_at(root, state, level)
					state.level = level
					if !menu_selectable(at[row]) {
						state.highlight[level] = -1
					} else {
						state.highlight[level] = row
						if len(at[row].submenu) > 0 { activate(state, at, row, false) }
					}
				case level < 0 && title >= 0 && title != state.menu:
					root = menu_open_bar(state, bar, title, false)
				}
			case .Press:
				switch {
				case level >= 0:
					if row >= 0 && (e.button == .Left || e.button == .Right) {
						state.level = level
						id, chosen = activate(state, menu_items_at(root, state, level), row, false)
					}
				case title >= 0 && e.button == .Left:
					if title == state.menu {
						state.open = false
					} else {
						root = menu_open_bar(state, bar, title, false)
					}
				case:
					state.open = false // a click anywhere else
				}
			}
		}
		if chosen || !state.open {
			return
		}
		menu_fix(root, state)
	}
	return
}

// Opens menu `t` of a menu bar with its first item highlighted (from the
// keyboard) or none (the mouse). Returns its items.
@(private)
menu_open_bar :: proc(state: ^Menu_State, bar: Menu_Bar_Info, t: int, keyboard: bool) -> []Menu_Item {
	items := bar.menus[t].items
	state.open = true
	state.menu = t
	state.level = 0
	state.highlight = -1
	if keyboard { state.highlight[0] = menu_step(items, -1, 1) }
	return items
}

// Keeps the state within the items: highlights in range, and each open
// submenu belonging to an item that has one.
@(private)
menu_fix :: proc(root: []Menu_Item, state: ^Menu_State) {
	state.level = clamp(state.level, 0, MENU_MAX_DEPTH - 1)
	items := root
	for d in 0 ..= state.level {
		h := &state.highlight[d]
		if h^ < -1 || h^ >= len(items) || (h^ >= 0 && !menu_selectable(items[h^])) { h^ = -1 }
		if d == state.level { break }
		if h^ < 0 || len(items[h^].submenu) == 0 {
			state.level = d
			break
		}
		items = items[h^].submenu
	}
}

// The items of the menu open at `level` (0: the first).
@(private)
menu_items_at :: proc(root: []Menu_Item, state: ^Menu_State, level: int) -> []Menu_Item {
	items := root
	for d in 0 ..< level {
		h := state.highlight[d]
		if h < 0 || h >= len(items) { return nil }
		items = items[h].submenu
	}
	return items
}

@(private)
menu_selectable :: proc(it: Menu_Item) -> bool {
	return !it.separator && !it.disabled
}

// The next item from `from` in direction `dir` (±1) that can be
// highlighted, wrapping around; `from` when there is none. From -1 down
// (or len(items) up) it is the first (or last) one.
@(private)
menu_step :: proc(items: []Menu_Item, from, dir: int) -> int {
	n := len(items)
	i := from
	for _ in 0 ..< n {
		i = (i + dir + n) % n
		if menu_selectable(items[i]) { return i }
	}
	return clamp(from, -1, n - 1)
}

// The first item that can be chosen whose mnemonic is `r` (any case), or -1.
@(private)
menu_item_for :: proc(items: []Menu_Item, r: rune) -> int {
	for it, i in items {
		if menu_selectable(it) && menu_label(it.label).key == unicode.to_lower(r) { return i }
	}
	return -1
}

@(private)
menu_title_for :: proc(menus: []Menu, r: rune) -> int {
	for m, i in menus {
		if menu_label(m.title).key == unicode.to_lower(r) { return i }
	}
	return -1
}

@(private)
menu_title_at :: proc(titles: []Rect, x, y: int) -> int {
	for r, i in titles {
		if layout.rect_contains(r, x, y) { return i }
	}
	return -1
}

// A label without its & marks, and where its mnemonic is in that text.
@(private)
Menu_Label :: struct {
	text:     string,
	at, size: int,  // byte range of the mnemonic in `text` (size 0: none)
	key:      rune, // the mnemonic, lowercased (0: none)
}

@(private)
menu_label :: proc(label: string) -> (l: Menu_Label) {
	if strings.index_byte(label, '&') < 0 {
		r, size := utf8.decode_rune_in_string(label)
		if size > 0 && (unicode.is_letter(r) || unicode.is_digit(r)) {
			return {label, 0, size, unicode.to_lower(r)}
		}
		return {text = label}
	}
	sb := strings.builder_make(context.temp_allocator)
	for i := 0; i < len(label); {
		if label[i] == '&' && i + 1 < len(label) {
			i += 1
			if label[i] == '&' {
				strings.write_byte(&sb, '&')
				i += 1
			} else if l.size == 0 {
				r, size := utf8.decode_rune_in_string(label[i:])
				l.at, l.size, l.key = len(sb.buf), size, unicode.to_lower(r)
			}
			continue
		}
		strings.write_byte(&sb, label[i])
		i += 1
	}
	l.text = strings.to_string(sb)
	return
}

// Writes a label in `area` with its mnemonic underlined.
@(private)
draw_menu_label :: proc(ui: ^Ui, area: Rect, label: string, base: Style) {
	l := menu_label(label)
	p := pen.begin(ui.buf, area, .Ellipsis, base = base)
	if l.size > 0 {
		pen.write(&p, l.text[:l.at])
		pen.write(&p, l.text[l.at:][:l.size], {add = {.Underlined}})
		pen.write(&p, l.text[l.at + l.size:])
	} else {
		pen.write(&p, l.text)
	}
	pen.finish(&p)
}

// The size of a menu with its border: room for the widest label and
// shortcut, and a column for the submenu arrows if there are any.
@(private)
menu_size :: proc(items: []Menu_Item) -> (w, h: int) {
	label, shortcut, arrows := 0, 0, false
	for it in items {
		if it.separator { continue }
		label = max(label, text.width(menu_label(it.label).text))
		shortcut = max(shortcut, text.width(it.shortcut))
		arrows ||= len(it.submenu) > 0
	}
	w = label + 2 // a space on each side
	if shortcut > 0 { w += shortcut + 2 }
	if arrows { w += 2 }
	return w + 2, len(items) + 2
}

// Where each open menu goes. The first opens under `anchor` (a menu bar
// title; above it when there is more room there) or, for a context menu,
// at its top left corner, shifted to stay on the screen. Each submenu opens
// to the right of its parent, level with the item that opened it, or to the
// left when there is no room on the right. All are cut to the screen.
@(private)
menu_layout :: proc(screen: Rect, root: []Menu_Item, state: ^Menu_State, anchor: Rect, under: bool) -> (popups: [MENU_MAX_DEPTH]Rect) {
	items := root
	for d in 0 ..= state.level {
		w, h := menu_size(items)
		w, h = min(w, screen.width), min(h, screen.height)
		r: Rect
		switch {
		case d > 0:
			parent := popups[d - 1]
			x := layout.rect_right(parent)
			if x + w > layout.rect_right(screen) { x = parent.x - w }
			y := parent.y + state.highlight[d - 1]
			r = {clamp(x, screen.x, layout.rect_right(screen) - w), clamp(y, screen.y, layout.rect_bottom(screen) - h), w, h}
		case under:
			r = place_popup(screen, anchor, w, h)
		case:
			r = {clamp(anchor.x, screen.x, layout.rect_right(screen) - w), clamp(anchor.y, screen.y, layout.rect_bottom(screen) - h), w, h}
		}
		popups[d] = r
		if d < state.level {
			items = items[state.highlight[d]].submenu
		}
	}
	return
}

@(private)
draw_menu_overlay :: proc(ui: ^Ui, o: Menu_Overlay) {
	o := o
	tee_left, tee_right := "├", "┤"
	#partial switch ui.theme.border_kind {
	case .Double: tee_left, tee_right = "╟", "╢"
	case .Thick:  tee_left, tee_right = "┠", "┨"
	case .None:   tee_left, tee_right = "─", "─"
	}
	for d in 0 ..= o.state.level {
		items := menu_items_at(o.root, &o.state, d)
		area := o.popups[d]
		blank(ui.buf, area)
		rows := box(ui, area, "", {focused = true, fill = ui.theme.modal})
		arrows := false
		for it in items { arrows ||= len(it.submenu) > 0 }

		for it, i in items[:min(len(items), rows.height)] {
			y := rows.y + i
			if it.separator {
				left := area.x if ui.theme.border_kind != .None else rows.x
				right := layout.rect_right(area) - 1 if ui.theme.border_kind != .None else layout.rect_right(rows) - 1
				for x in left ..= right {
					buffer.set_symbol(ui.buf, x, y, tee_left if x == left else tee_right if x == right else "─", 1, ui.theme.border_focused)
				}
				continue
			}
			row := Rect{rows.x, y, rows.width, 1}
			base := ui.theme.text
			switch {
			case it.disabled:
				base = style.patch(base, ui.theme.muted)
			case i == o.state.highlight[d]:
				// The way to an open submenu is unfocused; the deepest menu's item is selected.
				st := ui.theme.selected if d == o.state.level else ui.theme.selected_unfocused
				buffer.fill(ui.buf, row, st)
				base = style.patch(base, st)
			}
			layout.cut_left(&row, 1)
			layout.cut_right(&row, 1)
			if arrows {
				arrow := layout.cut_right(&row, 2)
				if len(it.submenu) > 0 {
					buffer.set_symbol(ui.buf, arrow.x + 1, y, "▸", 1, base)
				}
			}
			if it.shortcut != "" {
				sw := min(text.width(it.shortcut), max(row.width - 2, 0))
				right := layout.cut_right(&row, sw)
				p := pen.begin(ui.buf, right, .Ellipsis, .Right, base = base if i == o.state.highlight[d] else style.patch(base, ui.theme.muted))
				pen.write(&p, it.shortcut)
				pen.finish(&p)
			}
			draw_menu_label(ui, row, it.label, base)
		}
	}
}
