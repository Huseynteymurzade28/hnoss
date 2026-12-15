package backend

import "base:intrinsics"
import "base:runtime"

Option :: enum u8 {
	// Switch to the alternate screen (xterm `?1049`), so the user's shell
	// scrollback is left untouched and comes back on exit.
	Alt_Screen,
	Hide_Cursor,
	// Restore the terminal and re-raise on SIGINT/SIGTERM/SIGHUP/SIGQUIT and
	// on fatal signals (SIGSEGV, SIGBUS, SIGFPE, SIGILL, SIGTRAP, SIGABRT).
	// On SIGTSTP restore it and stop; on SIGCONT put it back and redraw.
	// Any handlers you installed before `init` are put back by `deinit`.
	Signal_Handlers,
	// Pasted text arrives wrapped in markers (xterm ?2004) and becomes one
	// Paste event instead of a burst of key presses.
	Bracketed_Paste,
	// Report mouse clicks, drags, motion and wheel (xterm ?1000/?1002/?1003
	// with SGR encoding ?1006). Off by default: while it is on, the
	// terminal's own click-to-select stops working (Shift+drag usually
	// still selects).
	Mouse_Capture,
	// Ask for the kitty keyboard protocol ("disambiguate escape codes"):
	// Esc, Ctrl+I vs Tab, Ctrl+H vs Backspace, Shift+Enter, Ctrl+Backspace
	// ... become distinguishable, and Esc needs no timeout. Terminals that
	// don't implement it ignore the request.
	// https://sw.kovidgoyal.net/kitty/keyboard-protocol/
	Kitty_Keyboard,
	// With Kitty_Keyboard: also report key repeats and releases
	// (Key.kind), for games and anything that reacts to keys being held.
	// Asks for every key as an escape code (flags 1|2|4|8|16), which the
	// parser turns back into the same Key events, text included. Widgets
	// ignore releases; they reach `unhandled`. Off by default; terminals
	// without the protocol only ever send presses.
	Key_Release_Events,
	// Report when the terminal window gains or loses focus (xterm ?1004)
	// as Focus events. Off by default.
	Focus_Events,
	// Ctrl+Z suspends the program like in a shell (see hnoss.suspend):
	// the terminal is restored, the process stops, and `fg` brings it back
	// with a full redraw. poll_events then swallows the key. Leave it out if
	// the app wants Ctrl+Z for itself (e.g. undo). A `kill -TSTP` from
	// outside is handled with Signal_Handlers either way.
	Ctrl_Z_Suspends,
	// At init, ask the terminal what it supports (XTVERSION, DECRQM,
	// DECRQSS, DA1; see input.CAPS_QUERY) instead of only guessing from
	// the environment. The answers land in Terminal.caps.
	Query_Caps,
	// Draw in a few lines below the shell prompt instead of on the whole
	// screen. hnoss.init sets it (and drops Alt_Screen) when given an
	// inline_height.
	Inline,
	// Inline mode: erase the area on exit instead of leaving the last
	// frame on screen. Off by default.
	Inline_Clear,
}
Options :: bit_set[Option; u16]

DEFAULT_OPTIONS :: Options{.Alt_Screen, .Hide_Cursor, .Signal_Handlers, .Bracketed_Paste, .Kitty_Keyboard, .Ctrl_Z_Suspends, .Query_Caps}

Error :: enum u8 {
	None,
	Already_Active, // only one Backend may own the terminal at a time
	Not_A_Terminal, // no controlling terminal, or /dev/tty is not a tty
	Termios_Failed,
	Signal_Failed,
	Pipe_Failed,
	Size_Failed,
	Write_Failed,
	Read_Failed,
	Hangup, // the terminal went away (e.g. the emulator window was closed)
	Out_Of_Memory,
}

Size :: struct {
	cols, rows: int,
	width, height: int, // in pixels; 0 if the terminal doesn't say
}

Read_Result :: struct {
	n:       int,  // bytes written into the caller's buffer
	resized: bool, // the terminal size changed since the previous read
}

