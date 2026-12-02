# native_x64gen.sh -- the script of tests/commands/script_tests.cho for x86-64's code generator (docs/native-x64.md section 12, epic #840 N14).
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# The object of tests/native/gen/tricky.ll for x86-64 is kept as the bytes `od` prints (tests/native/gen/tricky-x64.o.hex): it is the object that was linked
# by the system's linker and run on Linux on x86-64, where it printed what clang's build of the module prints (tests/native/gen/tricky.run; vars.run
# for vars.ll, and narrow.run for narrow.ll, the integers of fewer than 64 bits that have a sign). Here the generator must write those bytes again;
# and on Linux on x86-64 the three modules are linked and run again. The same with registers and the clean-ups (docs/native-x64.md section 14):
# tests/native/gen/tricky-x64-registers.o.hex, and the three run. tests/native/gen/pcopy.ll, a call's arguments as one parallel copy
# (docs/native-backend.md section 29), is run both ways too and prints tests/native/gen/pcopy.run, what clang's build of it prints.
cancho=$1
work=$2
. tests/commands/script_lib.sh
hex() { od -An -v -tx1 "$1" | tr -s ' \n' '\n\n' | grep . | awk '{ printf "%s%s", $0, (NR % 16 == 0 ? "\n" : " ") } END { if (NR % 16) print "" }'; }
native="compiler/native/llmod.cho compiler/native/llread.cho compiler/native/llbody.cho compiler/native/lltop.cho compiler/native/lllayout.cho compiler/native/llout.cho compiler/native/llvalue.cho compiler/native/llvector.cho compiler/native/mem2reg.cho compiler/native/regs.cho compiler/native/regalloc.cho compiler/native/share.cho compiler/native/ranges.cho compiler/native/widen.cho compiler/native/opt.cho compiler/native/folding.cho compiler/native/dead.cho compiler/native/passes.cho compiler/native/reduce.cho compiler/native/ct.cho compiler/native/x64.cho compiler/native/x64simd.cho compiler/native/x64emit.cho compiler/native/x64frame.cho compiler/native/x64call.cho compiler/native/x64vec.cho compiler/native/x64gen.cho compiler/native/x64fn.cho compiler/native/wide.cho compiler/native/rotate.cho compiler/native/elf.cho"

begin the_generator_writes_the_object_that_was_run
# shellcheck disable=SC2086
if "$cancho" build tests/native/x64_object.cho $native --std -o "$work/object" > "$work/build.txt" 2>&1; then
    "$work/object" tests/native/gen/tricky.ll > "$work/tricky.o" 2> "$work/tricky.txt"
    same "$?" 0 "the status"
    same "$(cat "$work/tricky.txt")" "ok: bytes 7623 functions 15 relocations 62" "what it says"
    hex "$work/tricky.o" > "$work/tricky.o.hex"
    same "$(cmp -s "$work/tricky.o.hex" tests/native/gen/tricky-x64.o.hex; echo $?)" 0 "the bytes against tests/native/gen/tricky-x64.o.hex"
    same "$(od -An -tx1 -j16 -N4 "$work/tricky.o" | tr -d ' \n')" "01003e00" "a relocatable file for x86-64"
    for m in vars narrow; do
        "$work/object" tests/native/gen/$m.ll > "$work/$m.o" 2> /dev/null
        same "$?" 0 "the status of $m.ll"
    done
else
    fail "building the generator said: $(head -c 300 "$work/build.txt")"
fi
end

begin with_registers_the_generator_writes_the_object_that_was_run
"$work/object" tests/native/gen/tricky.ll registers > "$work/tricky-r.o" 2> "$work/tricky-r.txt"
same "$?" 0 "the status"
same "$(sed 's/ promoted.*//' "$work/tricky-r.txt")" "ok: bytes 5217 functions 15 relocations 62" "what it says"
hex "$work/tricky-r.o" > "$work/tricky-r.o.hex"
same "$(cmp -s "$work/tricky-r.o.hex" tests/native/gen/tricky-x64-registers.o.hex; echo $?)" 0 "the bytes against tests/native/gen/tricky-x64-registers.o.hex"
for m in vars narrow; do
    "$work/object" tests/native/gen/$m.ll registers > "$work/$m-r.o" 2> /dev/null
    same "$?" 0 "the status of $m.ll"
done
end

# An overflow check whose flag's last use the clean-ups fold away (#931, docs/native-backend.md section 22.4): tests/native/gen/flag.ll is written with
# registers and the clean-ups, which the code before the fix refused ("an instruction whose operands are not of a type ..."); it is run below.
begin an_overflow_flag_folded_away_is_written
"$work/object" tests/native/gen/flag.ll registers > "$work/flag-r.o" 2> "$work/flag-r.txt"
same "$?" 0 "the status: $(head -c 200 "$work/flag-r.txt")"
end

