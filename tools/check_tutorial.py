#!/usr/bin/env python3
"""Checks that the code in docs/tutorial.html is the code in examples/todo.

    python3 tools/check_tutorial.py

A <pre data-step="3"> holds lines of step 3's program, in order and without
gaps except where a line is "...". Indentation, blank lines and the path
hnoss is imported from may differ.
"""
import html, re, sys

PAGE = "docs/tutorial.html"
LAST = "5"  # the finished program

def lines(code):
    code = re.sub(r'import hnoss "[^"]*"', "import hnoss", code)
    return [l.strip() for l in code.splitlines() if l.strip()]

def find(part, program):
    n = len(part)
    return any(program[i:i + n] == part for i in range(len(program) - n + 1))

bad = 0
page = open(PAGE, encoding="utf-8").read()
blocks = re.findall(r'<pre data-step="(\d+)">(.*?)</pre>', page, re.S)
for step, block in blocks:
    path = "examples/todo/main.odin" if step == LAST else f"examples/todo/step{step}/main.odin"
    program = lines(open(path, encoding="utf-8").read())
    part = []
    for line in lines(html.unescape(re.sub(r"<[^>]+>", "", block))) + ["..."]:
        if line != "...":
            part.append(line)
            continue
        if not find(part, program):
            bad += 1
            print(f"{PAGE}: not in {path}:\n    " + "\n    ".join(part))
        part = []
if not blocks:
    sys.exit(f"{PAGE}: no code found")
if bad:
    sys.exit(1)
print(f"{PAGE}: {len(blocks)} pieces of code match examples/todo")
