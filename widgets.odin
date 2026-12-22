package hnoss

import "core:time"
import "anim"
import "widgets"

Ui :: widgets.Ui
Theme :: widgets.Theme
Border :: widgets.Border
DEFAULT_THEME :: widgets.DEFAULT_THEME
LIGHT_THEME :: widgets.LIGHT_THEME
HIGH_CONTRAST_THEME :: widgets.HIGH_CONTRAST_THEME
ODLAR_YURDU_THEME :: widgets.ODLAR_YURDU_THEME
XEZER_THEME :: widgets.XEZER_THEME
Cursor :: widgets.Cursor
Cursor_Shape :: widgets.Cursor_Shape

// Starts this frame's widgets. `events` are the ones poll_events returned.
//
//	events := hnoss.poll_events(&term, 16)
//	f := hnoss.begin_frame(&term)
//	ui := hnoss.ui(f, events)
ui :: proc(f: ^Frame, events: []Event, theme := DEFAULT_THEME) -> ^Ui {
	f.ui = widgets.begin(f.buffer, events, f.memory, &f.cursor, theme)
	return f.ui
}

focus :: widgets.focus
focused :: widgets.focused
hover :: widgets.hover
hovered :: widgets.hovered
focus_order :: widgets.focus_order
unhandled :: widgets.unhandled

box :: widgets.box
key_hints :: widgets.key_hints
status_bar :: widgets.status_bar
Status_Bar :: widgets.Status_Bar
key_help :: widgets.key_help
actions :: widgets.actions
keymap_hints :: widgets.keymap_hints
Key_Hint :: widgets.Key_Hint
Box_Options :: widgets.Box_Options
label :: widgets.label
paragraph :: widgets.paragraph
Paragraph_Options :: widgets.Paragraph_Options
Scroll_State :: widgets.Scroll_State
scrollbar :: widgets.scrollbar
hscrollbar :: widgets.hscrollbar
scroll_view :: widgets.scroll_view
split_pane :: widgets.split_pane
Split_State :: widgets.Split_State
Split_Options :: widgets.Split_Options
scroll_view_end :: widgets.scroll_view_end
View_State :: widgets.View_State
log_view :: widgets.log_view
Log_State :: widgets.Log_State
Log_Options :: widgets.Log_Options
log_append :: widgets.log_append
log_appendf :: widgets.log_appendf
log_len :: widgets.log_len
log_line :: widgets.log_line
log_clear :: widgets.log_clear
log_destroy :: widgets.log_destroy