// Escape sequences. References:
//   https://invisible-island.net/xterm/ctlseqs/ctlseqs.html
//   https://vt100.net/docs/vt510-rm/
ENTER_ALT_SCREEN :: "\x1b[?1049h" // save cursor, switch to alt buffer, clear it
LEAVE_ALT_SCREEN :: "\x1b[?1049l" // back to the main buffer, restore cursor
HIDE_CURSOR      :: "\x1b[?25l"
SHOW_CURSOR      :: "\x1b[?25h"
RESET_SGR        :: "\x1b[0m"
CLEAR_SCREEN     :: "\x1b[2J"
CLEAR_BELOW      :: "\x1b[J" // from the cursor to the end of the screen
CURSOR_HOME      :: "\x1b[H"
// CAN (0x18) aborts any escape sequence the terminal is in the middle of
// parsing. The restore hook can fire while a frame is half written, so it
// sends CAN first to make sure the sequences after it are read cleanly.
CANCEL_SEQUENCE  :: "\x18"
ENABLE_BRACKETED_PASTE  :: "\x1b[?2004h"
DISABLE_BRACKETED_PASTE :: "\x1b[?2004l"
// 1000 press/release, 1002 drag, 1003 any motion, 1006 SGR coordinates
// (no 223-column limit, distinguishes which button was released).
// Push flags 1 (disambiguate) onto the keyboard-mode stack, then query the
// current flags; a supporting terminal answers CSI ? flags u. The stack is
// per screen, so push after entering the alt screen and pop before leaving.
ENABLE_KITTY_KEYBOARD  :: "\x1b[>1u\x1b[?u"
// Flags 31: disambiguate (1), event types (2), alternate keys (4), all keys
// as escape codes (8) and the text they produce (16).
ENABLE_KITTY_KEY_EVENTS :: "\x1b[>31u\x1b[?u"
DISABLE_KITTY_KEYBOARD :: "\x1b[<u"
ENABLE_FOCUS_EVENTS  :: "\x1b[?1004h"
DISABLE_FOCUS_EVENTS :: "\x1b[?1004l"
// DECSCUSR 0: the cursor shape the user configured.
RESET_CURSOR_SHAPE :: "\x1b[0 q"
// XTWINOPS 22/23: save the window title on the terminal's title stack at
// init and put it back on exit, so set_title doesn't outlive the app.
PUSH_TITLE :: "\x1b[22;0t"
POP_TITLE  :: "\x1b[23;0t"
ENABLE_MOUSE  :: "\x1b[?1000h\x1b[?1002h\x1b[?1003h\x1b[?1006h"
DISABLE_MOUSE :: "\x1b[?1006l\x1b[?1003l\x1b[?1002l\x1b[?1000l"

// Mode 2027: the terminal measures whole grapheme clusters.
// https://github.com/contour-terminal/terminal-unicode-core
ENABLE_GRAPHEME_CLUSTERS  :: "\x1b[?2027h"
DISABLE_GRAPHEME_CLUSTERS :: "\x1b[?2027l"

// Turns mode 2027 on (with the next flush). restore_terminal turns it off
// again, so only call it if it was off.
enable_grapheme_clusters :: proc(b: ^Backend) {
	write(b, ENABLE_GRAPHEME_CLUSTERS)
	intrinsics.atomic_store(&g_state.clusters, true)
}

// Tells restore_terminal which screen rows (0-based) the inline area covers,
// so that the cursor ends up after it, or at its start with Inline_Clear.
set_inline_rows :: proc "contextless" (b: ^Backend, top, bottom: int) {
	row := top if .Inline_Clear in b.opts else -bottom - 1
	intrinsics.atomic_store(&g_state.inline_row, row)
	intrinsics.atomic_store(&g_state.inline_set, true)
}

// What restore_terminal writes last in inline mode: leaves the cursor at
// the start of a line where the shell can go on. `row` is the area's top if
// it is to be erased, or -(bottom + 1) if it stays. Async-signal-safe.
@(private)
inline_exit :: proc "contextless" (buf: ^[32]u8, row: int) -> []u8 {
	n := copy(buf[:], "\x1b[")
	num := row + 1 if row >= 0 else -row // CUP is 1-based
	digits: [20]u8
	d := len(digits)
	for {
		d -= 1
		digits[d] = u8('0' + num % 10)
		num /= 10
		if num == 0 { break }
	}
	n += copy(buf[n:], digits[d:])
	n += copy(buf[n:], "H")
	if row < 0 {
		n += copy(buf[n:], "\r\n")
	}
	n += copy(buf[n:], CLEAR_BELOW)
	return buf[:n]
}

// Install with `context.assertion_failure_proc = backend.assertion_failure_proc`.
// It restores the terminal *before* the panic message is printed, so the
// message ends up on the main screen instead of vanishing with the alt screen.
assertion_failure_proc :: proc(prefix, message: string, loc: runtime.Source_Code_Location) -> ! {
	restore_terminal()
	runtime.default_assertion_failure_proc(prefix, message, loc)
}

// Safety net for a `main` that returns without calling `deinit`.
// (`os.exit` skips @(fini) procs; use `deinit` before it.)
@(fini, private = "file")
restore_at_exit :: proc "contextless" () {
	restore_terminal()
}