# Checks merged into the first of their stretch, and the jump a removed check left (docs/native-backend.md sections 30.3 and 30.4): tests/native/gen/
# merge.ll with registers, the checks and the clean-ups (what the compiler does by default); it is run below, and prints tests/native/gen/merge.run.
begin checks_of_a_stretch_merged_and_no_jump_to_the_next_instruction
"$work/object" tests/native/gen/merge.ll registers > "$work/merge-r.o" 2> "$work/merge-r.txt"
same "$?" 0 "the status"
same "$(cat "$work/merge-r.txt")" "ok: bytes 910 functions 6 relocations 28 promoted 0 allocated 53 spilled 0 folded 0 reduced 0 removed 1" "what it says"
end

# A value's copy before its first call (docs/native-backend.md section 31): tests/native/gen/copies.ll with registers. On x86-64 only a parameter in
# `rdi` or in `xmm2` to `xmm7` can have one; it is run below, and prints tests/native/gen/copies.run.
begin a_value_is_passed_from_its_copy_at_its_first_call
"$work/object" tests/native/gen/copies.ll registers > "$work/copies-r.o" 2> "$work/copies-r.txt"
same "$?" 0 "the status"
same "$(cat "$work/copies-r.txt")" "ok: bytes 2051 functions 18 relocations 44 promoted 0 allocated 99 spilled 4 folded 0 reduced 0 removed 0" "what it says"
end

# The registers the generator works in (docs/native-backend.md section 32): tests/native/gen/scratch.ll takes each path that once worked in `rsi`, `r8` or
# `r9` (a long copy, a long zeroing with a part after it, a `mul` of 128 bits, a large addend, a cycle of `phi`s, a result in memory) while values the
# allocation put in those registers are live across it; it is run below, and prints tests/native/gen/scratch.run.
begin rsi_r8_r9_hold_values_across_what_the_generator_works_in
"$work/object" tests/native/gen/scratch.ll registers > "$work/scratch-r.o" 2> "$work/scratch-r.txt"
same "$?" 0 "the status"
same "$(cat "$work/scratch-r.txt")" "ok: bytes 1991 functions 6 relocations 26 promoted 0 allocated 99 spilled 1 folded 0 reduced 0 removed 0" "what it says"
end

# A rotation by a number as one instruction (docs/native-backend.md section 33): tests/native/gen/rotate.ll with registers and the clean-ups has eleven
# rotations (nine of section 33, two of section 34), each `ror` by an immediate of a 64-bit or a 32-bit register (`c1 /1`, or `d1 /1` by one); it is run below, and prints tests/native/gen/rotate.run.
begin a_rotation_by_a_number_is_one_ror
"$work/object" tests/native/gen/rotate.ll registers > "$work/rotate-r.o" 2> "$work/rotate-r.txt"
same "$?" 0 "the status"
same "$(cat "$work/rotate-r.txt")" "ok: bytes 1224 functions 17 relocations 34 promoted 1 allocated 75 spilled 0 folded 1 reduced 0 removed 36" "what it says"
same "$(hex "$work/rotate-r.o" | tr '\n' ' ' | grep -oE 'c1 c[89a-f] [0-9a-f]{2}|d1 c[89a-f]' | grep -c .)" 11 "the rotations"
end

# One instruction changed is other bytes: the comparison above can fail.
begin a_changed_module_is_another_object
sed 's/^  %d = sub i64 %b, %m$/  %d = add i64 %b, %m/' tests/native/gen/tricky.ll > "$work/code.ll"
"$work/object" "$work/code.ll" > "$work/code.o" 2> /dev/null
hex "$work/code.o" > "$work/code.hex"
same "$(cmp -s "$work/code.hex" tests/native/gen/tricky-x64.o.hex; echo $?)" 1 "the bytes differ"
end

# Where there is the machine, the two objects are linked and run, and print what clang's build of the modules printed. Elsewhere the bytes above are the test.
begin the_objects_run_as_clangs_build_does
if [ "$(uname -sm)" = "Linux x86_64" ]; then
    "$work/object" tests/native/gen/pcopy.ll > "$work/pcopy.o" 2> /dev/null
    "$work/object" tests/native/gen/pcopy.ll registers > "$work/pcopy-r.o" 2> /dev/null
    for m in tricky vars narrow pcopy tricky-r vars-r narrow-r flag-r pcopy-r merge-r copies-r scratch-r rotate-r; do
        if clang "$work/$m.o" -o "$work/$m" -lm > "$work/$m.link" 2>&1; then
            timeout 60 "$work/$m" > "$work/$m.out" 2>&1
            echo "status $?" >> "$work/$m.out"
            same "$(cmp -s "$work/$m.out" tests/native/gen/${m%-r}.run; echo $?)" 0 "what $m printed"
        else
            fail "linking $m said: $(head -c 300 "$work/$m.link")"
        fi
    done
    # And the check can fail: the changed module prints something else.
    clang "$work/code.o" -o "$work/code" -lm > /dev/null 2>&1
    timeout 60 "$work/code" > "$work/code.out" 2>&1
    echo "status $?" >> "$work/code.out"
    same "$(cmp -s "$work/code.out" tests/native/gen/tricky.run; echo $?)" 1 "what the changed module printed differs"
fi
end