list :: widgets.list
list_virtual :: widgets.list_virtual
List_Source :: widgets.List_Source
List_State :: widgets.List_State
List_Options :: widgets.List_Options
list_query :: widgets.list_query
list_set_query :: widgets.list_set_query
table :: widgets.table
table_virtual :: widgets.table_virtual
Table_Source :: widgets.Table_Source
Table_State :: widgets.Table_State
Table_Options :: widgets.Table_Options
table_sort :: widgets.table_sort
TABLE_SCROLL_STEP :: widgets.TABLE_SCROLL_STEP
Column :: widgets.Column
tree :: widgets.tree
Tree_Item :: widgets.Tree_Item
Tree_State :: widgets.Tree_State
Tree_Options :: widgets.Tree_Options
gauge :: widgets.gauge
image :: widgets.image
image_fit :: widgets.image_fit
image_changed :: widgets.image_changed
image_destroy :: widgets.image_destroy
Image :: widgets.Image
tween :: widgets.tween
Tween :: anim.Tween
Ease :: anim.Ease
ease :: anim.ease
tween_set :: anim.tween_set
spinner :: widgets.spinner
reduce_motion :: widgets.reduce_motion
Spinner_Kind :: widgets.Spinner_Kind
Spinner_Options :: widgets.Spinner_Options
sparkline :: widgets.sparkline
bar_chart :: widgets.bar_chart
heatmap :: widgets.heatmap
Heatmap_Options :: widgets.Heatmap_Options
Bar :: widgets.Bar
Bar_Chart_Options :: widgets.Bar_Chart_Options
tabs :: widgets.tabs
stepper :: widgets.stepper
stepper_next :: widgets.stepper_next
stepper_back :: widgets.stepper_back
stepper_go :: widgets.stepper_go
Stepper_State :: widgets.Stepper_State
Stepper_Options :: widgets.Stepper_Options
input :: widgets.input
Input_State :: widgets.Input_State
Input_Options :: widgets.Input_Options
input_text :: widgets.input_text
input_set :: widgets.input_set
input_destroy :: widgets.input_destroy
input_selection :: widgets.input_selection
input_select_all :: widgets.input_select_all
input_undo :: widgets.input_undo
input_redo :: widgets.input_redo
input_clear_history :: widgets.input_clear_history
copy_to_clipboard :: widgets.copy_to_clipboard
clipboard_text :: widgets.clipboard_text
UNDO_LIMIT :: widgets.UNDO_LIMIT
text_area :: widgets.text_area
Text_Area_Options :: widgets.Text_Area_Options
code_view :: widgets.code_view
markdown_view :: widgets.markdown_view
markdown_parse :: widgets.markdown_parse
markdown_destroy :: widgets.markdown_destroy
markdown_height :: widgets.markdown_height
Markdown :: widgets.Markdown
Markdown_Options :: widgets.Markdown_Options
code_line_count :: widgets.code_line_count
Code_State :: widgets.Code_State
Code_Options :: widgets.Code_Options
Language :: widgets.Language
CODE_SCROLL_STEP :: widgets.CODE_SCROLL_STEP
graph :: widgets.graph
Canvas :: widgets.Canvas
canvas :: widgets.canvas
canvas_set :: widgets.canvas_set
canvas_unset :: widgets.canvas_unset
canvas_get :: widgets.canvas_get
canvas_line :: widgets.canvas_line
canvas_rect :: widgets.canvas_rect
canvas_circle :: widgets.canvas_circle
canvas_polygon :: widgets.canvas_polygon
canvas_draw :: widgets.canvas_draw
checkbox :: widgets.checkbox
toggle :: widgets.toggle
radio :: widgets.radio
button :: widgets.button
select :: widgets.select
slider :: widgets.slider
Slider_Options :: widgets.Slider_Options
number_input :: widgets.number_input
Number_State :: widgets.Number_State
Number_Options :: widgets.Number_Options
Select_State :: widgets.Select_State
Select_Options :: widgets.Select_Options
calendar :: widgets.calendar
date_picker :: widgets.date_picker
Calendar_State :: widgets.Calendar_State
Calendar_Options :: widgets.Calendar_Options
CALENDAR_WIDTH :: widgets.CALENDAR_WIDTH
CALENDAR_HEIGHT :: widgets.CALENDAR_HEIGHT
Date :: widgets.Date
date_string :: widgets.date_string
date_add_days :: widgets.date_add_days
date_add_months :: widgets.date_add_months
date_diff :: widgets.date_diff
date_weekday :: widgets.date_weekday
date_valid :: widgets.date_valid
local_today :: widgets.local_today
autocomplete :: widgets.autocomplete
autocomplete_destroy :: widgets.autocomplete_destroy
Autocomplete_State :: widgets.Autocomplete_State
Autocomplete_Options :: widgets.Autocomplete_Options
Autocomplete_Source :: widgets.Autocomplete_Source
diff_view :: widgets.diff_view
diff_lines :: widgets.diff_lines
diff_parse :: widgets.diff_parse
diff_stats :: widgets.diff_stats
Diff_State :: widgets.Diff_State
Diff_Options :: widgets.Diff_Options
Diff_Line :: widgets.Diff_Line
Diff_Kind :: widgets.Diff_Kind
DIFF_SCROLL_STEP :: widgets.DIFF_SCROLL_STEP
DIFF_MAX_EDITS :: widgets.DIFF_MAX_EDITS
palette :: widgets.palette
palette_open :: widgets.palette_open
palette_destroy :: widgets.palette_destroy
Palette_State :: widgets.Palette_State
Palette_Options :: widgets.Palette_Options
menu_bar :: widgets.menu_bar
context_menu :: widgets.context_menu
context_menu_open :: widgets.context_menu_open
Menu :: widgets.Menu
Menu_Item :: widgets.Menu_Item
Menu_State :: widgets.Menu_State
MENU_MAX_DEPTH :: widgets.MENU_MAX_DEPTH
file_picker :: widgets.file_picker
file_picker_open :: widgets.file_picker_open
file_picker_reload :: widgets.file_picker_reload
file_picker_selected :: widgets.file_picker_selected
file_picker_destroy :: widgets.file_picker_destroy
File_Picker_State :: widgets.File_Picker_State
File_Picker_Options :: widgets.File_Picker_Options
File_Entry :: widgets.File_Entry
File_Column :: widgets.File_Column
fuzzy_score :: widgets.fuzzy_score
FUZZY_MATCH :: widgets.FUZZY_MATCH
FUZZY_START :: widgets.FUZZY_START
FUZZY_WORD_START :: widgets.FUZZY_WORD_START
FUZZY_CONSECUTIVE :: widgets.FUZZY_CONSECUTIVE
FUZZY_GAP :: widgets.FUZZY_GAP
Form :: widgets.Form
Form_Field :: widgets.Form_Field
form_check :: widgets.form_check
form_field :: widgets.form_field
form_submit :: widgets.form_submit
form_error :: widgets.form_error
form_reset :: widgets.form_reset
form_destroy :: widgets.form_destroy
check_required :: widgets.check_required
check_length :: widgets.check_length
check_range :: widgets.check_range
check_pattern :: widgets.check_pattern
check_selected :: widgets.check_selected
check :: widgets.check
first_error :: widgets.first_error
Button_State :: widgets.Button_State
modal :: widgets.modal
tooltip :: widgets.tooltip
TOOLTIP_DELAY :: widgets.TOOLTIP_DELAY
toast :: widgets.toast
Toast_Kind :: widgets.Toast_Kind

