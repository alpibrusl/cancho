# keccak.sh -- `std.keccak` (docs/keccak.md section 4) against NIST's response files for SHA3-256, SHA3-512, SHAKE128 and SHAKE256 (tests/vectors/cavp/README.md) and against
# tests/vectors/keccak_lengths.txt, Python's hashlib on and beside every block boundary, in one call and in pieces. Each check turns a file into lines for
# tests/programs/keccak_driver.cho and compares what the driver prints with what the file says, line for line; the number of cases is part of what is compared, so a file that
# lost cases is a red gate. The last check is the module's build for a machine with no system (`docs/keccak.md` section 5).
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$1
work=$2
. tests/commands/script_lib.sh
vec=tests/vectors/cavp

# rsp FILE: its `Key = value` lines without the carriage returns, the bracketed ones as `[Key = value]`.
rsp() { tr -d '\r' < "$vec/$1.rsp"; }

# check FILE COUNT: $work/in holds FILE's cases as driver lines and $work/want the answers; there are COUNT of them and the driver gives every one.
check() {
    same "$(wc -l < "$work/in" | tr -d ' ')" "$2" "the cases of $1"
    "$work/driver" < "$work/in" > "$work/got" 2> "$work/err" || fail "the driver stopped on $1: $(head -c 200 "$work/err")"
    if ! cmp -s "$work/got" "$work/want"; then
        n=$(cmp "$work/got" "$work/want" 2>/dev/null | sed 's/.*line //')
        fail "$1: case $n is not what the file says"
    fi
}

# messages FILE FUNCTION COUNT: a file of `Len`, `Msg` and `MD` or `Output`. `Outputlen`, in bits, is in the head of the file or before each case.
messages() {
    rsp "$1" | awk -v f="$2" -v into="$work/in" -v want="$work/want" '
        BEGIN { printf "" > into; printf "" > want; bits = -1 }
        /^\[Outputlen = / { size = $3 + 0 }
        /^Outputlen = / { size = $3 }
        /^Len = / { bits = $3 }
        /^Msg = / { msg = $3; if (bits == 0) msg = "-" }
        /^(MD|Output) = / { print "H " f " " length($3) / 2 " " msg >> into; print $3 >> want; bits = -1 }'
    check "$1" "$3"
}

# monte FILE FUNCTION: the hundred checkpoints of a Monte Carlo test, which the driver prints on one line.
monte() {
    rsp "$1" | awk -v f="$2" -v into="$work/in" -v want="$work/want" '
        /Minimum Output Length/ { least = $6 / 8 }
        /Maximum Output Length/ { most = $6 / 8 }
        /^Seed = / { print "C " f " " $3 > into }
        /^Msg = / { print "D " f " " least " " most " " $3 > into }
        /^(MD|Output) = / { line = line (n++ ? "," : "") $3 }
        END { print line > want; if (n != 100) print "not a hundred checkpoints" > want }'
    check "$1" 1
}

begin keccak_gives_every_answer_of_the_nist_files
if "$cancho" build tests/programs/keccak_driver.cho --std -o "$work/driver" > "$work/build.txt" 2>&1; then
    messages SHA3_256ShortMsg 1 137
    messages SHA3_256LongMsg 1 100
    messages SHA3_512ShortMsg 2 73
    messages SHA3_512LongMsg 2 100
    messages SHAKE128ShortMsg 3 337
    messages SHAKE128VariableOut 3 1126
    messages SHAKE256ShortMsg 4 273
    messages SHAKE256VariableOut 4 1246
    monte SHA3_256Monte 1
    monte SHA3_512Monte 2
    monte SHAKE128Monte 3
    monte SHAKE256Monte 4
else
    fail "keccak_driver.cho does not build: $(head -c 300 "$work/build.txt")"
fi
end

begin keccak_is_the_same_on_and_beside_every_block_boundary_whole_and_in_pieces
grep -v '^#' tests/vectors/keccak_lengths.txt | sed 's/ | .*//' > "$work/in"
grep -v '^#' tests/vectors/keccak_lengths.txt | sed 's/.* | //' > "$work/want"
check keccak_lengths.txt 264
end

begin keccak_refuses_to_absorb_once_squeezed_and_goes_on
echo "A 3 616263" | "$work/driver" > "$work/got" 2>&1
same "$(cat "$work/got")" "refused 5881092dd818bf5cf8a3ddb793fbcba74097d5c526a6d35f97b83351940f2cc844c50af32acd3f2c" "absorb after squeeze"
end

begin keccak_builds_for_a_machine_with_no_system
if "$cancho" build tests/programs/keccak_bare.cho --std --target aarch64-none-elf --emit obj -o "$work/bare.o" > "$work/bare.txt" 2>&1; then
    same "$("$cancho" authority tests/programs/keccak_bare.cho --std 2>&1 | head -1)" "performs nothing" "its authority"
else
    fail "does not build for aarch64-none-elf: $(head -c 300 "$work/bare.txt")"
fi
end
