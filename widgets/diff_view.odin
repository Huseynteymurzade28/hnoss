package widgets

import "core:fmt"
import "core:strconv"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"
import "../buffer"
import "../layout"
import "../style"
import "../text"

Diff_Kind :: enum u8 {
	Same,    // in both texts
	Added,   // only in the new one
	Removed, // only in the old one
	Hunk,    // a "@@ -1,4 +1,5 @@" line of a parsed diff: where a hunk starts
	Header,  // another line of a parsed diff outside the hunks: "diff --git", "+++ b/x"
}

// One line of a diff. `text` is a slice of the texts it came from, without
// the newline (or, from diff_parse, the + - or space in front).
Diff_Line :: struct {
	kind: Diff_Kind,
	old:  int, // its number in the old text (from 1), 0 when it has none
	new:  int, // ...and in the new one
	text: string,
}

Diff_State :: struct {
	offset:   int, // first row shown
	scroll_x: int, // cells scrolled to the right
	change:   int, // 1 + the row of the change n / N went to last; 0: none yet
}

Diff_Options :: struct {
	side_by_side:    bool, // the old text on the left, the new on the right
	// Unchanged lines kept around each change: longer runs fold into one
	// "⋯ 12 unchanged lines" row. nil shows every line.
	context_lines:   Maybe(int),
	language:        ^Language, // highlights the text as code_view would, line by line
	no_line_numbers: bool,
	no_words:        bool, // don't mark the words that changed inside a changed line
	tab_width:       int,  // default 4
	scrollbar:       bool, // when the rows don't fit
}

// How far ← → scroll a diff_view.
DIFF_SCROLL_STEP :: 4