// How long to wait for input so toasts on screen still slide and expire
// on time: `wait_ms` when there are none, otherwise at most that (-1: no
// limit of your own).
//
//	events = hnoss.poll_events(&term, hnoss.toast_timeout(&term, -1))
toast_timeout :: proc(t: ^Terminal, wait_ms: int) -> int {
	return widgets.toast_timeout(&t.widget_memory, time.tick_now(), wait_ms)
}

// How long to wait for input so that what happens by itself still gets its
// frame on time: toasts sliding and expiring, a tooltip opening, tweens. `wait_ms`
// when nothing is pending, otherwise at most that (-1: no limit of your own).
//
//	events = hnoss.poll_events(&term, hnoss.timeout(&term, -1))
timeout :: proc(t: ^Terminal, wait_ms: int) -> int {
	return widgets.timeout(&t.widget_memory, time.tick_now(), wait_ms)
}

// Like `timeout`, for a chord being typed in `km`. They combine:
//
//	events = hnoss.poll_events(&term, hnoss.keymap_timeout(&km, hnoss.timeout(&term, -1)))
keymap_timeout :: proc(km: ^Keymap, wait_ms: int) -> int {
	return widgets.keymap_timeout(km, time.tick_now(), wait_ms)
}
Graph_Options :: widgets.Graph_Options

// The built-in languages of code_view, ready for Code_Options.language.
LANG_ODIN       := &widgets.LANG_ODIN
LANG_C          := &widgets.LANG_C
LANG_GO         := &widgets.LANG_GO
LANG_PYTHON     := &widgets.LANG_PYTHON
LANG_JAVASCRIPT := &widgets.LANG_JAVASCRIPT
LANG_SHELL      := &widgets.LANG_SHELL
