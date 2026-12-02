# native_dynexe.sh -- the script of tests/commands/script_tests.cho for the executable written with no linker (docs/native-link.md, issue #917, N16).
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
# compiler/native/dynexe.cho makes the ELF relocatable object of the native backend into a program the system's dynamic loader starts against libc.so.6,
# with no linker and no crt1.o. The objects are the kept ones of tests/native/gen (tricky.ll for AArch64 and for x86-64, which were linked by the system's
# linker and run, and printed tests/native/gen/tricky.run), and hello.cho's built here. The executables' bytes are held to sha256 sums on every machine; where
# the machine (or qemu-aarch64 and an AArch64 libc) is, each is run with an empty PATH and must print what the linked build printed.
cancho=$1
work=$2
. tests/commands/script_lib.sh
unhex() { python3 -I -c 'import sys; sys.stdout.buffer.write(bytes.fromhex(open(sys.argv[1]).read()))' "$1"; }
# poke FILE OFFSET VALUE: the byte at OFFSET made VALUE.
poke() { python3 -I -c 'import sys; f = open(sys.argv[1], "r+b"); f.seek(int(sys.argv[2])); f.write(bytes([int(sys.argv[3]) & 255]))' "$1" "$2" "$3"; }
sum() { (sha256sum "$1" 2> /dev/null || shasum -a 256 "$1") | cut -d' ' -f1; }
field() { od -An -tx1 -j"$2" -N"$3" "$1" | tr -d ' \n'; }

begin the_writer_builds
if "$cancho" build tests/native/dynexe_link.cho compiler/native/dynexe.cho compiler/native/dynreach.cho --std -o "$work/link" > "$work/build.txt" 2>&1; then
    :
else
    fail "building the writer said: $(head -c 300 "$work/build.txt")"
fi
end

# The kept objects: the executable's bytes are fixed, and so is what the writer says of each.
begin the_kept_objects_make_the_same_executables
unhex tests/native/gen/tricky-x64.o.hex > "$work/tricky-x64.o"
unhex tests/native/gen/tricky.o.hex > "$work/tricky-a64.o"
"$work/link" "$work/tricky-x64.o" > "$work/tricky-x64" 2> "$work/x64.txt"
same "$?" 0 "the status for x86-64"
same "$(cat "$work/x64.txt")" "ok: imports 2 relative 0 bytes 10584" "what it says for x86-64"
"$work/link" "$work/tricky-a64.o" > "$work/tricky-a64" 2> "$work/a64.txt"
same "$?" 0 "the status for AArch64"
same "$(cat "$work/a64.txt")" "ok: imports 2 relative 0 bytes 9304" "what it says for AArch64"
same "$(field "$work/tricky-x64" 16 4)" "03003e00" "a PIE for x86-64"
same "$(field "$work/tricky-a64" 16 4)" "0300b700" "a PIE for AArch64"
same "$(sum "$work/tricky-x64")" "2795a2bfb1e85acb5ce146b9ffabfb1e32f31196f9a30ab52ab5d83411dbd522" "the bytes for x86-64"
same "$(sum "$work/tricky-a64")" "7e26fd448be36efccad09a59b5adc9e97a75084860250c564346c04cc78a7a95" "the bytes for AArch64"
end

# What the readers of ELF say of the two: nothing but the file (and `readelf`'s name for a version needed, which holds the word `error` in `ferror`).
begin the_readers_take_the_executables
for e in tricky-x64 tricky-a64; do
    for reader in "readelf -a -W" "llvm-readobj --all"; do
        if command -v ${reader%% *} > /dev/null 2>&1; then
            # shellcheck disable=SC2086
            said=$($reader "$work/$e" 2>&1 | grep -iE 'warning|error|corrupt' | head -3)
            same "$said" "" "what $reader says of $e"
        fi
    done
    same "$(python3 -I tests/native/dynexe_check.py "$work/$e")" "ok: 2 names" "the names of $e, by a second reading"
done
end

