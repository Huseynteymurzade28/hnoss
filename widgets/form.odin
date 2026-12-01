package widgets

import "core:fmt"
import "core:strings"
import "core:text/regex"
import "../buffer"
import "../layout"
import "../text"

// Validation for a group of fields. A field's check is plain code that
// returns an error message, or "" when the value is fine. `form_field`
// lays the field out before it is drawn, keeping the row under it for the
// message; `form_check` checks the value once the widget has taken this
// frame's input, and shows the message there once the user has left the
// field, or tried to submit.
//
//	form: hnoss.Form
//	defer hnoss.form_destroy(&form)
//	...
//	row, bad := hnoss.form_field(ui, &form, rows[0], &name)
//	inner := hnoss.box(ui, row, "Name", {focused = hnoss.focused(ui, &name), invalid = bad})
//	hnoss.input(ui, inner, &name)
//	hnoss.form_check(ui, &form, &name, hnoss.check_required(hnoss.input_text(&name)))
//	...
//	if hnoss.button(ui, r, "Save") && hnoss.form_submit(ui, &form) { save() }
Form :: struct {
	tried:  bool,               // form_submit was called: every error shows
	fields: [dynamic]Form_Field, // every field seen, in the order first seen
	next:   int,                // order of the next field this frame
	frame:  u64,                // the frame `next` counts in
}

Form_Field :: struct {
	id:      rawptr,
	visited: bool,   // it has had focus
	touched: bool,   // ...and lost it again: its error shows
	failed:  bool,   // its last check failed
	error:   string, // that check's message (in the temp allocator of its frame)
	frame:   u64,    // the frame it was last laid out or checked in
	order:   int,    // its place in that frame
	message: Rect,   // the row form_field kept for the message (height 0: none)
	shown:   bool,   // form_field reported it invalid this frame
}

// Lays out the field `id` (its state pointer) before drawing it: the last
// row of `area` is kept for its message, the rest is returned. `invalid`:
// its last check failed and the message shows, so draw it as invalid.
form_field :: proc(ui: ^Ui, form: ^Form, area: Rect, id: rawptr) -> (field: Rect, invalid: bool) {
	f := form_entry(ui, form, id)
	field = area
	f.message = {}
	if area.height >= 2 {
		f.message = layout.cut_bottom(&field, 1)
	}
	f.shown = form_shows(form, f)
	return field, f.shown
}

// Records the check of the field `id` after its widget took this frame's
// input: `error` is the message, "" when the value is fine. Draws the
// message in the row form_field kept, in theme.error, if it shows (the
// field was focused and left, or form_submit was called).
form_check :: proc(ui: ^Ui, form: ^Form, id: rawptr, error: string) {
	f := form_entry(ui, form, id)
	f.failed = error != ""
	f.error = error
	shows := form_shows(form, f)
	if shows && f.message.height > 0 {
		buffer.set_string(ui.buf, f.message.x, f.message.y, error, ui.theme.error, f.message.width)
	}
	// The field was drawn by what was known before the edit: another frame
	// shows it as it is now.
	if shows != f.shown {
		ui.mem.animating = true
	}
}

// Tries to submit: from now on every field's error shows. Returns true when
// every field checked this frame or the last one is valid; otherwise
// focuses the first invalid field (in the order they are laid out) and
// returns false.
form_submit :: proc(ui: ^Ui, form: ^Form) -> bool {
	form.tried = true
	first: ^Form_Field
	for &f in form.fields {
		if !f.failed || f.frame + 1 < ui.mem.frame { continue }
		if first == nil || f.frame > first.frame || (f.frame == first.frame && f.order < first.order) {
			first = &f
		}
	}
	if first == nil {
		return true
	}
	ui.mem.focus = first.id
	ui.mem.animating = true // the errors show from the next frame
	return false
}

// The first error of the latest checks, or "" when the form is valid.
form_error :: proc(ui: ^Ui, form: ^Form) -> (id: rawptr, error: string) {
	best: ^Form_Field
	for &f in form.fields {
		if !f.failed || f.frame + 1 < ui.mem.frame { continue }
		if best == nil || f.frame > best.frame || (f.frame == best.frame && f.order < best.order) {
			best = &f
		}
	}
	if best == nil { return nil, "" }
	return best.id, best.error
}