// A diff, unified (one column: - lines then + lines) or side by side (old
// on the left, new on the right, a change's lines facing each other). The
// gutter has the old and new line numbers and a + or -, in theme.diff_add
// and diff_remove; inside a changed line that faces its old version, the
// words that changed are in theme.diff_add_word / diff_remove_word. Long
// lines are cut and the view scrolls sideways.
//
// The lines come from diff_lines (two texts) or diff_parse (a unified diff,
// such as git's): work them out when the texts change, not every frame.
// While focused: ↑ ↓ (k j), PgUp PgDn, Home End (g G) scroll, ← → (h l)
// scroll sideways, n and N go to the next and previous change. A click
// focuses it; the wheel scrolls, Shift+wheel sideways.
//
//	lines := hnoss.diff_lines(old_text, new_text) // once; delete(lines) when done
//	hnoss.diff_view(ui, inner, lines, &st, {context_lines = 3, side_by_side = true})
diff_view :: proc(ui: ^Ui, area: Rect, lines: []Diff_Line, state: ^Diff_State, opts := Diff_Options{}) {
	if area.width <= 0 || area.height <= 0 {
		return
	}
	rows := diff_rows(lines, opts)
	n := len(rows)
	tab := opts.tab_width if opts.tab_width > 0 else 4

	body := area
	bar: Rect
	if opts.scrollbar && n > body.height {
		bar = layout.cut_right(&body, 1)
	}
	h := body.height
	most := 0
	longest := 0
	for l in lines {
		most = max(most, l.old, l.new)
		longest = max(longest, line_width(l.text, tab))
	}
	digits := 0 if opts.no_line_numbers else len(fmt.tprint(max(most, 1)))

	// The columns: one, or two with a rule between them. A column's gutter
	// is its numbers and the sign; the text comes after.
	Column :: struct { gutter, text: Rect }
	cols: [2]Column
	ncols := 2 if opts.side_by_side else 1
	{
		gutter_w := (digits + 1 if digits > 0 else 0) * (1 if opts.side_by_side else 2) + 2
		r := body
		halves: [2]Rect
		if opts.side_by_side {
			left_w := (r.width - 1) / 2
			halves[0] = layout.cut_left(&r, left_w)
			layout.cut_left(&r, 1)
			halves[1] = r
		} else {
			halves[0] = r
		}
		for i in 0 ..< ncols {
			hr := halves[i]
			cols[i].gutter = layout.cut_left(&hr, min(gutter_w, hr.width))
			cols[i].text = hr
		}
	}
	max_x := max(longest - cols[0].text.width + 1, 0)

	state.offset = clamp(state.offset, 0, max(n - h, 0))
	state.scroll_x = clamp(state.scroll_x, 0, max_x)

	it: Key_Iter
	for k, i in next_key(ui, state, &it) {
		used := true
		page := max(h - 1, 1)
		#partial switch k.code {
		case .Up:        state.offset -= 1
		case .Down:      state.offset += 1
		case .Page_Up:   state.offset -= page
		case .Page_Down: state.offset += page
		case .Home:      state.offset = 0
		case .End:       state.offset = n
		case .Left:      state.scroll_x -= DIFF_SCROLL_STEP
		case .Right:     state.scroll_x += DIFF_SCROLL_STEP
		case .Char:
			if k.mods != {} && k.mods != {.Shift} {
				used = false
				break
			}
			switch k.char {
			case 'k': state.offset -= 1
			case 'j': state.offset += 1
			case 'g': state.offset = 0
			case 'G': state.offset = n
			case 'h': state.scroll_x -= DIFF_SCROLL_STEP
			case 'l': state.scroll_x += DIFF_SCROLL_STEP
			case 'n': used = diff_jump(state, lines, rows, h, true)
			case 'N': used = diff_jump(state, lines, rows, h, false)
			case:     used = false
			}
		case:
			used = false
		}
		if used {
			consume(ui, i)
			state.offset = clamp(state.offset, 0, max(n - h, 0))
			state.scroll_x = clamp(state.scroll_x, 0, max_x)
		}
	}
	mit: Key_Iter
	for m, i in next_mouse(ui, nil, body, &mit) {
		#partial switch m.kind {
		case .Press:
			ui.mem.focus = state
		case .Scroll:
			sideways := m.button == .Wheel_Left || m.button == .Wheel_Right || .Shift in m.mods
			back := m.button == .Wheel_Up || m.button == .Wheel_Left
			if sideways {
				state.scroll_x = clamp(state.scroll_x + (-1 if back else 1) * DIFF_SCROLL_STEP, 0, max_x)
			} else {
				state.offset = clamp(state.offset + (-3 if back else 3), 0, max(n - h, 0))
			}
		case:
			continue
		}
		consume(ui, i)
	}

	if opts.side_by_side {
		for y in body.y ..< body.y + h {
			buffer.set_symbol(ui.buf, cols[0].text.x + cols[0].text.width, y, "│", 1, ui.theme.border)
		}
	}
	draw := Diff_Draw{ui = ui, lines = lines, opts = opts, tab = tab, digits = digits, scroll_x = state.scroll_x}
	for r in state.offset ..< min(state.offset + h, n) {
		y := body.y + r - state.offset
		row := rows[r]
		if row.fold > 0 {
			msg := fmt.tprintf("⋯ %d unchanged line%s", row.fold, "" if row.fold == 1 else "s")
			buffer.set_string(ui.buf, body.x + cols[0].gutter.width, y, msg, ui.theme.muted, max(body.width - cols[0].gutter.width, 0))
			continue
		}
		if opts.side_by_side && row.left >= 0 && (lines[row.left].kind == .Hunk || lines[row.left].kind == .Header) {
			// across both columns
			text := Rect{cols[0].text.x, y, layout.rect_right(body) - cols[0].text.x, 1}
			diff_draw_line(&draw, cols[0].gutter, text, y, row.left, 1)
		} else if opts.side_by_side {
			for side in 0 ..< 2 {
				idx := row.left if side == 0 else row.right
				if idx >= 0 {
					diff_draw_line(&draw, cols[side].gutter, cols[side].text, y, idx, side + 1)
				}
			}
		} else {
			idx := row.left if row.left >= 0 else row.right
			diff_draw_line(&draw, cols[0].gutter, cols[0].text, y, idx, 3)
		}
	}

	if bar.width > 0 {
		scrollbar(ui, {bar.x, body.y, 1, h}, n, h, &state.offset)
	}
}

// The added and removed lines of a diff.
diff_stats :: proc(lines: []Diff_Line) -> (added, removed: int) {
	for l in lines {
		#partial switch l.kind {
		case .Added:   added += 1
		case .Removed: removed += 1
		}
	}
	return
}

