# native_link_own.sh -- the script of tests/commands/script_tests.cho for `--link own` (docs/native-link.md section 8, issue #917, N16): the native backend's
# object made an executable by the compiler itself (compiler/cliown.cho, compiler/native/dynexe.cho), with no linker started.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# Every build with `--link own` runs with a PATH that has no program in it and is given, as `--clang`, a program that leaves a mark: a linker started by its
# absolute path would leave one. What `--link own` cannot honour is refused by `unsupported-by-backend` (status 1) and writes nothing; a bad command line is
# status 2. The programs run where the machine is Linux on x86-64 or AArch64 (and the AArch64 one under qemu-aarch64 where there is one); elsewhere only the
# refusals are checked. The `-l`/`-L` checks name `--host linux`, since on macOS the host is refused first.
# `own` is also the default of `--backend native` for Linux (docs/native-link.md section 9.5): a build that names no `--link` is held to the same bytes and
# starts nothing; one with `-l` or `-L`, or for macOS, or with `--link system`, starts the system's linker, which is then a second marker (`sysmarker`,
# whose lines go to `system-linker`), so that the check `no_linker_was_started` still says that no build meant to be written by the compiler started one.
cancho=$1
work=$2
. tests/commands/script_lib.sh
mkdir -p "$work/empty"
printf '#!/bin/sh\necho "$0 $*" >> "%s/linker-started"\nexit 1\n' "$work" > "$work/marker"
chmod +x "$work/marker"
own() { PATH="$work/empty" "$cancho" "$@" --backend native --link own --clang "$work/marker"; }
printf '#!/bin/sh\necho "$0 $*" >> "%s/system-linker"\nexit 1\n' "$work" > "$work/sysmarker"
chmod +x "$work/sysmarker"
machine=$(uname -sm)
here=
case $machine in "Linux x86_64") here=linux ;; "Linux aarch64") here=linux-aarch64 ;; esac
a64=
if [ "$machine" = "Linux aarch64" ]; then
    a64=" "
elif command -v qemu-aarch64 > /dev/null 2>&1 && [ -e /usr/aarch64-linux-gnu/lib/libc.so.6 ]; then
    a64="qemu-aarch64 -L /usr/aarch64-linux-gnu"
fi

begin a_program_is_written_with_no_linker_and_runs
if [ -n "$here" ]; then
    own build examples/hello.cho -o "$work/hello" > "$work/hello.txt" 2>&1
    same "$?" 0 "the status ($(head -c 300 "$work/hello.txt"))"
    same "$(od -An -tx1 -N4 "$work/hello" | tr -d ' \n')" "7f454c46" "an ELF file"
    same "$(od -An -tx1 -j16 -N2 "$work/hello" | tr -d ' \n')" "0300" "a position-independent executable"
    [ -x "$work/hello" ] || fail "the program cannot be started: its mode is $(ls -l "$work/hello" | cut -c1-10)"
    same "$(PATH="$work/empty" "$work/hello")" "Hello, world!" "what it printed"
    # Written again over itself, the same bytes; and nothing is left beside it.
    cp "$work/hello" "$work/hello.first"
    own build examples/hello.cho -o "$work/hello" > /dev/null 2>&1
    same "$(cmp -s "$work/hello" "$work/hello.first"; echo $?)" 0 "the same bytes the second time"
    same "$(ls "$work" | grep -c 'native.o$\|link.log$\|cancho-tmp-0$')" 0 "nothing is left beside the program"
fi
end

# The programs the system's linker makes of the same objects print the same, with the library and with standard input.
begin it_runs_as_the_linked_build_does
if [ -n "$here" ] && [ -x /usr/bin/clang ]; then
    for p in examples/hello.cho examples/tally.cho; do
        stem=$(basename "$p" .cho)
        own build "$p" --std -o "$work/own-$stem" > /dev/null 2>&1 || fail "$p did not build with --link own"
        "$cancho" build "$p" --std --backend native --link system -o "$work/sys-$stem" > /dev/null 2>&1 || fail "$p did not build with the linker"
        echo "a line" | "$work/own-$stem" > "$work/own-$stem.out" 2>&1; echo "status $?" >> "$work/own-$stem.out"
        echo "a line" | "$work/sys-$stem" > "$work/sys-$stem.out" 2>&1; echo "status $?" >> "$work/sys-$stem.out"
        same "$(cmp -s "$work/own-$stem.out" "$work/sys-$stem.out"; echo $?)" 0 "what $p printed, against the linked build"
    done
