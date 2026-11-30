# compile_room.sh -- the room the compiler asks for (alpibrusl/cancho#916): it grows with what the program needs, and `--std` brings only the
# modules of the library the program imports. $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$1
work=$2
. tests/commands/script_lib.sh

# A program whose code needs more room a token than the first the compiler gives (a string literal of 65,536 bytes is one token, and seven
# bytes of the module a byte): written again with more, and built. Before, it was refused at the 200 words a token every program had.
begin a_program_that_outgrows_the_first_room_is_written_again_with_more
python3 - "$work/big_literal.cho" <<'PY'
import sys
lit = "".join("abcdefghijklmnopqrstuvwxyz0123456789"[(i * 7) % 36] for i in range(65536))
open(sys.argv[1], "w").write('edition 6;\n\nfn main(world: World) -> [] int {\n    let Split { io, ffi, fs, heap, args, net, clock, signals } = split(world);\n    release(signals);\n    release(ffi);\n    release(fs);\n    release(heap);\n    release(args);\n    release(net);\n    release(clock);\n    let text = "' + lit + '";\n    release(io);\n    return len(text) % 256;\n}\n')
PY
if "$cancho" build "$work/big_literal.cho" -o "$work/big_literal" > "$work/big.txt" 2>&1; then
    "$work/big_literal"
    same "$?" 0 "what it ends with: 65,536 % 256"
    "$cancho" build "$work/big_literal.cho" --emit ll -o "$work/big_literal.ll" > /dev/null 2>&1
    same "$(grep -c '\[65536 x i8\]' "$work/big_literal.ll")" 1 "the literal is in the module whole"
else
    fail "it was refused: $(head -c 300 "$work/big.txt")"
fi
end

# `--std` and the modules a program imports: a program that imports none of the library builds as it did and pays for none of it; one that
# imports a module that imports others has them all; and the library's own order is kept.
begin std_brings_the_modules_the_program_imports_and_theirs
printf 'edition 6;\n\nfn main(world: World) -> [] int {\n    let Split { io, ffi, fs, heap, args, net, clock, signals } = split(world);\n    release(signals);\n    release(ffi);\n    release(fs);\n    release(heap);\n    release(args);\n    release(net);\n    release(clock);\n    release(io);\n    return 7;\n}\n' > "$work/none.cho"
if "$cancho" build "$work/none.cho" --std -o "$work/none" > "$work/none.txt" 2>&1; then
    "$work/none"
    same "$?" 7 "a program that imports nothing of the library"
else
    fail "with --std and no import: $(head -c 300 "$work/none.txt")"
fi
# a module whose text is a token a word (as the TLS mutants write theirs) imports the same: `import std . buffer ;`
printf 'edition 5 ; module spaced_x ; import std . buffer ; import std . json ; pub fn f ( ) -> [ ] int { return 1 ; }\n' > "$work/spaced.cho"
printf 'edition 6;\nimport spaced_x;\nfn main(world: World) -> [] int {\n    let Split { io, ffi, fs, heap, args, net, clock, signals } = split(world);\n    release(io);\n    release(ffi);\n    release(fs);\n    release(heap);\n    release(args);\n    release(net);\n    release(clock);\n    release(signals);\n    return spaced_x.f();\n}\n' > "$work/usesp.cho"
"$cancho" check "$work/usesp.cho" "$work/spaced.cho" --std > "$work/spaced.txt" 2>&1
same "$?" 0 "imports written a token a word"
# std.json imports std.buffer and std.bytes (at least): a program that imports std.json only is built with them
printf 'edition 6;\nimport std.json;\n\nfn main(world: World) -> [] int {\n    let Split { io, ffi, fs, heap, args, net, clock, signals } = split(world);\n    release(signals);\n    release(ffi);\n    release(fs);\n    release(args);\n    release(net);\n    release(clock);\n    release(io);\n    release(heap);\n    return 3;\n}\n' > "$work/json.cho"
if "$cancho" build "$work/json.cho" --std -o "$work/json" > "$work/json.txt" 2>&1; then
    "$work/json"
    same "$?" 3 "a program that imports std.json, which imports other modules"
else
    fail "with --std and std.json: $(head -c 300 "$work/json.txt")"
fi
end

# A function of 5,000 bindings: more than the first room the tables of one function are given (`ast.room_first`, 4,096 entries), so it is written
# again with twice the room, and built, and it runs (alpibrusl/cancho#916: the tables were sized by the whole program's tokens before).
begin a_function_that_fills_the_first_tables_is_written_again_with_more
python3 - "$work/many_lets.cho" <<'PY'
import sys
lets = "\n".join("    let x%d = %d;" % (i, i % 7) for i in range(5000))
total = " + ".join("x%d" % i for i in range(0, 5000, 50))
open(sys.argv[1], "w").write('edition 6;\n\nfn many() -> [] int {\n' + lets + '\n    return ' + total + ';\n}\n\nfn main(world: World) -> [] int {\n    let Split { io, ffi, fs, heap, args, net, clock, signals } = split(world);\n    release(io);\n    release(ffi);\n    release(fs);\n    release(heap);\n    release(args);\n    release(net);\n    release(clock);\n    release(signals);\n    return many() % 256;\n}\n')
PY
if "$cancho" build "$work/many_lets.cho" -o "$work/many_lets" > "$work/many.txt" 2>&1; then
    "$work/many_lets"
    same "$?" 39 "what it ends with: the sum of every fiftieth binding"
else
    fail "it was refused: $(head -c 300 "$work/many.txt")"
fi
end
