#!/bin/bash
# `docs/mlkem-audit.md` section 2: is there a division instruction in what the compilers make of `std.mlkem`?
#
#   scripts/mlkem_division.sh <cancho binary>
#
# A division's time depends on its operands on many processors, and KyberSlash was a division of a secret by the
# modulus. `tests/native/ct_mlkem.cho` (the three operations, `std.keccak`, and nothing else of `std`) is built as
# an object for this machine and for `aarch64-none-elf`, by each backend, and the division instructions counted
# (`div`, `idiv`; `sdiv`, `udiv`). There must be none.
#
# Two controls. A division by a number the compiler cannot know must be counted, or the count sees nothing. And
# `% 3329` where the reduction is: both compilers may make a multiplication of a division by a constant, so this
# one is printed and not judged. It is why the rule that holds is the one on the source (no `/` and no `%` in
# `std/mlkem.cho`, which `tests/commands/ct_mlkem.sh` checks in the gate), and this script is the second look.
#
# Exit status 1 if an object has a division, or the first control has none.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
lex=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
status=0

# divisions NAME SOURCES... -- builds with $flags and prints the number of division instructions of the object.
divisions() {
    name=$1
    shift
    # shellcheck disable=SC2086
    "$lex" build "$@" --std $flags --emit obj -o "$work/$name.o"
    llvm-objdump -d --no-show-raw-insn "$work/$name.o" | awk '$2 ~ /^(div|idiv|sdiv|udiv)[bwlq]?$/ { n++ } END { print n + 0 }'
}

sed -e 's/^import std.mlkem;/import mlkem;/' "$here/tests/native/ct_mlkem.cho" > "$work/driver.cho"
mkdir "$work/unknown" "$work/constant"
sed -e 's/^module std.mlkem;/module mlkem;/' \
    -e 's/^    return red(wrapping_mul(a, b));$/    return wrapping_mul(a, b) % (zetas[0] + 3328);/' "$here/std/mlkem.cho" > "$work/unknown/mlkem.cho"
sed -e 's/^module std.mlkem;/module mlkem;/' \
    -e 's/^    return red(wrapping_mul(a, b));$/    return wrapping_mul(a, b) % 3329;/' "$here/std/mlkem.cho" > "$work/constant/mlkem.cho"
grep -q "% (zetas\[0\] + 3328);" "$work/unknown/mlkem.cho" || { echo "the first control was not planted"; exit 1; }
grep -q "% 3329;" "$work/constant/mlkem.cho" || { echo "the second control was not planted"; exit 1; }

for target in host aarch64-none-elf; do
    for backend in llvm native; do
        flags=""
        if [ "$target" != host ]; then
            flags="--target $target"
        fi
        if [ "$backend" = native ]; then
            flags="$flags --backend native"
        fi
        n=$(divisions module "$here/tests/native/ct_mlkem.cho")
        unknown=$(divisions unknown "$work/driver.cho" "$work/unknown/mlkem.cho")
        constant=$(divisions constant "$work/driver.cho" "$work/constant/mlkem.cho")
        echo "$target, $backend: $n division instructions; with a division by a number not known (the control): $unknown; with % 3329 where the reduction is: $constant"
        if [ "$n" != 0 ] || [ "$unknown" = 0 ]; then
            status=1
        fi
    done
done
exit $status