fi
end

# `run` and `test` take it too, and pass it to the build.
begin run_and_test_take_it
if [ -n "$here" ]; then
    same "$(cd "$work" && PATH="$work/empty" "$cancho" run "$OLDPWD/examples/hello.cho" --backend native --link own --clang "$work/marker" 2>&1)" "Hello, world!" "what run printed"
    said=$(own test --std tests/lex/map_test.cho 2>&1)
    echo "$said" | grep -q "test result: ok. 5 passed; 0 failed" || fail "test said: $(echo "$said" | tail -3)"
fi
end

# AArch64's program, written on any machine, and run where there is one.
begin the_aarch64_program
own build examples/hello.cho --host linux-aarch64 -o "$work/hello-a64" > "$work/a64.txt" 2>&1
same "$?" 0 "the status ($(head -c 300 "$work/a64.txt"))"
same "$(od -An -tx1 -j16 -N4 "$work/hello-a64" | tr -d ' \n')" "0300b700" "a PIE for AArch64"
if [ -n "$a64" ]; then
    # shellcheck disable=SC2086
    same "$($a64 "$work/hello-a64")" "Hello, world!" "what it printed"
fi
end

# The functions' names (docs/native-link.md section 11): `.symtab` and `.strtab`, in no part that is loaded, name each function and value of the object as
# the system's linker names it (the same name, size and kind, `T` global and `t` local), and the tools find them; the readers say nothing wrong. A tool that
# is not installed is not asked; `hello` and `hello-a64` are the programs of the checks above.
# defined FILE NM: `size kind name` of each name FILE defines, `_start` and the stubs' `NAME@plt` left out (the linker's are not ours), sorted.
defined() { $2 -S --defined-only "$1" 2> /dev/null | awk 'NF == 4 && $4 != "_start" && $4 !~ /@plt$/ { print $2, $3, $4 }' | sort; }
# names_hold FILE READELF NM ADDR2LINE OBJDUMP CALL: the checks of one program. Every call to an address `OBJDUMP -d` names is to the start of a name (a
# function or a stub), so the names are where the code is: an address in the table moved is a call to `NAME+0x..`.
names_hold() {
    f=$1
    if command -v "$2" > /dev/null 2>&1; then
        $2 -SW "$f" | grep -qE '\.symtab +SYMTAB +0+ [0-9a-f]+ [0-9a-f]+ 18 +[0-9]' || fail "$f: .symtab is not a section that is not loaded: $($2 -SW "$f" | grep symtab)"
        $2 -SW "$f" | grep -qE '\] \.strtab +STRTAB +0+ [0-9a-f]+ [0-9a-f]+ 00 +[0-9]' || fail "$f: .strtab is not a section that is not loaded: $($2 -SW "$f" | grep '] .strtab')"
        # Past every byte a PT_LOAD takes from the file.
        loaded=0
        for e in $($2 -lW "$f" | awk '$1 == "LOAD" { print $2 "+" $5 }'); do
            [ "$(($e))" -le "$loaded" ] || loaded=$(($e))
        done
        symtab=$($2 -SW "$f" | sed -n 's/.*\] \.symtab *SYMTAB *[0-9a-f]* \([0-9a-f]*\) .*/\1/p')
        [ -n "$loaded" ] && [ -n "$symtab" ] && [ "$((0x$symtab))" -ge "$loaded" ] || fail "$f: .symtab at 0x$symtab, inside what is loaded (to $loaded)"
        said=$($2 --all -W "$f" 2>&1 | grep -iE 'warning|corrupt' | head -3)
        same "$said" "" "what $2 --all says of $f"
    fi
    if command -v "$3" > /dev/null 2>&1; then
        main=$($3 -S "$f" 2> /dev/null | awk '$4 == "main" && $3 == "T" { print $1, $2 }')
        [ -n "$main" ] && [ "${main#* }" != 0000000000000000 ] || fail "$f: main with a size, said $3: '$main'"
        if [ -n "$main" ] && command -v "$4" > /dev/null 2>&1; then
            inside=$(printf '%x' $((0x${main% *} + 4)))
            same "$($4 -f -e "$f" "0x$inside" | head -1)" "main" "the function at 0x$inside, by $4"
        fi
    fi
    if command -v "$5" > /dev/null 2>&1; then
        $5 -d "$f" > "$f.dis" 2> "$f.dis-said"
        same "$(grep -iE 'warning|corrupt' "$f.dis-said" | head -3)" "" "what $5 -d says of $f"
        calls=$(grep -cE "[[:space:]]$6[[:space:]]+[0-9a-f]+ <" "$f.dis")
        [ "$calls" -ge 2 ] || fail "$f: $calls calls to a named address"
        same "$(grep -E "[[:space:]]$6[[:space:]]+[0-9a-f]+ <[^>]*\+0x" "$f.dis" | head -3)" "" "$f: calls to no name's start"
    fi
}
begin the_program_names_its_functions
if [ -n "$here" ]; then
    names_hold "$work/hello" readelf nm addr2line objdump call
    if command -v llvm-readobj > /dev/null 2>&1; then
        same "$(llvm-readobj --all "$work/hello" 2>&1 | grep -iE 'warning|corrupt' | head -3)" "" "what llvm-readobj says of hello"
    fi
    if command -v gdb > /dev/null 2>&1; then
        main=$(nm "$work/hello" 2> /dev/null | awk '$3 == "main" { print $1 }')
        [ -n "$main" ] && gdb -nx -batch -ex "info symbol 0x$(printf '%x' $((0x$main + 4)))" "$work/hello" 2> /dev/null | grep -q '^main + 4 in section .text' || fail "gdb did not name main"
    fi
    # Against the system's linker: every name of ours is one of its, with the same size and kind.
    if [ -x /usr/bin/clang ] && command -v nm > /dev/null 2>&1; then
        for stem in hello tally; do
            defined "$work/own-$stem" nm > "$work/own-$stem.names"
            defined "$work/sys-$stem" nm > "$work/sys-$stem.names"
            [ "$(wc -l < "$work/own-$stem.names")" -ge 5 ] || fail "$stem: only $(wc -l < "$work/own-$stem.names") names"
            same "$(comm -23 "$work/own-$stem.names" "$work/sys-$stem.names" | head -3)" "" "$stem's names the linked build has not"
        done
    fi
