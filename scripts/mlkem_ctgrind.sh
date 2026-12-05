#!/bin/bash
# `docs/mlkem-audit.md` section 3: the ctgrind check of `std.mlkem`, on both backends.
#
#   scripts/mlkem_ctgrind.sh <cancho binary> [<directory to keep the logs in>]
#
# Builds `tests/native/ct_mlkem.cho` as an object by each backend, renames its `main`, links `tests/ct/mlkem_ct.c`
# against it and runs each of the program's five sections under Valgrind's Memcheck with the secret marked
# undefined. Memcheck then reports every conditional jump, and every address, that depends on the secret.
#
#   sections 1 and 2 (`encapsulate` with secret coins; `decapsulate` with a secret z and a ciphertext a secret bit
#   changed or did not): no report at all.
#   section 5 (`encapsulate` with a public key whose seed of the matrix is the secret): the control of the next.
#   It must be reported, and where it is reported is where the matrix is sampled by rejection.
#   sections 3 and 4 (`decapsulate` and `public_key` with the whole seed secret): reported, since the matrix's
#   seed is made from the secret seed and is public; every report must be at an instruction section 5 reports.
#
# Then the control of the whole check: the same module with an `if` on a bit of the message planted in `message`,
# around a call. Section 1 must be reported, or the check sees nothing.
#
# Exit status 1 if any of that is not so.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
lex=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
if [ $# -gt 1 ]; then
    mkdir -p "$2"
    work=$(cd "$2" && pwd)
else
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
fi
status=0

# build NAME SOURCES... -- (flags of the backend in $backend_flags) leaves $work/NAME, the program under the harness.
build() {
    name=$1
    shift
    # shellcheck disable=SC2086
    "$lex" build "$@" --std $backend_flags --emit obj -o "$work/$name.o"
    objcopy --redefine-sym main=cancho_main "$work/$name.o"
    cc -O1 -g -Wl,--wrap=malloc -o "$work/$name" "$here/tests/ct/mlkem_ct.c" "$work/$name.o"
}

# reports NAME SECTION -- runs one section; prints the number of reports and leaves the places in $work/NAME.SECTION.sites
reports() {
    valgrind --tool=memcheck --error-limit=no --error-exitcode=0 --log-file="$work/$1.$2.log" "$work/$1" $((1 << ($2 - 1))) > "$work/$1.$2.out" 2> "$work/$1.$2.err"
    grep -A1 "depends on uninitialised value\|uninitialised value(s)\|of uninitialised value" "$work/$1.$2.log" | grep " at 0x" | sed 's/.* at \(0x[0-9A-F]*\): \([^ ]*\).*/\1 \2/' | sort -u > "$work/$1.$2.sites"
    sed -n "s/^section $2: \([0-9]*\) reports$/\1/p" "$work/$1.$2.err"
}

for backend in llvm native; do
    backend_flags=""
    if [ "$backend" = native ]; then
        backend_flags="--backend native"
    fi
    build "$backend" "$here/tests/native/ct_mlkem.cho"
    for section in 1 2; do
        n=$(reports "$backend" "$section")
        echo "$backend, section $section: $n reports"
        if [ "$n" != 0 ]; then
            head -40 "$work/$backend.$section.log"
            status=1
        fi
    done
    n=$(reports "$backend" 5)
    echo "$backend, section 5 (the matrix's seed secret: the control of 3 and 4): $n reports at $(wc -l < "$work/$backend.5.sites" | tr -d ' ') instructions of $(cut -d' ' -f2 "$work/$backend.5.sites" | sort -u | wc -l | tr -d ' ') function(s)"
    if [ "$n" = 0 ]; then
        echo "the sampling of the matrix was not reported: the check sees nothing"
        status=1
    fi
    for section in 3 4; do
        n=$(reports "$backend" "$section")
        elsewhere=$(comm -23 "$work/$backend.$section.sites" "$work/$backend.5.sites" | wc -l | tr -d ' ')
        echo "$backend, section $section: $n reports at $(wc -l < "$work/$backend.$section.sites" | tr -d ' ') instructions, $elsewhere of them not ones section 5 reports"
        if [ "$elsewhere" != 0 ] || [ "$n" = 0 ]; then
            comm -23 "$work/$backend.$section.sites" "$work/$backend.5.sites"
            status=1
        fi
    done

    # Section 6 of the document: nothing is left in the memory an operation used. The module writes over its
    # region before it ends, and so does the runtime when any region ends (`cancho_region_give`): the second
    # number is of the module without its own three lines, printed to show which of the two the answer rests on.
    sed -e 's/^module std.mlkem;/module mlkem;/' -e '/^        bytes.zero(b);$/d' "$here/std/mlkem.cho" > "$work/mlkem.cho"
    sed -e 's/^import std.mlkem;/import mlkem;/' "$here/tests/native/ct_mlkem.cho" > "$work/planted.cho"
    build "$backend-unwiped" "$work/planted.cho" "$work/mlkem.cho"
    for section in 1 2 3 4 5; do
        left=$("$work/$backend" $((1 << (section - 1))) 2>&1 > /dev/null | sed -n 's/^section [0-9]: \(.*\) of an operation$/\1/p')
        unwiped=$("$work/$backend-unwiped" $((1 << (section - 1))) 2>&1 > /dev/null | sed -n 's/^section [0-9]: \([0-9]*\) bytes .*/\1/p')
        echo "$backend, section $section: $left; without the module's own lines that write over the region: $unwiped bytes"
        if [ "$left" != "0 bytes left in 1 chunk(s)" ]; then
            status=1
        fi
    done

    # The control: a branch on a bit of the message.
    sed -e 's/^module std.mlkem;/module mlkem;/' \
        -e 's/^        w\[f + i\] = 1665 & value_barrier(wrapping_sub(0, bit));$/        if bit == 1 {\n            keccak.start_shake256(w[0..29]);\n        }\n        w[f + i] = 1665 \& value_barrier(wrapping_sub(0, bit));/' \
        "$here/std/mlkem.cho" > "$work/mlkem.cho"
    grep -q "^        if bit == 1 {$" "$work/mlkem.cho" || { echo "the control's \`if\` was not planted"; exit 1; }
    sed -e 's/^import std.mlkem;/import mlkem;/' "$here/tests/native/ct_mlkem.cho" > "$work/planted.cho"
    build "$backend-planted" "$work/planted.cho" "$work/mlkem.cho"
    n=$(reports "$backend-planted" 1)
    echo "$backend, section 1 with an if on a bit of the message planted (the control): $n reports"
    if [ "$n" = 0 ]; then
        echo "the control was not reported: the check sees nothing"
        status=1
    fi
done
exit $status