// Hides every error again, as before the first visit (e.g. after saving).
form_reset :: proc(form: ^Form) {
	form.tried = false
	for &f in form.fields {
		f.visited, f.touched = false, false
	}
}

form_destroy :: proc(form: ^Form) {
	delete(form.fields)
	form^ = {}
}

// The field's entry, added the first time it is seen; tracks its focus.
@(private)
form_entry :: proc(ui: ^Ui, form: ^Form, id: rawptr) -> ^Form_Field {
	if form.frame != ui.mem.frame {
		form.frame = ui.mem.frame
		form.next = 0
	}
	f: ^Form_Field
	for &e in form.fields {
		if e.id == id { f = &e }
	}
	if f == nil {
		append(&form.fields, Form_Field{id = id})
		f = &form.fields[len(form.fields) - 1]
	}
	if f.frame != ui.mem.frame {
		f.frame = ui.mem.frame
		f.order = form.next
		form.next += 1
	}
	if focused(ui, id) {
		f.visited = true
	} else if f.visited {
		f.touched = true
	}
	return f
}

@(private)
form_shows :: proc(form: ^Form, f: ^Form_Field) -> bool {
	return f.failed && (form.tried || f.touched)
}

// Checks. Each returns "" when the value is fine, else the message (default
// ones are in the temp allocator). A custom check is any code that does
// the same; `check` turns a condition into one, `first_error` chains them.

// Fails when `s` is empty or only spaces.
check_required :: proc(s: string, message := "Required") -> string {
	return "" if strings.trim_space(s) != "" else message
}

// Fails unless `s` has between `min_len` and `max_len` characters
// (graphemes); max_len <= 0 means no upper limit.
check_length :: proc(s: string, min_len: int, max_len := 0, message := "") -> string {
	n := 0
	for rest := s; len(rest) > 0; n += 1 {
		_, _, rest = text.next_grapheme(rest)
	}
	if n >= min_len && (max_len <= 0 || n <= max_len) {
		return ""
	}
	if message != "" { return message }
	switch {
	case max_len <= 0:        return fmt.tprintf("At least %d characters", min_len)
	case min_len <= 0:        return fmt.tprintf("At most %d characters", max_len)
	case min_len == max_len:  return fmt.tprintf("Exactly %d characters", min_len)
	}
	return fmt.tprintf("%d to %d characters", min_len, max_len)
}

// Fails unless lo <= v <= hi (for a slider, a number_input, a parsed field).
check_range :: proc(v, lo, hi: f64, message := "") -> string {
	if v >= lo && v <= hi { return "" }
	return message if message != "" else fmt.tprintf("Between %v and %v", lo, hi)
}

// Fails unless the whole of `s` matches the regular expression `pattern`
// (core:text/regex). An empty `s` passes: pair it with check_required if
// the field must be filled. A pattern that does not compile fails with a
// message saying so.
check_pattern :: proc(s, pattern: string, message := "Invalid format") -> string {
	if s == "" { return "" }
	anchored := fmt.tprintf("^(?:%s)$", pattern)
	re, err := regex.create(anchored, {.Unicode, .No_Capture}, context.temp_allocator, context.temp_allocator)
	if err != nil {
		return fmt.tprintf("Bad pattern %q: %v", pattern, err)
	}
	_, ok := regex.match_and_allocate_capture(re, s, context.temp_allocator, context.temp_allocator)
	return "" if ok else message
}

// Fails while a select is on its `placeholder` item (e.g. a first item
// "Choose…"); pass -1 when every item is a real choice.
check_selected :: proc(state: ^Select_State, placeholder := 0, message := "Choose one") -> string {
	return message if state.selected == placeholder else ""
}

// "" when `ok`, else `message`: `check(age >= 18, "Too young")`.
check :: proc(ok: bool, message: string) -> string {
	return "" if ok else message
}

// The first message that is not "": run several checks on one field.
//
//	hnoss.first_error(hnoss.check_required(s), hnoss.check_length(s, 3, 20))
first_error :: proc(errors: ..string) -> string {
	for e in errors {
		if e != "" { return e }
	}
	return ""
}