fi
# AArch64's, read with the cross tools where they are.
names_hold "$work/hello-a64" aarch64-linux-gnu-readelf aarch64-linux-gnu-nm aarch64-linux-gnu-addr2line aarch64-linux-gnu-objdump bl
end

# RELRO (docs/native-link.md section 12): `.dynamic` and the GOT, which the loader fills before `_start` and nothing writes after, are made read-only by it.
# relro_holds FILE READELF: one `PT_GNU_RELRO`, which covers `.dynamic` and `.got`, ends on a page (the `PT_LOAD`s' alignment: the loader rounds its end down
# to a page, so a part page is left writable), starts in a `PT_LOAD` that is written, and ends at or before `.data` and `.bss`, which the program writes; and
# every name is bound at the start (`BIND_NOW`, `NOW`), so the GOT is whole before the loader takes the right to write it away.
relro_holds() {
    f=$1
    command -v "$2" > /dev/null 2>&1 || return 0
    same "$($2 -lW "$f" | grep -c 'GNU_RELRO')" 1 "$f: GNU_RELRO headers"
    relro=$($2 -lW "$f" | awk '$1 == "GNU_RELRO" { print $3, $6 }')
    page=$($2 -lW "$f" | awk '$1 == "LOAD" { print $NF; exit }')
    [ -n "$relro" ] && [ -n "$page" ] || return 0
    start=$((${relro% *})); stop=$((${relro% *} + ${relro#* }))
    same "$((stop % page))" 0 "$f: where RELRO ends ($stop), in a page of $((page))"
    for s in .dynamic .got; do
        at=$($2 -SW "$f" | awk -v s="$s" '$2 == s { print "0x" $4, "0x" $6 } $3 == s { print "0x" $5, "0x" $7 }' | head -1)
        [ -n "$at" ] || { fail "$f: no $s"; continue; }
        [ "$((${at% *}))" -ge "$start" ] && [ "$((${at% *} + ${at#* }))" -le "$stop" ] || fail "$f: $s at $at, outside RELRO [$start, $stop)"
    done
    for s in .data .bss; do
        at=$($2 -SW "$f" | awk -v s="$s" '$2 == s { print "0x" $4 } $3 == s { print "0x" $5 }' | head -1)
        [ -n "$at" ] && [ "$((at))" -ge "$stop" ] || fail "$f: $s at $at, inside RELRO [$start, $stop)"
    done
    written=$($2 -lW "$f" | awk -v a="$start" '$1 == "LOAD" && $7 == "RW" { print $3, $6 }' | while read -r v m; do
        [ "$((v))" -le "$start" ] && [ "$start" -lt "$((v + m))" ] && echo yes; done)
    same "$written" yes "$f: RELRO starts in a PT_LOAD that is written"
    same "$($2 -dW "$f" | grep -cE '\(FLAGS\) +BIND_NOW|\(FLAGS_1\) +Flags: NOW PIE')" 2 "$f: every name bound at the start"
}
# page_of PID ADDRESS-IN-FILE FILE: the rights of the mapping that holds the address, the program's base read from /proc/PID/maps (its first mapping).
page_of() {
    [ -r "/proc/$1/maps" ] || return 0
    # The program's own mappings, and the ones of no file (a part with no bytes in the file, `.bss` alone since docs/native-link.md section 13, is one).
    awk -v f="$3" '$6 == f || NF == 5 { print $1, $2 }' "/proc/$1/maps" > "$work/maps.$1" 2> /dev/null
    base=$(awk -v f="$3" '$6 == f { print $1; exit }' "/proc/$1/maps" | cut -d- -f1)
    [ -n "$base" ] || return 0
    want=$((0x$base + $2))
    while read -r range rights; do
        lo=$((0x${range%-*})); hi=$((0x${range#*-}))
        [ "$want" -ge "$lo" ] && [ "$want" -lt "$hi" ] && echo "$rights"
    done < "$work/maps.$1"
}
begin the_loader_makes_the_got_read_only
if [ -n "$here" ]; then
    relro_holds "$work/hello" readelf
    [ ! -x "$work/own-tally" ] || relro_holds "$work/own-tally" readelf
    # While it runs: `tally` waits on standard input (a fifo held open), and the pages of its GOT and of its values are read from /proc.
    if [ -r /proc/self/maps ] && [ -x "$work/own-tally" ] && command -v readelf > /dev/null 2>&1; then
        rm -f "$work/tally-in"
        mkfifo "$work/tally-in"
        "$work/own-tally" < "$work/tally-in" > "$work/tally-run.out" 2>&1 &
        pid=$!
        exec 4> "$work/tally-in"
        got=$(readelf -SW "$work/own-tally" | awk '$2 == ".got" { print $4 } $3 == ".got" { print $5 }')
        bss=$(readelf -SW "$work/own-tally" | awk '$2 == ".bss" { print $4 } $3 == ".bss" { print $5 }')
        # The program is started once the fifo is open at both ends, and the loader has taken the right to write away before `main` reads: up to 5 s
        # for both on a slow machine.
        n=0
        while [ "$n" -lt 50 ] && kill -0 "$pid" 2> /dev/null && [ "$(page_of "$pid" "0x$got" "$work/own-tally")" != "r--p" ]; do sleep 0.1; n=$((n + 1)); done
        same "$(page_of "$pid" "0x$got" "$work/own-tally")" "r--p" "the rights of the GOT's page while tally runs"
        same "$(page_of "$pid" "0x$bss" "$work/own-tally")" "rw-p" "the rights of .bss's page while tally runs"
        exec 4>&-
        wait "$pid"
        same "$?" 0 "tally's status"
    fi
fi
# AArch64's, written on any machine, read with the machine's tools and the cross ones.
relro_holds "$work/hello-a64" readelf
relro_holds "$work/hello-a64" aarch64-linux-gnu-readelf
end

# No `--link`, for Linux: the compiler writes the program (section 9.5), the same bytes as `--link own`, with nothing started; `run` and `test` the same.
begin no_link_on_linux_is_own
if [ -n "$here" ]; then
    PATH="$work/empty" "$cancho" build examples/hello.cho --backend native --clang "$work/marker" -o "$work/default-hello" > "$work/default.txt" 2>&1
    same "$?" 0 "the status with no --link ($(head -c 300 "$work/default.txt"))"
    same "$(cmp -s "$work/default-hello" "$work/hello"; echo $?)" 0 "the same bytes as --link own"
    same "$(PATH="$work/empty" "$work/default-hello")" "Hello, world!" "what it printed"
    same "$(cd "$work" && PATH="$work/empty" "$cancho" run "$OLDPWD/examples/hello.cho" --backend native --clang "$work/marker" 2>&1)" "Hello, world!" "what run printed with no --link"
    said=$(PATH="$work/empty" "$cancho" test --std tests/lex/map_test.cho --backend native --clang "$work/marker" 2>&1)
    echo "$said" | grep -q "test result: ok. 5 passed; 0 failed" || fail "test with no --link said: $(echo "$said" | tail -3)"
fi
# AArch64's, named by `--host`, on any machine.
PATH="$work/empty" "$cancho" build examples/hello.cho --host linux-aarch64 --backend native --clang "$work/marker" -o "$work/default-a64" > "$work/default-a64.txt" 2>&1
same "$?" 0 "the status for AArch64 with no --link ($(head -c 300 "$work/default-a64.txt"))"
same "$(cmp -s "$work/default-a64" "$work/hello-a64"; echo $?)" 0 "AArch64's: the same bytes as --link own"
[ ! -e "$work/linker-started" ] || fail "a build with no --link started: $(head -3 "$work/linker-started")"
end

# No `--link`, with `-l` or `-L`, or for macOS: the system's linker, as before, and no refusal. The linker here is `sysmarker`, which fails (status 3);
# where the machine has a linker the build with `-l m` is also made, and runs.
begin no_link_with_a_library_or_for_macos_is_the_system_linker
rm -f "$work/system-linker"
PATH="$work/empty" "$cancho" build examples/hello.cho --host linux --backend native -l m --clang "$work/sysmarker" -o "$work/with-l" > "$work/with-l.txt" 2>&1
same "$?" 3 "the status with -l and no --link (the linker started, and failing): $(head -c 300 "$work/with-l.txt")"
grep -q "with-l.native.o -o $work/with-l -lm\$" "$work/system-linker" 2> /dev/null || fail "with -l, the linker was not started with the library: $(cat "$work/system-linker" 2> /dev/null)"
PATH="$work/empty" "$cancho" build examples/hello.cho --host linux --backend native -L /usr/lib --clang "$work/sysmarker" -o "$work/with-big-l" > /dev/null 2>&1
same "$?" 3 "the status with -L and no --link"
grep -q "with-big-l -L/usr/lib\$" "$work/system-linker" 2> /dev/null || fail "with -L, the linker was not started with the path: $(cat "$work/system-linker" 2> /dev/null)"
PATH="$work/empty" "$cancho" build examples/hello.cho --host darwin --backend native --clang "$work/sysmarker" -o "$work/for-mac" > /dev/null 2>&1
same "$?" 3 "the status for macOS with no --link"
grep -q "for-mac.native.o -o $work/for-mac\$" "$work/system-linker" 2> /dev/null || fail "for macOS, the linker was not started: $(cat "$work/system-linker" 2> /dev/null)"
if [ -n "$here" ] && [ -x /usr/bin/clang ]; then
    "$cancho" build examples/hello.cho --backend native -l m -o "$work/linked-l" > "$work/linked-l.txt" 2>&1
    same "$?" 0 "the status with -l m and a linker ($(head -c 300 "$work/linked-l.txt"))"
    same "$("$work/linked-l")" "Hello, world!" "what the program linked with -l m printed"
fi
end

# `--link system` names the system's linker as before: `build` and `run` start it.
begin link_system_starts_the_linker
rm -f "$work/system-linker"
PATH="$work/empty" "$cancho" build examples/hello.cho --host linux --backend native --link system --clang "$work/sysmarker" -o "$work/sys-asked" > /dev/null 2>&1
same "$?" 3 "the status with --link system (the linker started, and failing)"
grep -q "sys-asked.native.o -o $work/sys-asked\$" "$work/system-linker" 2> /dev/null || fail "with --link system, the linker was not started: $(cat "$work/system-linker" 2> /dev/null)"
PATH="$work/empty" "$cancho" build examples/hello.cho --host linux-aarch64 --backend native --link own --link system --clang "$work/sysmarker" -o "$work/sys-last" > /dev/null 2>&1
same "$?" 3 "the status with --link own --link system (the last counts)"
grep -q "sys-last.native.o -o $work/sys-last\$" "$work/system-linker" 2> /dev/null || fail "with --link own --link system, the linker was not started: $(cat "$work/system-linker" 2> /dev/null)"
if [ -n "$here" ]; then
    (cd "$work" && PATH="$work/empty" "$cancho" run "$OLDPWD/examples/hello.cho" --backend native --link system --clang "$work/sysmarker" > /dev/null 2>&1)
    grep -q "hello.cancho-run" "$work/system-linker" 2> /dev/null || fail "run with --link system did not start the linker: $(cat "$work/system-linker" 2> /dev/null)"
fi
end

begin what_it_cannot_honour_is_refused
own build examples/hello.cho --host linux -l m -o "$work/no-l" > "$work/l.txt" 2>&1
same "$?" 1 "the status with -l"
grep -q 'cannot build this program' "$work/l.txt" || fail "with -l: $(head -c 300 "$work/l.txt")"
grep -q '`--link own` links the C library alone' "$work/l.txt" || fail "with -l, the reason: $(head -c 300 "$work/l.txt")"
own build examples/hello.cho --host linux -L /usr/lib -o "$work/no-l" > /dev/null 2>&1
same "$?" 1 "the status with -L"
own build examples/hello.cho --host darwin -o "$work/no-l" > "$work/mac.txt" 2>&1
same "$?" 1 "the status for macOS"
grep -q 'on macOS the system' "$work/mac.txt" || fail "for macOS: $(head -c 300 "$work/mac.txt")"
own build tests/probes/freestanding.cho --std --target aarch64-none-elf --emit obj -o "$work/no-l" > "$work/bare.txt" 2>&1
same "$?" 1 "the status for no system"
grep -q 'placed by `--layout`' "$work/bare.txt" || fail "for no system: $(head -c 300 "$work/bare.txt")"
own build tests/probes/freestanding.cho --std --target aarch64-none-elf --layout tests/native/asm/virt.layout -o "$work/no-l" > /dev/null 2>&1
same "$?" 1 "the status for no system with --layout"
[ ! -e "$work/no-l" ] || fail "a refused build wrote a file"
# With the LLVM backend, or a word that is not one of the two, it is a bad command line.
PATH="$work/empty" "$cancho" build examples/hello.cho --link own -o "$work/no-l" > "$work/llvm.txt" 2>&1
same "$?" 2 "the status with the LLVM backend"
grep -q 'goes with `--backend native`' "$work/llvm.txt" || fail "with the LLVM backend: $(head -c 300 "$work/llvm.txt")"
PATH="$work/empty" "$cancho" test --std tests/lex/map_test.cho --link own > /dev/null 2>&1
same "$?" 2 "the status of test with the LLVM backend"
PATH="$work/empty" "$cancho" build examples/hello.cho --backend native --link mine -o "$work/no-l" > /dev/null 2>&1
same "$?" 2 "the status with --link mine"
[ ! -e "$work/no-l" ] || fail "a bad command line wrote a file"
end

begin a_file_that_cannot_be_written
own build examples/hello.cho -o "$work/no/such/dir/hello" > "$work/dir.txt" 2>&1
same "$?" 3 "the status"
grep -q 'cannot write the file' "$work/dir.txt" || fail "what it said: $(head -c 300 "$work/dir.txt")"
end

begin no_linker_was_started
[ ! -e "$work/linker-started" ] || fail "started: $(head -3 "$work/linker-started")"
end
