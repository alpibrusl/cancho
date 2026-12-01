# native_link_own.sh -- the script of tests/commands/script_tests.cho for `--link own` (docs/native-link.md section 8, issue #917, N16): the native backend's
# object made an executable by the compiler itself (compiler/cliown.cho, compiler/native/dynexe.cho), with no linker started.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# Every build with `--link own` runs with a PATH that has no program in it and is given, as `--clang`, a program that leaves a mark: a linker started by its
# absolute path would leave one. What `--link own` cannot honour is refused by `unsupported-by-backend` (status 1) and writes nothing; a bad command line is
# status 2. The programs run where the machine is Linux on x86-64 or AArch64 (and the AArch64 one under qemu-aarch64 where there is one); elsewhere only the
# refusals are checked. The `-l`/`-L` checks name `--host linux`, since on macOS the host is refused first.
cancho=$1
work=$2
. tests/commands/script_lib.sh
mkdir -p "$work/empty"
printf '#!/bin/sh\necho "$0 $*" >> "%s/linker-started"\nexit 1\n' "$work" > "$work/marker"
chmod +x "$work/marker"
own() { PATH="$work/empty" "$cancho" "$@" --backend native --link own --clang "$work/marker"; }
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
        "$cancho" build "$p" --std --backend native -o "$work/sys-$stem" > /dev/null 2>&1 || fail "$p did not build with the linker"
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