// The diff of two texts, line by line: the fewest lines removed and added
// that turn `old` into `new` (Myers' algorithm, after the lines both start
// and end with). The lines' text points into `old` and `new`. A final
// newline doesn't make an empty last line. Two texts with very many
// differences (thousands of changed lines among equal ones) get a quicker,
// maybe longer diff instead: past DIFF_MAX_EDITS, the lines found once in
// each text are matched first and what lies between them diffed on its own
// (as in patience diff).
diff_lines :: proc(old, new: string, allocator := context.allocator) -> []Diff_Line {
	a := split_text_lines(old)
	b := split_text_lines(new)
	ops := diff_ops(a, b)
	out := make([]Diff_Line, len(ops), allocator)
	for op, i in ops {
		switch op.kind {
		case .Same:    out[i] = {.Same, op.a + 1, op.b + 1, a[op.a]}
		case .Removed: out[i] = {.Removed, op.a + 1, 0, a[op.a]}
		case .Added:   out[i] = {.Added, 0, op.b + 1, b[op.b]}
		case .Hunk, .Header:
		}
	}
	return out
}

// How many lines removed and added diff_lines looks for the fewest of
// before it settles for a coarser diff.
DIFF_MAX_EDITS :: 2000

// Reads a unified diff (`git diff`, `diff -u`): the hunks' lines with their
// numbers from the @@ headers, the @@ lines as Hunk and the lines between
// hunks (diff --git, index, --- and +++) as Header. Lines point into
// `patch`; "\ No newline at end of file" is skipped.
diff_parse :: proc(patch: string, allocator := context.allocator) -> []Diff_Line {
	out := make([dynamic]Diff_Line, allocator)
	old_n, new_n := 0, 0
	old_left, new_left := 0, 0
	for l in split_text_lines(patch) {
		// a hunk ends after the lines its header counts, or at a line that
		// can't be one of its own (in a patch whose counts are off)
		in_hunk := (old_left > 0 || new_left > 0) && (l == "" || strings.index_byte(" +-\\", l[0]) >= 0)
		switch {
		case in_hunk && strings.has_prefix(l, "\\"):
		case in_hunk && strings.has_prefix(l, "+"):
			append(&out, Diff_Line{.Added, 0, new_n, l[1:]})
			new_n += 1
			new_left -= 1
		case in_hunk && strings.has_prefix(l, "-"):
			append(&out, Diff_Line{.Removed, old_n, 0, l[1:]})
			old_n += 1
			old_left -= 1
		case in_hunk:
			append(&out, Diff_Line{.Same, old_n, new_n, l[1:] if len(l) > 0 else l})
			old_n += 1
			new_n += 1
			old_left -= 1
			new_left -= 1
		case strings.has_prefix(l, "@@"):
			o, ol, nn, nl, ok := parse_hunk_header(l)
			if ok {
				old_n, old_left, new_n, new_left = o, ol, nn, nl
				// "-0,0": an empty side starts at 0, its first line is 1
				if old_n == 0 { old_n = 1 }
				if new_n == 0 { new_n = 1 }
			}
			append(&out, Diff_Line{kind = .Hunk, text = l})
		case strings.has_prefix(l, "\\"):
		case:
			append(&out, Diff_Line{kind = .Header, text = l})
		}
	}
	return out[:]
}

// "@@ -12,5 +12,6 @@ proc": where each side starts and how many lines it has
// (one when the count is left out).
@(private)
parse_hunk_header :: proc(l: string) -> (old, old_len, new, new_len: int, ok: bool) {
	side :: proc(s: string) -> (start, count: int, ok: bool) {
		comma := strings.index_byte(s, ',')
		if comma < 0 {
			start = strconv.parse_int(s, 10) or_return
			return start, 1, true
		}
		start = strconv.parse_int(s[:comma], 10) or_return
		count = strconv.parse_int(s[comma + 1:], 10) or_return
		return start, count, true
	}
	fields := strings.fields(l, context.temp_allocator)
	if len(fields) < 3 || fields[0] != "@@" || !strings.has_prefix(fields[1], "-") || !strings.has_prefix(fields[2], "+") {
		return
	}
	old, old_len = side(fields[1][1:]) or_return
	new, new_len = side(fields[2][1:]) or_return
	return old, old_len, new, new_len, true
}

