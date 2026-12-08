# Markdown view

Render **help screens** and *README previews* right in the terminal.
The text is parsed once with `markdown_parse`; drawing it again each
frame only lays it out when the width changes. Links such as
[the Odin site](https://odin-lang.org) are clickable where the terminal
supports OSC 8.

## What it understands

- headings, **bold**, *italic*, ~~struck~~ and `inline code`
- lists, nested by indentation
  - bullets change with depth
  - numbered lists keep their numbers
- task lists:
  - [x] parse once, draw many times
  - [ ] world domination
- quotes, tables, rules and code blocks

> Quotes get a bar on the left.
> > And they nest.

## Code

```odin
main :: proc() {
	doc: hnoss.Markdown
	hnoss.markdown_parse(&doc, #load("help.md", string))
	defer hnoss.markdown_destroy(&doc)
}
```

## Tables

| Key        | Action            |  Lines |
|------------|-------------------|-------:|
| ↑ ↓        | scroll a line     |      1 |
| PgUp PgDn  | scroll a page     | height |
| Home End   | to the ends       |      — |

---

1. Press `w` to switch between a readable width and the full width.
2. Press `q` to quit.
