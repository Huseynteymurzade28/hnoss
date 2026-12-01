// Widget example: a form with validation. A field's error shows under it
// once you leave it; Save (or Enter in the last field) shows them all and
// focuses the first invalid field. Tab moves between the fields.
//   Esc / Ctrl+C  quit
package main

import "core:fmt"
import "core:os"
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

	cities := []string{"[dim]Choose…[/]", "Bakı", "Gəncə", "Şəki", "Lənkəran", "Quba"}
	name, mail: hnoss.Input_State
	defer hnoss.input_destroy(&name)
	defer hnoss.input_destroy(&mail)
	age := hnoss.Number_State{value = 0}
	city: hnoss.Select_State
	volume := 40.0
	save: hnoss.Button_State
	form: hnoss.Form
	defer hnoss.form_destroy(&form)

	events: []hnoss.Event
	loop: for {
		f := hnoss.begin_frame(&term)
		ui := hnoss.ui(f, events)
		area := hnoss.inset(f.area, 1)
		footer := hnoss.cut_bottom(&area, 1)
		hnoss.label(ui, footer, "[dim]Tab next · Enter in Email or Save submits · Esc quit[/]")
		hnoss.focus_order(ui, {&name, &mail, &age, &city, &volume, &save})

		inner := hnoss.box(ui, {area.x, area.y, min(area.width, 44), area.height}, "[b]Sign up[/]", {focused = true})
		inner = hnoss.pad(inner, 0, 1, 0, 1)

		// A boxed text field: three rows for the box, one for its message.
		boxed :: proc(ui: ^hnoss.Ui, form: ^hnoss.Form, r: ^hnoss.Rect, title: string, state: ^hnoss.Input_State, placeholder: string) {
			row, bad := hnoss.form_field(ui, form, hnoss.cut_top(r, 4), state)
			field := hnoss.box(ui, row, title, {focused = hnoss.focused(ui, state), invalid = bad})
			hnoss.input(ui, field, state, {placeholder = placeholder})
		}
		boxed(ui, &form, &inner, "Name", &name, "Ada Lovelace")
		hnoss.form_check(ui, &form, &name, hnoss.first_error(
			hnoss.check_required(hnoss.input_text(&name), "Your name, please"),
			hnoss.check_length(hnoss.input_text(&name), 2, 40)))
		boxed(ui, &form, &inner, "Email", &mail, "ada@example.com")
		hnoss.form_check(ui, &form, &mail, hnoss.first_error(
			hnoss.check_required(hnoss.input_text(&mail)),
			hnoss.check_pattern(hnoss.input_text(&mail), `[^@ ]+@[^@ ]+\.[^@ ]+`, "Not an email address")))
		submit := mail.submitted

		// One-row fields: a label on the left, the message under the field.
		row := hnoss.cut_top(&inner, 2)
		age_row, age_bad := hnoss.form_field(ui, &form, row, &age)
		hnoss.label(ui, hnoss.cut_left(&age_row, 9), "[red]Age[/]" if age_bad else "Age")
		hnoss.number_input(ui, {age_row.x, age_row.y, min(age_row.width, 12), 1}, &age, {min = 0, max = 150})
		hnoss.form_check(ui, &form, &age, hnoss.check_range(age.value, 18, 150, "You must be 18 or older"))

		row = hnoss.cut_top(&inner, 2)
		city_row, city_bad := hnoss.form_field(ui, &form, row, &city)
		hnoss.label(ui, hnoss.cut_left(&city_row, 9), "[red]City[/]" if city_bad else "City")
		hnoss.select(ui, {city_row.x, city_row.y, min(city_row.width, 20), 1}, cities, &city, {markup = true})
		hnoss.form_check(ui, &form, &city, hnoss.check_selected(&city))

		row = hnoss.cut_top(&inner, 2)
		vol_row, vol_bad := hnoss.form_field(ui, &form, row, &volume)
		hnoss.label(ui, hnoss.cut_left(&vol_row, 9), "[red]Volume[/]" if vol_bad else "Volume")
		hnoss.slider(ui, vol_row, &volume, 0, 100, {step = 5, show_value = true, format = "%.0f%%"})
		hnoss.form_check(ui, &form, &volume, hnoss.check(volume <= 80, "Over 80% is bad for your ears"))

		hnoss.cut_top(&inner, 1)
		buttons := hnoss.cut_top(&inner, 1)
		if hnoss.button(ui, {buttons.x, buttons.y, 10, 1}, "Save", &save) { submit = true }
		if submit {
			if hnoss.form_submit(ui, &form) {
				hnoss.toast(ui, fmt.tprintf("Saved %s <%s>", hnoss.input_text(&name), hnoss.input_text(&mail)), .Success)
				hnoss.form_reset(&form)
			} else {
				_, first := hnoss.form_error(ui, &form)
				hnoss.toast(ui, first, .Error)
			}
		}

		for ev in hnoss.unhandled(ui) {
			if hnoss.is_key(ev, .Esc) || hnoss.is_char(ev, 'c', {.Ctrl}) {
				break loop
			}
		}
		hnoss.end_frame(&term)
		free_all(context.temp_allocator)
		events = hnoss.poll_events(&term, hnoss.timeout(&term, -1))
		if term.error != .None {
			break
		}
	}
}