// The lines of a text, without a final empty one after its last newline;
// "\r\n" counts as one newline (temp allocator).
@(private)
split_text_lines :: proc(s: string) -> []string {
	if s == "" {
		return nil
	}
	lines := strings.split_lines(s, context.temp_allocator)
	if len(lines) > 0 && lines[len(lines) - 1] == "" {
		lines = lines[:len(lines) - 1]
	}
	for &l in lines { l = strings.trim_suffix(l, "\r") }
	return lines
}

// One step of a diff between two lists: a[a] and b[b] are equal, or a[a]
// is removed, or b[b] added.
@(private)
Diff_Op :: struct {
	kind: Diff_Kind,
	a, b: int,
}

// The steps that turn `a` into `b`, in order (temp allocator).
@(private)
diff_ops :: proc(a, b: []string) -> []Diff_Op {
	context.allocator = context.temp_allocator
	out := make([dynamic]Diff_Op, 0, max(len(a), len(b)))
	diff_gap(a, b, 0, 0, &out)
	return out[:]
}

// Myers' O(ND) diff of a and b, appending the steps to `out` with their
// indexes offset by `da` and `db`. Each round d keeps a copy of the
// furthest reaching paths for the way back, so memory grows as d²; past
// DIFF_MAX_EDITS it hands over to `patience`.
@(private)
myers :: proc(a, b: []string, da, db: int, out: ^[dynamic]Diff_Op) {
	n, m := len(a), len(b)
	if n == 0 || m == 0 {
		for i in 0 ..< n { append(out, Diff_Op{.Removed, da + i, 0}) }
		for j in 0 ..< m { append(out, Diff_Op{.Added, 0, db + j}) }
		return
	}
	limit := min(n + m, DIFF_MAX_EDITS)
	off := limit + 1
	v := make([]int, 2 * limit + 3)
	// trace[d] is v[-d ..= d] at the start of round d.
	trace := make([dynamic][]int, 0, 64)
	found := -1
	rounds: for d in 0 ..= limit {
		snap := make([]int, 2 * d + 1)
		copy(snap, v[off - d:off + d + 1])
		append(&trace, snap)
		for k := -d; k <= d; k += 2 {
			x: int
			if k == -d || (k != d && v[off + k - 1] < v[off + k + 1]) {
				x = v[off + k + 1] // down: an addition
			} else {
				x = v[off + k - 1] + 1 // right: a removal
			}
			y := x - k
			for x < n && y < m && a[x] == b[y] {
				x += 1
				y += 1
			}
			v[off + k] = x
			if x >= n && y >= m {
				found = d
				break rounds
			}
		}
	}
	if found < 0 {
		patience(a, b, da, db, out)
		return
	}

	// Back from the end, round by round; the steps come out reversed.
	steps := make([dynamic]Diff_Op, 0, n + m)
	x, y := n, m
	for d := found; d >= 0; d -= 1 {
		snap := trace[d]
		at :: proc(snap: []int, d, k: int) -> int { return snap[k + d] }
		k := x - y
		prev_k: int
		if k == -d || (k != d && at(snap, d, k - 1) < at(snap, d, k + 1)) {
			prev_k = k + 1
		} else {
			prev_k = k - 1
		}
		prev_x := at(snap, d, prev_k) if d > 0 else 0
		prev_y := prev_x - prev_k if d > 0 else 0
		for x > prev_x && y > prev_y {
			append(&steps, Diff_Op{.Same, da + x - 1, db + y - 1})
			x -= 1
			y -= 1
		}
		if d > 0 {
			if x == prev_x {
				append(&steps, Diff_Op{.Added, 0, db + y - 1})
			} else {
				append(&steps, Diff_Op{.Removed, da + x - 1, 0})
			}
			x, y = prev_x, prev_y
		}
	}
	for i := len(steps) - 1; i >= 0; i -= 1 {
		append(out, steps[i])
	}
}

