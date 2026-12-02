package widgets

import "core:unicode"
import "core:unicode/utf8"
import "../text"

// Scores of fuzzy_score: every matched character earns FUZZY_MATCH, more
// at the start of a word or right after the previous match, and each
// character skipped between two matches costs FUZZY_GAP.
FUZZY_MATCH       :: 16
FUZZY_START       :: 12 // the first character of the text
FUZZY_WORD_START  :: 10 // after a space or - _ / . : \, or a lower to upper case step
FUZZY_CONSECUTIVE :: 8  // right after the previous matched character
FUZZY_GAP         :: 1

// Matches `query` as a subsequence of `s`, ignoring case: its characters
// in order, anywhere. Characters are graphemes of `s`, compared by their
// first rune. Among the ways to match, the best scoring one is taken, so
// "gc" in "git commit" lands on the word starts. `ok` is false when there
// is no match; an empty query matches with score 0.
//
// With `positions`, the byte offsets in `s` of the matched graphemes are
// appended to it (in order), to highlight them.
//
//	score, ok := hnoss.fuzzy_score("Open Recent File", "orf") // ok, high: three word starts
fuzzy_score :: proc(s, query: string, positions: ^[dynamic]int = nil) -> (score: int, ok: bool) {
	if query == "" {
		return 0, true
	}
	context.allocator = context.temp_allocator

	// The graphemes of s: where each starts, its first rune, its bonus.
	Char :: struct { at: int, r: rune, bonus: int }
	chars := make([dynamic]Char, 0, len(s))
	prev: rune = 0
	for rest := s; len(rest) > 0; {
		cluster, _, next := text.next_grapheme(rest)
		r, _ := utf8.decode_rune_in_string(cluster)
		bonus := 0
		switch {
		case len(chars) == 0:
			bonus = FUZZY_START
		case is_separator(prev) && !is_separator(r),
		     unicode.is_upper(r) && unicode.is_lower(prev),
		     unicode.is_digit(r) && !unicode.is_digit(prev) && !is_separator(prev):
			bonus = FUZZY_WORD_START
		}
		append(&chars, Char{len(s) - len(rest), unicode.to_lower(r), bonus})
		prev = r
		rest = next
	}
	q := make([dynamic]rune, 0, len(query))
	for r in query { append(&q, unicode.to_lower(r)) }
	n, m := len(chars), len(q)
	if m > n {
		return 0, false
	}

	// best[j*n + i]: the best score with q[:j+1] matched and q[j] at chars[i].
	NONE :: min(int) / 2
	best := make([]int, n * m)
	for j in 0 ..< m {
		// `run`: the best of row j-1 at least two characters back, less
		// the gap from there to i.
		run := NONE
		for i in 0 ..< n {
			cell := NONE
			if chars[i].r == q[j] {
				base := FUZZY_MATCH + chars[i].bonus
				if j == 0 {
					cell = base
				} else {
					if i > 0 && best[(j - 1) * n + i - 1] > NONE {
						cell = best[(j - 1) * n + i - 1] + base + FUZZY_CONSECUTIVE
					}
					if run > NONE { cell = max(cell, run + base) }
				}
			}
			best[j * n + i] = cell
			if j > 0 {
				run = max(run - FUZZY_GAP, NONE)
				if i >= 1 && best[(j - 1) * n + i - 1] > NONE {
					run = max(run, best[(j - 1) * n + i - 1] - FUZZY_GAP)
				}
			}
		}
	}

	end := -1
	score = NONE
	for i in 0 ..< n {
		if v := best[(m - 1) * n + i]; v > score {
			score, end = v, i
		}
	}
	if end < 0 || score <= NONE {
		return 0, false
	}
	if positions != nil {
		// Walk back from the end, taking at each step a predecessor that
		// gives the score found.
		at := make([]int, m)
		i := end
		for j := m - 1; j >= 0; j -= 1 {
			at[j] = chars[i].at
			if j == 0 { break }
			v := best[j * n + i]
			base := FUZZY_MATCH + chars[i].bonus
			if i > 0 && best[(j - 1) * n + i - 1] > NONE && best[(j - 1) * n + i - 1] + base + FUZZY_CONSECUTIVE == v {
				i -= 1
				continue
			}
			for k := i - 2; k >= 0; k -= 1 {
				if p := best[(j - 1) * n + k]; p > NONE && p - FUZZY_GAP * (i - k - 1) + base == v {
					i = k
					break
				}
			}
		}
		append(positions, ..at)
	}
	return score, true
}

@(private)
is_separator :: proc(r: rune) -> bool {
	switch r {
	case ' ', '\t', '-', '_', '/', '\\', '.', ':', ',', '(', ')', '[', ']':
		return true
	}
	return false
}
