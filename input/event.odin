package input

Event :: union {
	Key,
	Mouse,
	Paste,
	Resize,
	Focus,
}

Key_Code :: enum u8 {
	None,
	Char, // see Key.char
	Enter,
	Tab,
	Back_Tab, // Shift+Tab
	Backspace,
	Esc,
	Up, Down, Left, Right,
	Home, End,
	Page_Up, Page_Down,
	Insert, Delete,
	F1, F2, F3, F4, F5, F6, F7, F8, F9, F10, F11, F12,
}

// Bit positions match xterm's modifier encoding (param - 1), see decode_modifiers.
Key_Modifier :: enum u8 {
	Shift,
	Alt,
	Ctrl,
	Super,
}
Key_Modifiers :: bit_set[Key_Modifier; u8]

// Press unless the app asked for Option.Key_Release_Events and the terminal
// speaks the kitty keyboard protocol; then held keys repeat and letting go
// of one is reported too.
Key_Kind :: enum u8 {
	Press,
	Repeat,
	Release,
}

// For printable keys code is .Char and char holds the rune exactly as typed
// ('A' for Shift+a; Shift is not added for it). Ctrl+letter is reported as
// the lowercase letter with .Ctrl.
Key :: struct {
	code: Key_Code,
	char: rune,
	mods: Key_Modifiers,
	kind: Key_Kind,
}

Mouse_Kind :: enum u8 {
	Press,
	Release,
	Drag,   // motion with a button held
	Move,   // motion with no button (needs any-motion tracking)
	Scroll,
}

Mouse_Button :: enum u8 {
	None,
	Left,
	Middle,
	Right,
	Wheel_Up,
	Wheel_Down,
	Wheel_Left,
	Wheel_Right,
}

// x, y are 0-based cell coordinates.
Mouse :: struct {
	kind:   Mouse_Kind,
	button: Mouse_Button,
	x, y:   int,
	mods:   Key_Modifiers,
	// On a Press and its Release: 1 for a single click, 2 for a double,
	// 3 for a triple (then back to 1). 0 on every other kind. Counted by
	// a Click_Tracker; the parser alone always leaves it 0.
	clicks: u8,
}

// Text from a bracketed paste, delivered as one event instead of a stream
// of keys. Allocated with the allocator given to the parser call.
Paste :: struct {
	text: string,
}

Resize :: struct {
	cols, rows: int,
}

// The terminal window gained or lost focus (needs Option.Focus_Events).
Focus :: struct {
	gained: bool,
}

// Convenience for the most common check: `if input.is_char(ev, 'q') {...}`.
// A repeat counts as a press; a release does not (see is_release).
is_char :: proc(ev: Event, r: rune, mods: Key_Modifiers = {}) -> bool {
	k, ok := ev.(Key)
	return ok && k.kind != .Release && k.code == .Char && k.char == r && k.mods == mods
}

is_key :: proc(ev: Event, code: Key_Code, mods: Key_Modifiers = {}) -> bool {
	k, ok := ev.(Key)
	return ok && k.kind != .Release && k.code == code && k.mods == mods
}

// A key was let go (needs Option.Key_Release_Events). Widgets ignore
// releases, so they always reach `unhandled`.
//
//	if k, ok := hnoss.is_release(ev); ok && k.char == ' ' { stop_jump() }
is_release :: proc(ev: Event) -> (Key, bool) {
	k, ok := ev.(Key)
	return k, ok && k.kind == .Release
}

// `if input.is_focus(ev, false) { pause() }`: the window lost focus.
is_focus :: proc(ev: Event, gained: bool) -> bool {
	f, ok := ev.(Focus)
	return ok && f.gained == gained
}
