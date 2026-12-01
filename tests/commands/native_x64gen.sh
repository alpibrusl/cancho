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
native="compiler/native/llmod.cho compiler/native/llread.cho compiler/native/llbody.cho compiler/native/lltop.cho compiler/native/lllayout.cho compiler/native/llout.cho compiler/native/llvalue.cho compiler/native/llvector.cho compiler/native/mem2reg.cho compiler/native/regs.cho compiler/native/regalloc.cho compiler/native/share.cho compiler/native/ranges.cho compiler/native/opt.cho compiler/native/folding.cho compiler/native/dead.cho compiler/native/passes.cho compiler/native/reduce.cho compiler/native/ct.cho compiler/native/x64.cho compiler/native/x64simd.cho compiler/native/x64emit.cho compiler/native/x64frame.cho compiler/native/x64call.cho compiler/native/x64vec.cho compiler/native/x64gen.cho compiler/native/x64fn.cho compiler/native/wide.cho compiler/native/elf.cho"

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
same "$(sed 's/ promoted.*//' "$work/tricky-r.txt")" "ok: bytes 5444 functions 15 relocations 62" "what it says"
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
    for m in tricky vars narrow pcopy tricky-r vars-r narrow-r flag-r pcopy-r; do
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
