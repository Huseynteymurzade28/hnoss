#!/usr/bin/env bash
# Usage: ./build.sh [check|test|examples|run <example>|bench|docs|all]   (default: all)
# Examples build with -debug -o:speed: debug info and bounds checks, release speed.
set -euo pipefail
cd "$(dirname "$0")"

ODIN=${ODIN:-odin}
FLAGS=(-vet -strict-style -warnings-as-errors)
PACKAGES=(. anim backend input buffer graphics style layout text pen widgets)

check() {
	for p in "${PACKAGES[@]}"; do
		echo "check $p"
		"$ODIN" check "$p" -no-entry-point "${FLAGS[@]}"
	done
	echo "check tools/apidoc"
	"$ODIN" check tools/apidoc "${FLAGS[@]}"
}

test_() {
	echo "test tests"
	"$ODIN" test tests "${FLAGS[@]}" -out:bin/tests
}

examples() {
	mkdir -p bin
	for d in examples/*/ examples/todo/step*/; do
		name=${d#examples/}
		name=${name%/}
		name=${name//\//_} # todo/step1 -> todo_step1
		echo "build $name"
		"$ODIN" build "$d" "${FLAGS[@]}" -debug -o:speed -out:"bin/$name"
	done
}

mkdir -p bin
case "${1:-all}" in
	check)    check ;;
	test)     test_ ;;
	examples) examples ;;
	run)      "$ODIN" run "examples/${2:?example name}" "${FLAGS[@]}" -debug -o:speed -out:"bin/${2//\//_}" ;;
	bench)
		"$ODIN" run bench/render "${FLAGS[@]}" -o:speed -out:bin/bench_render
		"$ODIN" run bench/rows "${FLAGS[@]}" -o:speed -out:bin/bench_rows ;;
	docs)     "$ODIN" run tools/apidoc "${FLAGS[@]}" -out:bin/apidoc ;;
	all)      check; test_; examples ;;
	*)        echo "unknown command: $1" >&2; exit 1 ;;
esac
