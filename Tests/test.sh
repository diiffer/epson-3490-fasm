#!/usr/bin/env bash
set -euo pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
scan="$PWD/build/scan"
ref="$PWD/build/reference"
cp build/test.ppm "$tmp/colors.ppm"
cd "$tmp"

expect_error() {
    if "$scan" "$@" 2>error.txt; then
        echo "Unexpected success: $*" >&2
        exit 1
    fi
    test -s error.txt
}

"$scan" colors.ppm colors.pgm
printf 'P5\n3 2\n255\n\114\225\034\000\377\200' > expected
cmp expected colors.pgm
expect_error colors.ppm colors.pgm 128
cmp expected colors.pgm

for t in -1 0 1 127 128 254 255; do
    "$ref" 513 257 "$t" input.ppm > expected
    cp input.ppm original
    args=()
    if (( t >= 0 )); then args=("$t"); fi
    "$scan" input.ppm "./$t.pgm" "${args[@]}"
    cmp expected "./$t.pgm"
    cmp original input.ppm
done

# Первый байт растра может быть пробелом, переводом строки или решёткой
for value in 10 32 35; do
    byte=$(printf '%03o' "$value")
    printf "P6\n# test\n1\t1\n255\n\\$byte\\$byte\\$byte" > one.ppm
    printf "P5\n# test\n1\t1\n255\n\\$byte" > expected
    "$scan" one.ppm "one$value.pgm"
    cmp expected "one$value.pgm"
done

for t in '' -1 256 128x 4294967296; do
    expect_error colors.ppm bad.pgm "$t"
done
for data in '' P P5 'P6\n#' 'P6 0 1 255 ' 'P6 1 1 255 ab' 'P6 1 1 255 abcd' \
    'P6 1 1 256 abc' 'P6 4294967297 1 255 abc' 'P6 4294967295 4294967295 255 abc' \
    'P6 2000000000 2000000000 255 abc'; do
    printf '%b' "$data" > bad.ppm
    expect_error bad.ppm bad.pgm
done
expect_error missing.ppm bad.pgm
expect_error colors.ppm missing/out.pgm
test ! -e bad.pgm
echo 'PPM, grayscale, threshold and error checks OK'

for h in 1 7 1001; do
    for t in -1 128; do
        "$ref" 513 "$h" "$t" input.ppm > expected
        args=()
        if (( t >= 0 )); then args=("$t"); fi
        base="rows-$h-$t"
        "$scan" input.ppm "$base.pgm" "${args[@]}"
        cmp expected "$base.pgm"
        for n in 1 2 4 8; do
            "$scan" input.ppm "$base-$n.pgm" "${args[@]}" -j "$n"
            cmp "$base.pgm" "$base-$n.pgm"
        done
    done
done
for n in 0 9 -1 4294967296 2x ''; do
    expect_error input.ppm bad.pgm -j "$n"
done
expect_error input.ppm bad.pgm -j
expect_error input.ppm bad.pgm -x 2
test ! -e bad.pgm
echo 'Parallel output matches sequential FASM and C'

median_ref="$(dirname "$ref")/median-ref"
for size in 1x1 1x9 2x8 9x2 3x3 79x7 513x257; do
    "$ref" "${size%x*}" "${size#*x}" -1 input.ppm > /dev/null
    "$median_ref" < input.ppm > expected
    for n in 0 1 2 4 8; do
        args=()
        if (( n )); then args=(-j "$n"); fi
        "$scan" input.ppm "$size-$n.pgm" median "${args[@]}"
        cmp expected "$size-$n.pgm"
    done
done
printf 'P6\n3 3\n255\n' > impulse.ppm
printf '%.0s\000' {1..12} >> impulse.ppm
printf '\377\377\377' >> impulse.ppm
printf '%.0s\000' {1..12} >> impulse.ppm
printf 'P5\n3 3\n255\n' > expected
printf '%.0s\000' {1..9} >> expected
"$scan" impulse.ppm impulse.pgm median -j 3
cmp expected impulse.pgm
expect_error impulse.ppm bad.pgm medianx
echo 'Median 3x3 matches C, including strip boundaries'