// For two lists too different for `myers`: the lines found once in each
// and in the same order in both (the longest such run) are kept as they
// are, and the gaps between them are diffed on their own. With no such
// lines, a is removed and b added.
@(private)
patience :: proc(a, b: []string, da, db: int, out: ^[dynamic]Diff_Op) {
	// Each line's count in a and in b, and where it is.
	Seen :: struct { in_a, in_b, at_a, at_b: int }
	seen := make(map[string]Seen, len(a) + len(b))
	for l, i in a {
		e := seen[l]
		e.in_a += 1
		e.at_a = i
		seen[l] = e
	}
	for l, j in b {
		e := seen[l]
		e.in_b += 1
		e.at_b = j
		seen[l] = e
	}
	// The unique pairs, in a's order, then the longest run increasing in b
	// (patience sorting).
	Pair :: struct { i, j: int }
	pairs := make([dynamic]Pair, 0, 64)
	for l in a {
		if e := seen[l]; e.in_a == 1 && e.in_b == 1 { append(&pairs, Pair{e.at_a, e.at_b}) }
	}
	tops := make([dynamic]int, 0, len(pairs)) // pile tops: indexes into pairs
	back := make([]int, len(pairs))           // the pair under each on the previous pile
	for p, k in pairs {
		lo, hi := 0, len(tops)
		for lo < hi {
			mid := (lo + hi) / 2
			if pairs[tops[mid]].j < p.j { lo = mid + 1 } else { hi = mid }
		}
		back[k] = tops[lo - 1] if lo > 0 else -1
		if lo == len(tops) { append(&tops, k) } else { tops[lo] = k }
	}
	if len(tops) == 0 {
		for i in 0 ..< len(a) { append(out, Diff_Op{.Removed, da + i, 0}) }
		for j in 0 ..< len(b) { append(out, Diff_Op{.Added, 0, db + j}) }
		return
	}
	anchors := make([]Pair, len(tops))
	for k, i := tops[len(tops) - 1], len(tops) - 1; k >= 0; k, i = back[k], i - 1 {
		anchors[i] = pairs[k]
	}
	pi, pj := 0, 0
	for p in anchors {
		diff_gap(a[pi:p.i], b[pj:p.j], da + pi, db + pj, out)
		append(out, Diff_Op{.Same, da + p.i, db + p.j})
		pi, pj = p.i + 1, p.j + 1
	}
	diff_gap(a[pi:], b[pj:], da + pi, db + pj, out)
}

// A stretch between two anchors: its common start and end, then myers.
@(private)
diff_gap :: proc(a, b: []string, da, db: int, out: ^[dynamic]Diff_Op) {
	pre := 0
	for pre < len(a) && pre < len(b) && a[pre] == b[pre] { pre += 1 }
	suf := 0
	for suf < len(a) - pre && suf < len(b) - pre && a[len(a) - 1 - suf] == b[len(b) - 1 - suf] { suf += 1 }
	for i in 0 ..< pre { append(out, Diff_Op{.Same, da + i, db + i}) }
	myers(a[pre:len(a) - suf], b[pre:len(b) - suf], da + pre, db + pre, out)
	for i in 0 ..< suf { append(out, Diff_Op{.Same, da + len(a) - suf + i, db + len(b) - suf + i}) }
}

// A row on screen: one line (unified), the lines facing each other (side
// by side), or a fold of unchanged lines.
@(private)
Diff_Row :: struct {
	left, right: int, // indexes into the lines, -1 for none
	fold:        int, // > 0: this many unchanged lines are folded here
}

// The rows to show, after folding (temp allocator).
@(private)
diff_rows :: proc(lines: []Diff_Line, opts: Diff_Options) -> []Diff_Row {
	context.allocator = context.temp_allocator
	n := len(lines)
	// Which lines are shown: all, or the changed ones and `context` around them.
	shown := make([]bool, n)
	if ctx, folding := opts.context_lines.?; folding {
		ctx = max(ctx, 0)
		last := min(int) / 2
		for l, i in lines {
			if l.kind != .Same { last = i }
			shown[i] = l.kind != .Same || i - last <= ctx
		}
		last = max(int) / 2
		for i := n - 1; i >= 0; i -= 1 {
			if lines[i].kind != .Same { last = i }
			shown[i] ||= last - i <= ctx
		}
	} else {
		for &s in shown { s = true }
	}

	rows := make([dynamic]Diff_Row, 0, n)
	for i := 0; i < n; {
		if !shown[i] {
			j := i
			for j < n && !shown[j] { j += 1 }
			append(&rows, Diff_Row{-1, -1, j - i})
			i = j
			continue
		}
		if !opts.side_by_side {
			append(&rows, Diff_Row{i, -1, 0})
			i += 1
			continue
		}
		#partial switch lines[i].kind {
		case .Removed, .Added:
			// a change: its removed lines face its added ones
			j := i
			for j < n && shown[j] && (lines[j].kind == .Removed || lines[j].kind == .Added) { j += 1 }
			removed := make([dynamic]int, 0, j - i)
			added := make([dynamic]int, 0, j - i)
			for k in i ..< j {
				if lines[k].kind == .Removed { append(&removed, k) } else { append(&added, k) }
			}
			for k in 0 ..< max(len(removed), len(added)) {
				append(&rows, Diff_Row{removed[k] if k < len(removed) else -1, added[k] if k < len(added) else -1, 0})
			}
			i = j
		case .Same:
			append(&rows, Diff_Row{i, i, 0})
			i += 1
		case:
			append(&rows, Diff_Row{i, -1, 0}) // a header across the left side
			i += 1
		}
	}
	return rows[:]
}

