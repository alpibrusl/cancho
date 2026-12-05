# ct_mlkem.sh -- the script of tests/commands/script_tests.cho for the part of the constant-time audit of std.mlkem that runs in the gate (docs/mlkem-audit.md).
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# tests/native/ct_mlkem.cho reaches the module's operations with a secret; it is built for no system by the native backend, and tests/native/ct_trace.py
# (docs/native-backend.md section 23) runs it once a secret and compares the addresses of the instructions executed and of the memory read and written.
# Sections 1 (`encapsulate`, the coins secret) and 2 (`decapsulate`, z secret and the ciphertext the key's or not by a secret bit) must be the same for
# four secrets. The control is the module with a branch on a bit of the message. And the rule on the source: no `/` and no `%` in std/mlkem.cho, since a
# compiler makes a multiplication of a division by 3,329 and an object then shows nothing (scripts/mlkem_division.sh).
# What needs Valgrind or a quiet machine is run by hand: scripts/mlkem_ctgrind.sh, scripts/mlkem_division.sh, scripts/mlkem_timing.py.
cancho=$1
work=$2
. tests/commands/script_lib.sh

# The lines of a file, comments left out, that hold a division or a remainder.
divisions() { awk '{ sub(/\/\/.*/, "") } /[\/%]/ { n++ } END { print n + 0 }' "$1"; }

begin no_division_is_written_in_the_module
same "$(divisions std/mlkem.cho)" 0 "the lines of std/mlkem.cho with a / or a %"
sed -e 's/^    return red(wrapping_mul(a, b));$/    return wrapping_mul(a, b) % 3329;/' std/mlkem.cho > "$work/divides.cho"
same "$(divisions "$work/divides.cho")" 1 "the lines of the module with a % written in it"
end

begin the_marked_functions_of_the_module_are_counted
if "$cancho" build tests/native/ct_mlkem.cho --std --target aarch64-none-elf --backend native --emit obj --report-checks -o "$work/native.o" > "$work/native.txt" 2>&1; then
    same "$(grep '^constant-time functions:' "$work/native.txt")" "constant-time functions: 3" "the marked functions of the module"
else
    fail "building the program natively said: $(head -c 300 "$work/native.txt")"
fi
end

begin encapsulation_and_decapsulation_are_the_same_for_four_secrets_natively
python3 tests/native/ct_trace.py "$work/native.o" --sections 3 > "$work/native-trace.txt" 2>&1
same "$?" 0 "the status of the trace test"
same "$(grep -c 'the same for 4 secrets$' "$work/native-trace.txt")" 2 "the sections the same for four secrets"
same "$(grep '^section' "$work/native-trace.txt" | sed 's/:.*//' | tr '\n' ' ')" "section 1 section 2 " "the sections run"
# Four secrets, four different answers: the program did take each secret in.
same "$(grep '^answers' "$work/native-trace.txt" | sed 's/.*words, //' | sort -u | wc -l | tr -d ' ')" 4 "the answers of the four secrets differ"
end

# The control: a copy of the module with a branch on a bit of the message, which is a secret in section 1.
begin a_branch_on_a_bit_of_the_message_is_seen
sed -e 's/^module std.mlkem;/module mlkem;/' -e 's/^        w\[f + i\] = 1665 & value_barrier(wrapping_sub(0, bit));$/        if bit == 1 {\
            keccak.start_shake256(w[0..29]);\
        }\
        w[f + i] = 1665 \& value_barrier(wrapping_sub(0, bit));/' std/mlkem.cho > "$work/mlkem.cho"
same "$(grep -c '^        if bit == 1 {$' "$work/mlkem.cho")" 1 "the branch planted"
sed -e 's/^import std.mlkem;$/import mlkem;/' tests/native/ct_mlkem.cho > "$work/driver.cho"
if "$cancho" build "$work/driver.cho" "$work/mlkem.cho" --std --target aarch64-none-elf --backend native --emit obj -o "$work/branch.o" > "$work/branch.txt" 2>&1; then
    python3 tests/native/ct_trace.py "$work/branch.o" --sections 1 --runs 2 > "$work/branch-trace.txt" 2>&1
    same "$?" 1 "the status of the trace test"
    same "$(grep -c '^section 1: .*NOT the same: secret 1: instruction' "$work/branch-trace.txt")" 1 "the instructions of section 1 differ"
else
    fail "building the control said: $(head -c 300 "$work/branch.txt")"
fi
end