# One relocation's place moved by a word is another executable: the sums above can fail.
begin a_changed_object_is_another_executable
cp "$work/tricky-x64.o" "$work/moved.o"
# The first relocation of .rela.text: its offset's low byte, plus 4 (still inside .text).
at=$(( $(od -An -tu8 -j40 -N8 "$work/moved.o" | tr -d ' ') + 8 * 64 + 24 ))
at=$(od -An -tu8 -j"$at" -N8 "$work/moved.o" | tr -d ' ')
low=$(od -An -tu1 -j"$at" -N1 "$work/moved.o" | tr -d ' ')
poke "$work/moved.o" "$at" $((low + 4))
"$work/link" "$work/moved.o" > "$work/moved" 2> /dev/null
same "$?" 0 "the status"
[ "$(sum "$work/moved")" != "$(sum "$work/tricky-x64")" ] || fail "the executable did not change"
end

# What is not an object of ours is refused with a reason, never a trap: every beginning of the object, and its bytes changed one at a time.
begin a_damaged_object_is_refused
size=$(wc -c < "$work/tricky-x64.o" | tr -d ' ')
n=0
while [ "$n" -lt "$size" ]; do
    head -c "$n" "$work/tricky-x64.o" > "$work/part.o"
    "$work/link" "$work/part.o" > /dev/null 2> "$work/part.txt"
    status=$?
    [ "$status" = 1 ] || fail "the first $n bytes: status $status"
    grep -q '^refused: ' "$work/part.txt" || fail "the first $n bytes: $(head -c 200 "$work/part.txt")"
    n=$((n + 97))
done
n=0
while [ "$n" -lt "$size" ]; do
    cp "$work/tricky-x64.o" "$work/flip.o"
    poke "$work/flip.o" "$n" 255
    "$work/link" "$work/flip.o" > /dev/null 2> "$work/flip.txt"
    status=$?
    [ "$status" = 0 ] || [ "$status" = 1 ] || fail "byte $n made 255: status $status"
    n=$((n + 13))
done
end

# Where the machine is, the executables run with no PATH and print what the linked build printed; elsewhere the bytes above are the test.
begin the_executables_run_as_the_linked_build_does
chmod +x "$work/tricky-x64" "$work/tricky-a64"
if [ "$(uname -sm)" = "Linux x86_64" ]; then
    (PATH=/nonexistent; "$work/tricky-x64" > "$work/x64.out" 2>&1; echo "status $?" >> "$work/x64.out")
    same "$(cmp -s "$work/x64.out" tests/native/gen/tricky.run; echo $?)" 0 "what tricky printed on x86-64"
fi
a64=
if [ "$(uname -sm)" = "Linux aarch64" ]; then
    a64=" "
elif command -v qemu-aarch64 > /dev/null 2>&1 && [ -e /usr/aarch64-linux-gnu/lib/libc.so.6 ]; then
    a64="qemu-aarch64 -L /usr/aarch64-linux-gnu"
fi
if [ -n "$a64" ]; then
    # shellcheck disable=SC2086
    $a64 "$work/tricky-a64" > "$work/a64.out" 2>&1
    echo "status $?" >> "$work/a64.out"
    same "$(cmp -s "$work/a64.out" tests/native/gen/tricky.run; echo $?)" 0 "what tricky printed on AArch64"
fi
end

# hello.cho, built here by the backend as an object (no clang is started for that), made a program the same way. It called forty of the C library's
# functions until the writer left out what `main` does not reach (docs/native-link.md section 13): two are left, so the table of names is read again of
# tour.cho's program, which calls twenty, so that the hash has buckets that hold more than one.
begin hello_runs_with_no_linker
if [ "$(uname -s)" != Linux ]; then
    :
elif "$cancho" build examples/hello.cho --backend native --emit obj -o "$work/hello.o" > "$work/hello.txt" 2>&1; then
    "$work/link" "$work/hello.o" > "$work/hello" 2> "$work/hello-link.txt"
    same "$?" 0 "the status"
    chmod +x "$work/hello"
    same "$(PATH=/nonexistent "$work/hello")" "Hello, world!" "what it printed"
    same "$(python3 -I tests/native/dynexe_check.py "$work/hello")" "ok: 2 names" "its names, by a second reading"
    if "$cancho" build examples/tour.cho --std --backend native --emit obj -o "$work/tour.o" > "$work/tour.txt" 2>&1; then
        "$work/link" "$work/tour.o" > "$work/tour" 2> /dev/null
        same "$(python3 -I tests/native/dynexe_check.py "$work/tour")" "ok: 20 names" "tour's names, by a second reading"
    else
        fail "building tour.cho said: $(head -c 300 "$work/tour.txt")"
    fi
else
    fail "building hello.cho said: $(head -c 300 "$work/hello.txt")"
fi
end