// n / N: scrolls to the next or previous change (a run of + and - lines),
// a couple of rows below the top. Returns false when there is none that way.
@(private)
diff_jump :: proc(state: ^Diff_State, lines: []Diff_Line, rows: []Diff_Row, h: int, forward: bool) -> bool {
	LEAD :: 2
	is_change :: proc(lines: []Diff_Line, r: Diff_Row) -> bool {
		for idx in ([2]int{r.left, r.right}) {
			if idx >= 0 && (lines[idx].kind == .Added || lines[idx].kind == .Removed) { return true }
		}
		return false
	}
	starts :: proc(lines: []Diff_Line, rows: []Diff_Row, r: int) -> bool {
		return is_change(lines, rows[r]) && (r == 0 || !is_change(lines, rows[r - 1]))
	}
	// From the last change jumped to, while it is on screen; else from the screen.
	from := state.change - 1
	if state.change == 0 || from < state.offset || from >= state.offset + h {
		from = state.offset - 1 if forward else state.offset + h
	}
	if forward {
		for r in from + 1 ..< len(rows) {
			if starts(lines, rows, r) {
				state.change = r + 1
				state.offset = r - LEAD
				return true
			}
		}
	} else {
		for r := min(from, len(rows)) - 1; r >= 0; r -= 1 {
			if starts(lines, rows, r) {
				state.change = r + 1
				state.offset = r - LEAD
				return true
			}
		}
	}
	return false
}

@(private)
Diff_Draw :: struct {
	ui:       ^Ui,
	lines:    []Diff_Line,
	opts:     Diff_Options,
	tab:      int,
	digits:   int,
	scroll_x: int,
}

// Draws lines[idx] at row y: the gutter (`numbers`: 1 the old number, 2 the
// new, 3 both) and the text.
@(private)
diff_draw_line :: proc(d: ^Diff_Draw, gutter, area: Rect, y, idx: int, numbers: int) {
	ui := d.ui
	l := d.lines[idx]
	#partial switch l.kind {
	case .Hunk, .Header:
		st := ui.theme.accent if l.kind == .Hunk else ui.theme.title
		buffer.set_string(ui.buf, gutter.x, y, l.text, st, gutter.width + area.width)
		return
	}
	line_style := ui.theme.text
	sign := " "
	word_style: Style
	#partial switch l.kind {
	case .Added:
		line_style = style.patch(line_style, ui.theme.diff_add)
		sign = "+"
		word_style = ui.theme.diff_add_word
	case .Removed:
		line_style = style.patch(line_style, ui.theme.diff_remove)
		sign = "-"
		word_style = ui.theme.diff_remove_word
	}

	// The gutter: the numbers, then the sign.
	gx := gutter.x
	if d.digits > 0 {
		for which in 1 ..= 2 {
			if numbers & which == 0 { continue }
			num := l.old if which == 1 else l.new
			if num > 0 {
				s := fmt.tprint(num)
				buffer.set_string(ui.buf, gx + d.digits - len(s), y, s, ui.theme.line_number, max(layout.rect_right(gutter) - (gx + d.digits - len(s)), 0))
			}
			gx += d.digits + 1
		}
	}
	if gx < layout.rect_right(gutter) {
		buffer.set_symbol(ui.buf, gx, y, sign, 1, line_style)
	}

	// The text: code colors, the line's color, and the changed words.
	kinds: []Token_Kind
	if d.opts.language != nil {
		kinds = make([]Token_Kind, len(l.text), context.temp_allocator)
		highlight_line(l.text, d.opts.language, false, kinds)
	}
	words: []bool
	if !d.opts.no_words && (l.kind == .Added || l.kind == .Removed) {
		if other := diff_partner(d.lines, idx); other >= 0 {
			words = changed_words(l.text, d.lines[other].text)
		}
	}
	base := line_style
	if kinds != nil && l.kind != .Same {
		base = ui.theme.text // the code's colors; the sign and the words say what changed
	}
	col := 0
	s := l.text
	for pos := 0; pos < len(s); {
		cluster, w, _ := text.next_grapheme(s[pos:])
		at := pos
		pos += len(cluster)
		if cluster == "\t" {
			w = d.tab - col % d.tab
			cluster = " "
		}
		x := col - d.scroll_x
		col += w
		if x < 0 { continue }
		if x + w > area.width { break }
		st := base
		if kinds != nil { st = token_style(ui, kinds[at], base) }
		if words != nil && words[at] { st = style.patch(st, word_style) }
		if cluster == " " && w > 1 {
			for j in 0 ..< w { buffer.set_symbol(ui.buf, area.x + x + j, y, " ", 1, st) }
		} else if w > 0 {
			buffer.set_symbol(ui.buf, area.x + x, y, cluster, w, st)
		}
	}
}

