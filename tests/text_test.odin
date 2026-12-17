package tests

import "core:testing"
import "../text"

@(test)
text_rune_width :: proc(t: ^testing.T) {
	testing.expect_value(t, text.rune_width('a'), 1)
	testing.expect_value(t, text.rune_width('\t'), 0)
	testing.expect_value(t, text.rune_width(0x7f), 0)
	testing.expect_value(t, text.rune_width('é'), 1)
	testing.expect_value(t, text.rune_width('世'), 2)
	testing.expect_value(t, text.rune_width('한'), 2)
	testing.expect_value(t, text.rune_width('Ａ'), 2) // fullwidth A
	testing.expect_value(t, text.rune_width('🎉'), 2)
	testing.expect_value(t, text.rune_width(0x0301), 0) // combining acute
	testing.expect_value(t, text.rune_width(0x200b), 0) // zero width space
	testing.expect_value(t, text.rune_width(0x00ad), 1) // soft hyphen is drawn
	testing.expect_value(t, text.rune_width('─'), 1)
	testing.expect_value(t, text.rune_width('❤'), 1)   // text presentation by default
}

@(private = "file")
expect_cluster :: proc(t: ^testing.T, s, want: string, want_w: int, loc := #caller_location) {
	c, w, _ := text.next_grapheme(s)
	testing.expectf(t, c == want && w == want_w, "next_grapheme(%q) = %q w%d, want %q w%d", s, c, w, want, want_w, loc = loc)
}

@(test)
text_graphemes :: proc(t: ^testing.T) {
	expect_cluster(t, "ab", "a", 1)
	expect_cluster(t, "éx", "é", 1)
	expect_cluster(t, "\r\nx", "\r\n", 0)
	expect_cluster(t, "👍🏽!", "👍🏽", 2)                          // skin tone
	expect_cluster(t, "👩‍💻 hi", "👩‍💻", 2)          // ZWJ sequence
	expect_cluster(t, "👨‍👩‍👧‍👦.", "👨‍👩‍👧‍👦", 2)
	expect_cluster(t, "🇦🇿🇹🇷", "🇦🇿", 2)                          // flag = RI pair
	expect_cluster(t, "🇹🇷🇦🇿", "🇹🇷", 2)
	expect_cluster(t, "❤️", "❤️", 2)                    // VS16 widens
	expect_cluster(t, "각x", "각", 2) // Hangul jamo L V T
	expect_cluster(t, "\u1112\u1161\u11abx", "\u1112\u1161\u11ab", 2)
	expect_cluster(t, "\u1112\ud7b0x", "\u1112\ud7b0", 2)  // extended medial
	expect_cluster(t, "1\ufe0f\u20e3x", "1\ufe0f\u20e3", 2) // keycap
	expect_cluster(t, "⌚\ufe0ex", "⌚\ufe0e", 2)            // VS15 doesn't narrow
	expect_cluster(t, "a\ufe0fx", "a\ufe0f", 1)             // VS16 only widens emoji
	expect_cluster(t, "a\u0301\ufe0fx", "a\u0301\ufe0f", 1)
	expect_cluster(t, "👩\u200dx", "👩\u200d", 2)           // ZWJ only joins emoji
	expect_cluster(t, "ه\u200dم", "ه\u200d", 1)
	expect_cluster(t, "❤\ufe0f\u200d🔥x", "❤\ufe0f\u200d🔥", 2)
	// DEL and C1 controls never join the glyph before them (#103).
	expect_cluster(t, "a\u009b2J", "a", 1)
	expect_cluster(t, "a\x7f", "a", 1)
	expect_cluster(t, "a\u0085b", "a", 1)
	expect_cluster(t, "\u009b2J", "\u009b", 0)
	expect_cluster(t, "\u009d\u0301", "\u009d", 0)
	expect_cluster(t, "\u00a0\u0301", "\u00a0\u0301", 1) // NBSP is no control
	testing.expect_value(t, text.width("a\u009b2J\x7f"), 3)
}

@(test)
text_unsettled_widths :: proc(t: ^testing.T) {
	check :: proc(t: ^testing.T, s: string, sum: int, legacy, clustering: bool, loc := #caller_location) {
		n, u := text.is_unsettled(s)
		testing.expectf(t, u == legacy && (!u || n == sum), "%q: %v %d", s, u, n, loc = loc)
		_, u = text.is_unsettled(s, true)
		testing.expectf(t, u == clustering, "%q clustering: %v", s, u, loc = loc)
	}
	check(t, "a", 1, false, false)
	check(t, "世", 2, false, false)
	check(t, "🎉", 2, false, false)
	check(t, "🏽", 2, false, false)
	check(t, "e\u0301\u0302", 1, false, false)
	check(t, "👍🏽", 4, true, false)
	check(t, "👩\u200d💻", 4, true, false)
	check(t, "🇦🇿", 2, true, false)
	check(t, "🇦", 1, true, true)
	check(t, "❤\ufe0f", 1, true, false)
	check(t, "⌚\ufe0e", 2, true, true)
	check(t, "\u1112\u1161\u11ab", 2, true, false)
}

@(test)
text_width_and_truncate :: proc(t: ^testing.T) {
	testing.expect_value(t, text.width(""), 0)
	testing.expect_value(t, text.width("hello"), 5)
	testing.expect_value(t, text.width("世界!"), 5)
	testing.expect_value(t, text.width("café"), 4)
	testing.expect_value(t, text.width("🇦🇿 ok"), 5)
	testing.expect_value(t, text.width("Salam, dünya! ə"), 15)

	p, w := text.truncate("hello", 3)
	testing.expect_value(t, p, "hel")
	testing.expect_value(t, w, 3)
	p, w = text.truncate("世界", 3) // can't split the second wide char
	testing.expect_value(t, p, "世")
	testing.expect_value(t, w, 2)
	p, w = text.truncate("éé", 1)
	testing.expect_value(t, p, "é")
	p, w = text.truncate("abc", 10)
	testing.expect_value(t, p, "abc")
}
