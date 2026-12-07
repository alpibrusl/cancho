# random.sh -- the script of tests/commands/script_tests.cho for `random_bytes` (docs/bare-system.md 11k): random bytes, under a `Clock` and the label `random`.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# On this machine the call is one `getentropy`; on a system that keeps the program apart it is `svc 37`, and from a lent system the module's `random`.
# Nothing here can show that the bytes are random: what is shown is that two draws differ, that every byte asked for is answered, and the bounds.
cancho=$1
work=$2
. tests/commands/script_lib.sh

# The probe built for this machine and run: both draws answered and different, no bytes answered 0, 256 answered, 257 refused (minus 22, EINVAL) with nothing written.
begin a_draw_on_this_machine_is_answered_and_two_differ
if "$cancho" build tests/probes/bare_runs_random.cho -o "$work/random" > "$work/build.txt" 2>&1; then
    "$work/random" > "$work/out.txt" 2>&1
    same "$?" 0 "the status"
    same "$(tr '\n' '/' < "$work/out.txt")" "first 0/second 0/the two differ/none 0/256 0/257 -22/257 untouched/" "what the probe prints"
else
    fail "building the probe for this machine said: $(head -c 300 "$work/build.txt")"
fi
end

# The bound and the empty buffer are the runtime's, before the system: one `getentropy`, after the two checks.
begin on_this_machine_the_call_is_one_getentropy_after_the_bounds
if "$cancho" build tests/probes/bare_runs_random.cho --emit ll -o "$work/host.ll" > "$work/hostll.txt" 2>&1; then
    same "$(awk '/^define i64 @cancho_random_bytes\(/ { on = 1 } on && /call i32 @getentropy\(/ { n++ } on && /^}/ { exit } END { print n + 0 }' "$work/host.ll")" 1 "one getentropy"
    same "$(awk '/^define i64 @cancho_random_bytes\(/ { on = 1 } on && /icmp ugt i64 %[0-9]*, 256$/ { n++ } on && /^}/ { exit } END { print n + 0 }' "$work/host.ll")" 1 "after the bound of 256"
    same "$(grep -c 'call i64 @cancho_random_bytes(ptr %[a-z0-9.]*, i64 %[a-z0-9.]*)$' "$work/host.ll")" 5 "the five calls of the probe"
else
    fail "--emit ll for this machine said: $(head -c 300 "$work/hostll.txt")"
fi
end

# The row names `random`, and so does the report, on this machine and for the board; a row without it is refused.
begin the_row_and_the_report_name_random
"$cancho" authority tests/probes/bare_runs_random.cho > "$work/auth.txt" 2>&1
same "$?" 0 "the status"
same "$(grep -c '^    random$' "$work/auth.txt")" 1 "the report names random"
same "$(grep -c '^    clock$' "$work/auth.txt")" 0 "and not the clock, which the program never reads"
"$cancho" authority tests/probes/bare_runs_random.cho --target aarch64-none-elf > "$work/auth-bare.txt" 2>&1
same "$(grep -c '^    random$' "$work/auth-bare.txt")" 1 "the report for the board names random"
sed 's/-> \[random, io_write\] int {/-> [io_write] int {/' tests/probes/bare_runs_random.cho > "$work/norow.cho"
"$cancho" check --output json "$work/norow.cho" > "$work/norow.txt" 2>&1
same "$?" 1 "a row that leaves random out is refused"
same "$(grep -c '"rule": "effect-not-declared"' "$work/norow.txt")" 1 "as an effect not declared"
end

# A program for a system that keeps it apart (docs/program-target.md): `random_bytes` asks by `svc` with 37, after the two checks, and the object is made.
begin a_program_asks_its_system_for_random_bytes_by_svc_37
if "$cancho" build tests/probes/bare_runs_random.cho --target aarch64-none-elf --program --emit ll -o "$work/program.ll" > "$work/program.txt" 2>&1; then
    same "$(awk '/^define i64 @cancho_random_bytes\(ptr %p, i64 %n\) \{$/ { on = 1 } on && /@cancho_svc\(i64 37, ptr %p, i64 %n\)$/ { print "asked"; exit } on && /^}/ { exit }' "$work/program.ll")" "asked" "the operation's number is 37"
    same "$(awk '/^define i64 @cancho_random_bytes\(/ { on = 1 } on && /icmp ugt i64 %n, 256$/ { print "bound"; exit } on && /^}/ { exit }' "$work/program.ll")" "bound" "more than 256 is refused before the system is asked"
    same "$(grep -c '^; needs-system [0-9]* [0-9]* 198$' "$work/program.ll")" 5 "the five calls are of builtin 198, which a system lends: the build was not refused"
else
    fail "--program for the board said: $(head -c 300 "$work/program.txt")"
fi
if "$cancho" build tests/probes/bare_runs_random.cho --target aarch64-none-elf --program --emit obj -o "$work/program.o" > "$work/programo.txt" 2>&1; then
    same "$(head -c 4 "$work/program.o" | od -An -c | tr -d ' ')" '177ELF' "the object for the board is an ELF"
else
    fail "--program --emit obj for the board said: $(head -c 300 "$work/programo.txt")"
fi
end

# A lent system (docs/bare-system.md 11k): `random_bytes` is the module's `random`, and the block discharges `random`; with no `random` in the module it is a trap.
begin a_lent_system_answers_random_bytes
if "$cancho" build tests/probes/bare_system_random.cho tests/probes/bare_system_randommod.cho --target aarch64-none-elf --emit ll -o "$work/lent.ll" > "$work/lent.txt" 2>&1; then
    same "$(awk '/^define i64 @cancho_random_bytes\(/ { on = 1 } on && /call i64 @lexs_/ { print "asked"; exit } on && /^}/ { exit }' "$work/lent.ll")" "asked" "the bytes are the module's random"
    same "$("$cancho" authority tests/probes/bare_system_random.cho tests/probes/bare_system_randommod.cho --target aarch64-none-elf | head -1)" "performs nothing" "the block discharges random"
else
    fail "a program that draws from a lent system said: $(head -c 300 "$work/lent.txt")"
fi
sed 's/^pub fn random\[/pub fn dice[/' tests/probes/bare_system_randommod.cho > "$work/norandom.cho"
if "$cancho" build tests/probes/bare_system_random.cho "$work/norandom.cho" --target aarch64-none-elf --emit ll -o "$work/norandom.ll" > "$work/norandom.txt" 2>&1; then
    same "$(awk '/^define i64 @cancho_random_bytes\(/ { on = 1 } on && /call void @cancho_trap\(/ { print "trap"; exit } on && /^}/ { exit }' "$work/norandom.ll")" "trap" "a system with no random is a trap"
    same "$("$cancho" authority tests/probes/bare_system_random.cho "$work/norandom.cho" --target aarch64-none-elf | sed -n 2p | tr -d ' ')" "random" "and random is in the report"
else
    fail "with a system that has no random, the build said: $(head -c 300 "$work/norandom.txt")"
fi
end