// The line a changed line faces: in a run of - and + lines, the k-th
// removed one and the k-th added one go together. -1 when it has none.
@(private)
diff_partner :: proc(lines: []Diff_Line, idx: int) -> int {
	changed :: proc(k: Diff_Kind) -> bool { return k == .Added || k == .Removed }
	start := idx
	for start > 0 && changed(lines[start - 1].kind) { start -= 1 }
	end := idx
	for end < len(lines) && changed(lines[end].kind) { end += 1 }
	kind := lines[idx].kind
	k := 0
	for i in start ..< idx {
		if lines[i].kind == kind { k += 1 }
	}
	for i in start ..< end {
		if lines[i].kind != kind {
			if k == 0 { return i }
			k -= 1
		}
	}
	return -1
}

// Which bytes of `s` are in words that `other` doesn't have in the same
// place (temp allocator): nil when the two have too little in common for
// that to help, which leaves the whole line marked by its color alone.
@(private)
changed_words :: proc(s, other: string) -> []bool {
	a := split_words(s)
	b := split_words(other)
	ops := diff_ops(a, b)
	same := 0
	for op in ops {
		if op.kind == .Same && strings.trim_space(a[op.a]) != "" { same += 1 }
	}
	words := 0
	for w in a {
		if strings.trim_space(w) != "" { words += 1 }
	}
	if same * 3 < words { // under a third in common: a different line
		return nil
	}
	// The byte where each word of `a` starts.
	starts := make([]int, len(a) + 1, context.temp_allocator)
	for w, i in a { starts[i + 1] = starts[i] + len(w) }
	out := make([]bool, len(s), context.temp_allocator)
	for op in ops {
		if op.kind != .Removed { continue } // in s, not in other
		for i in starts[op.a] ..< starts[op.a + 1] { out[i] = true }
	}
	return out
}

// Words for the in-line diff: runs of letters, digits and _, runs of
// spaces, and every other character on its own (temp allocator).
@(private)
split_words :: proc(s: string) -> []string {
	out := make([dynamic]string, 0, len(s) / 3 + 1, context.temp_allocator)
	class :: proc(r: rune) -> int {
		switch {
		case r == '_' || unicode.is_letter(r) || unicode.is_digit(r): return 1
		case r == ' ' || r == '\t':                                    return 2
		}
		return 0
	}
	for i := 0; i < len(s); {
		r, w := utf8.decode_rune_in_string(s[i:])
		c := class(r)
		j := i + w
		if c != 0 {
			for j < len(s) {
				r2, w2 := utf8.decode_rune_in_string(s[j:])
				if class(r2) != c { break }
				j += w2
			}
		}
		append(&out, s[i:j])
		i = j
	}
	return out[:]
}
