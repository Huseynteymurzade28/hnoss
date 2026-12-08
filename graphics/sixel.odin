package graphics

import "core:slice"
import "core:strconv"

// Sixel: an image is drawn by the terminal where the cursor is, in bands of
// six pixel rows, from a palette of (here) at most 256 colors. It is pixels
// on the screen, not cells: whatever is written over them replaces them.
// https://vt100.net/docs/vt3xx-gp/chapter14.html

// An index that draws nothing: the pixel keeps what is under it.
SIXEL_TRANSPARENT :: u16(0xffff)

// Reduces RGBA pixels to at most `max_colors` (≤ 256) colors by median cut:
// `indices` (len(pixels) long) gets each pixel's color in `palette`, or
// SIXEL_TRANSPARENT for a pixel that is mostly transparent.
quantize :: proc(pixels: [][4]u8, indices: []u16, palette: ^[dynamic][3]u8, max_colors := 256) {
	clear(palette)
	colors := clamp(max_colors, 1, 256)

	// Colors in 15 bits, with the sums of the pixels in each, so the palette
	// is the pixels' own colors when they are few.
	Bin :: struct {
		key:   u16,
		count: u32,
		sum:   [3]u32,
	}
	key :: proc(p: [4]u8) -> u16 { return u16(p.r >> 3) << 10 | u16(p.g >> 3) << 5 | u16(p.b >> 3) }
	at := make([]i32, 1 << 15, context.temp_allocator) // key -> bin + 1
	bins := make([dynamic]Bin, context.temp_allocator)
	for p in pixels {
		if p.a < 128 { continue }
		k := key(p)
		if at[k] == 0 {
			append(&bins, Bin{key = k})
			at[k] = i32(len(bins))
		}
		b := &bins[at[k] - 1]
		b.count += 1
		b.sum += {u32(p.r), u32(p.g), u32(p.b)}
	}

	// Boxes are runs of `bins`; the most populous one that holds more than
	// one color is split at its median along its widest channel.
	Box :: struct { lo, hi: int, count: u32 }
	channel :: proc(k: u16, c: int) -> int { return int(k >> uint(10 - 5 * c)) & 31 }
	boxes := make([dynamic]Box, context.temp_allocator)
	total: u32
	for b in bins { total += b.count }
	if len(bins) > 0 { append(&boxes, Box{0, len(bins), total}) }
	for len(boxes) < colors {
		pick := -1
		for b, i in boxes {
			if b.hi - b.lo > 1 && (pick < 0 || b.count > boxes[pick].count) { pick = i }
		}
		if pick < 0 { break }
		box := boxes[pick]
		run := bins[box.lo:box.hi]
		lo, hi := [3]int{31, 31, 31}, [3]int{}
		for b in run {
			for c in 0 ..< 3 {
				lo[c] = min(lo[c], channel(b.key, c))
				hi[c] = max(hi[c], channel(b.key, c))
			}
		}
		axis := 0
		for c in 1 ..< 3 {
			if hi[c] - lo[c] > hi[axis] - lo[axis] { axis = c }
		}
		switch axis {
		case 0: slice.sort_by(run, proc(a, b: Bin) -> bool { return a.key >> 10 < b.key >> 10 })
		case 1: slice.sort_by(run, proc(a, b: Bin) -> bool { return a.key >> 5 & 31 < b.key >> 5 & 31 })
		case 2: slice.sort_by(run, proc(a, b: Bin) -> bool { return a.key & 31 < b.key & 31 })
		}
		half, split := u32(0), 1
		for b, i in run[:len(run) - 1] {
			half += b.count
			split = i + 1
			if half * 2 >= box.count { break }
		}
		boxes[pick] = {box.lo, box.lo + split, half}
		append(&boxes, Box{box.lo + split, box.hi, box.count - half})
	}

	for box, i in boxes {
		sum: [3]u64
		for b in bins[box.lo:box.hi] {
			for c in 0 ..< 3 { sum[c] += u64(b.sum[c]) }
			at[b.key] = i32(i) + 1
		}
		n := u64(box.count)
		append(palette, [3]u8{u8((sum[0] + n / 2) / n), u8((sum[1] + n / 2) / n), u8((sum[2] + n / 2) / n)})
	}
	for p, i in pixels {
		indices[i] = SIXEL_TRANSPARENT if p.a < 128 else u16(at[key(p)] - 1)
	}
}

// Appends a sixel image of w × h `indices` into `palette` (see quantize),
// drawn at the cursor. Transparent pixels leave what is on the screen.
append_sixel :: proc(out: ^[dynamic]u8, indices: []u16, palette: [][3]u8, w, h: int) {
	if w <= 0 || h <= 0 { return }
	// P2 = 1: pixels that are not drawn stay as they are. Then the size.
	append(out, "\x1bP0;1;0q\"1;1;")
	append_int(out, w)
	append(out, ';')
	append_int(out, h)
	for c, i in palette {
		append(out, '#')
		append_int(out, i)
		append(out, ";2;")
		for v, k in c {
			if k > 0 { append(out, ';') }
			append_int(out, (int(v) * 100 + 127) / 255)
		}
	}

	// For each band: which colors it has, and each one's sixels across.
	bits := make([]u8, len(palette) * w, context.temp_allocator)
	used := make([dynamic]int, 0, len(palette), context.temp_allocator)
	seen := make([]bool, len(palette), context.temp_allocator)
	for top := 0; top < h; top += 6 {
		clear(&used)
		for y in top ..< min(top + 6, h) {
			for x in 0 ..< w {
				c := indices[y * w + x]
				if c == SIXEL_TRANSPARENT || int(c) >= len(palette) { continue }
				if !seen[c] {
					seen[c] = true
					append(&used, int(c))
				}
				bits[int(c) * w + x] |= 1 << uint(y - top)
			}
		}
		for c, n in used {
			if n > 0 { append(out, '$') } // back to the band's start, for the next color
			append(out, '#')
			append_int(out, c)
			row := bits[c * w:][:w]
			end := w
			for end > 0 && row[end - 1] == 0 { end -= 1 } // nothing to draw at the end
			// Runs of one sixel: "!n" and the sixel when that is shorter.
			for x := 0; x < end; {
				run := 1
				for x + run < end && row[x + run] == row[x] { run += 1 }
				ch := '?' + row[x]
				if run > 3 {
					append(out, '!')
					append_int(out, run)
					append(out, ch)
				} else {
					for _ in 0 ..< run { append(out, ch) }
				}
				x += run
			}
			slice.fill(row, 0)
			seen[c] = false
		}
		if top + 6 < h { append(out, '-') } // the next band
	}
	append(out, "\x1b\\")
}

@(private)
append_int :: proc(out: ^[dynamic]u8, v: int) {
	buf: [24]u8
	append(out, strconv.write_int(buf[:], i64(v), 10))
}
