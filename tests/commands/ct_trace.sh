# ct_trace.sh -- the script of tests/commands/script_tests.cho for constant time in the native backend's code (docs/native-backend.md section 23, epic #840 N12).
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# tests/native/ct_trace.cho reaches each function of std marked as constant-time (it calls value_barrier) with a secret; it is built for no system, and
# tests/native/ct_trace.py links the object and runs it in an interpreter of the encoded instructions, once a secret, and compares the addresses of the
# instructions executed and of the memory read and written. With every pass of N9 to N11 on (the default), they must be the same for four secrets. Two
# controls show the comparison can fail: a copy of field25519_51.cswap with a branch on the secret bit planted, and one with a read and a write at the
# bit's index. The same program built by LLVM is run too, as information (section 23.6): its answers must be the native build's, and what its traces
# give is left in the scratch directory, since it is clang's to change. P-384 (section 8 of the program) is left out: a minute a secret.
cancho=$1
work=$2
. tests/commands/script_lib.sh
sections=0x37f

begin the_marked_functions_of_std_are_counted
if "$cancho" build tests/native/ct_trace.cho --std --target aarch64-none-elf --backend native --emit obj --report-checks -o "$work/native.o" > "$work/native.txt" 2>&1; then
    same "$(grep '^constant-time functions:' "$work/native.txt")" "constant-time functions: 11" "the marked functions of the program's module"
else
    fail "building the program natively said: $(head -c 300 "$work/native.txt")"
fi
end

begin every_marked_function_is_the_same_for_four_secrets_natively
python3 tests/native/ct_trace.py "$work/native.o" --sections $sections > "$work/native-trace.txt" 2>&1
same "$?" 0 "the status of the trace test"
same "$(grep -c 'the same for 4 secrets$' "$work/native-trace.txt")" 9 "the sections the same for four secrets"
same "$(grep '^section' "$work/native-trace.txt" | sed 's/:.*//' | tr '\n' ' ')" "section 1 section 2 section 3 section 4 section 5 section 6 section 7 section 9 section 10 " "the sections run"
# Four secrets, four different answers: the program did take each secret in.
same "$(grep '^answers' "$work/native-trace.txt" | sed 's/.*words, //' | sort -u | wc -l | tr -d ' ')" 4 "the answers of the four secrets differ"
end

# The controls: a copy of std.field25519_51 whose cswap has a secret planted in it, called by section 3 in place of std's.
begin a_branch_on_the_secret_is_seen
sed -e 's/^module std.field25519_51;/module f51;/' -e 's/^    let mask = value_barrier(wrapping_sub(0, bit));$/    if bit == 1 {\
        p[0] = p[0] ^ 0;\
    }\
    let mask = value_barrier(wrapping_sub(0, bit));/' std/field25519_51.cho > "$work/f51.cho"
same "$(grep -c '^    if bit == 1 {$' "$work/f51.cho")" 1 "the branch planted"
sed -e 's/^import std.field25519_51;$/import std.field25519_51;\
import f51;/' -e 's/^        field25519_51.cswap(p, q, ct_word(ffi, 10) \& 1);$/        f51.cswap(p, q, ct_word(ffi, 10) \& 1);/' tests/native/ct_trace.cho > "$work/driver.cho"
same "$(grep -c 'f51.cswap' "$work/driver.cho")" 1 "the call of the copy"
if "$cancho" build "$work/driver.cho" "$work/f51.cho" --std --target aarch64-none-elf --backend native --emit obj -o "$work/branch.o" > "$work/branch.txt" 2>&1; then
    python3 tests/native/ct_trace.py "$work/branch.o" --sections 4 > "$work/branch-trace.txt" 2>&1
    same "$?" 1 "the status of the trace test"
    same "$(grep -c '^section 3: .*NOT the same: secret 1: instruction' "$work/branch-trace.txt")" 1 "the instructions of section 3 differ"
else
    fail "building the control said: $(head -c 300 "$work/branch.txt")"
fi
end

begin an_address_from_the_secret_is_seen
sed -e 's/^module std.field25519_51;/module f51;/' -e 's/^    let mask = value_barrier(wrapping_sub(0, bit));$/    q[bit] = q[bit];\
    let mask = value_barrier(wrapping_sub(0, bit));/' std/field25519_51.cho > "$work/f51.cho"
same "$(grep -c '^    q\[bit\] = q\[bit\];$' "$work/f51.cho")" 1 "the access planted"
if "$cancho" build "$work/driver.cho" "$work/f51.cho" --std --target aarch64-none-elf --backend native --emit obj -o "$work/index.o" > "$work/index.txt" 2>&1; then
    python3 tests/native/ct_trace.py "$work/index.o" --sections 4 > "$work/index-trace.txt" 2>&1
    same "$?" 1 "the status of the trace test"
    same "$(grep -c '^section 3: .*NOT the same: secret 1: access' "$work/index-trace.txt")" 1 "the accesses of section 3 differ, and not the instructions"
else
    fail "building the control said: $(head -c 300 "$work/index.txt")"
fi
end

# LLVM's code of the same program, as information: the same answers when the interpreter runs it, and its traces left in $work/llvm-trace.txt.
begin the_llvm_build_gives_the_same_answers
if "$cancho" build tests/native/ct_trace.cho --std --target aarch64-none-elf --emit obj -o "$work/llvm.o" > "$work/llvm.txt" 2>&1; then
    python3 tests/native/ct_trace.py "$work/llvm.o" --sections $sections > "$work/llvm-trace.txt" 2>&1
    case "$?" in
        0 | 1) same "$(grep '^answers' "$work/llvm-trace.txt")" "$(grep '^answers' "$work/native-trace.txt")" "the answers of LLVM's build" ;;
        # An instruction of another clang this interpreter does not know is information too, not a failure of the native backend.
        *) : ;;
    esac
else
    fail "building the program with LLVM said: $(head -c 300 "$work/llvm.txt")"
fi
end
