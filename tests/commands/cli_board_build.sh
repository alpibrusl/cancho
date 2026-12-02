# cli_board_build.sh -- the script of tests/commands/script_tests.cho for `compiler/clibuild.cho`: `build` of an image by the native backend, with no `Exec`
# and no `Clock`, the entry a system that lends a program its heap, streams, arguments and files can run (cancho-os's docs/build.md). Built for this machine
# with a `main` of three lines, it must write what `cancho build` writes for the same line, byte for byte, with the same streams and exit status.
# $1 is the compiler, $2 a scratch directory.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
root=$(pwd)
work=$2
cd "$work" || exit 1

# The files: clibuild.cho and every module it imports, followed from the `import selfhost.` lines (as cancho-os's build.sh follows them).
grep -H '^module selfhost\.' "$root"/compiler/*.cho "$root"/compiler/native/*.cho | sed 's/^\(.*\):module selfhost\.\([a-z0-9_]*\);.*/\2 \1/' > modules.txt
files=; todo=clibuild; seen=" "
while [ -n "$todo" ]; do
    set -- $todo; m=$1; shift; todo="$*"
    case "$seen" in *" $m "*) continue ;; esac
    seen="$seen$m "
    f=$(awk -v m="$m" '$1 == m { print $2; exit }' modules.txt)
    [ -n "$f" ] || { echo "FAILS selfhost.$m is not a module of compiler/"; exit 0; }
    files="$files $f"
    todo=$(echo $todo $(sed -n 's/^import selfhost\.\([a-z0-9_]*\).*/\1/p' "$f"))
done
cat > build_main.cho << 'CHO'
import selfhost.clibuild;

fn main(world: World) -> [] int {
    let Split { io, ffi, fs, heap, args } = split(world);
    release(ffi);
    var status = 0;
    borrow mut heap as &!h in {
        borrow mut io as &!i in {
            borrow args as &a in {
                borrow fs as &f in {
                    status = clibuild.run(h, a, f, i);
                }
            }
        }
    }
    release(fs);
    release(args);
    release(heap);
    release(io);
    return status;
}
CHO
if "$cancho" build build_main.cho $files --std -o board > made.txt 2>&1; then echo "ok clibuild builds, with no Exec and no Clock"; else echo "FAILS clibuild builds: $(head -3 made.txt)"; exit 0; fi
# What it performs is what a kernel that lends files to read and to write lends: nothing that starts a program, tells the time or reaches a network.
"$cancho" authority build_main.cho $files --std 2>&1 | sed -n '2,/^never touches/p' | sed '$d' | tr -d ' ' | tr '\n' ' ' > board.row
echo "clibuild performs: $(cat board.row)"

# The probe for no system, its boot page and a layout, as native_image.sh builds them; each build in a directory of its own, the same names.
for d in a b; do
    mkdir -p $d
    cp "$root/tests/probes/freestanding.cho" "$root/tests/native/asm/virt.S" "$root/tests/native/asm/virt.layout" $d/
done
same() { # NAME ARGS...: the two write alike, in a/ and in b/
    name=$1
    shift
    rm -f a/out.img b/out.img
    (cd a && "$cancho" "$@" > ../a.out 2> ../a.err)
    a=$?
    (cd b && ../board "$@" > ../b.out 2> ../b.err)
    b=$?
    if [ "$a" = "$b" ] && cmp -s a.out b.out && cmp -s a.err b.err && { [ ! -f a/out.img ] && [ ! -f b/out.img ] || cmp -s a/out.img b/out.img; }; then
        echo "ok $name (status $a)"
    else
        echo "FAILS $name: status $a and $b"; diff a.err b.err | head -5
    fi
}
line="build freestanding.cho --std --target aarch64-none-elf --backend native --layout virt.layout"
same "the image" $line -o out.img
same "the image, as an executable" $line --emit exe -o out.img
same "the image, with its progress" $line --progress -o out.img
same "a layout not there" build freestanding.cho --std --target aarch64-none-elf --backend native --layout none.layout -o out.img
same "a file not there" build nothere.cho --std --target aarch64-none-elf --backend native --layout virt.layout -o out.img
same "no file" build --target aarch64-none-elf --backend native --layout virt.layout -o out.img
same "an unknown option" build freestanding.cho --frobnicate
# The progress changes nothing that is written; it is lines on the standard output.
(cd a && "$cancho" $line -o plain.img > /dev/null 2>&1 && "$cancho" $line --progress -o said.img > said.txt 2>&1)
if cmp -s a/plain.img a/said.img && [ "$(head -1 a/said.txt)" = 'progress: 0 functions' ]; then echo "ok --progress writes the same image, and says how far it got"; else echo "FAILS --progress: $(head -2 a/said.txt)"; fi
# A path with `..` after `-o` is refused before anything is read (status 2), not handed to an `Fs` that traps on it: a trap here is the kernel's.
(cd b && ../board $line -o ../up.img > ../up.out 2> ../up.err; echo $? > ../up.status)
if [ "$(cat up.status)" = 2 ] && grep -q 'needs a path without' up.err && [ ! -e up.img ]; then echo "ok -o ../up.img is refused"; else echo "FAILS -o ../up.img: status $(cat up.status), $(head -1 up.err)"; fi
# The image is put whole: an old one is replaced, and no temporary is left beside it.
(cd b && echo old > out.img && ../board $line -o out.img > /dev/null 2>&1)
if cmp -s a/plain.img b/out.img && [ ! -e b/out.img.cancho-tmp ]; then echo "ok an image written over an old one, with nothing left beside it"; else echo "FAILS the write over an old image"; ls b; fi
(cd b && echo stale > out.img.cancho-tmp && ../board $line -o out.img > /dev/null 2>&1)
if cmp -s a/plain.img b/out.img && [ ! -e b/out.img.cancho-tmp ]; then echo "ok a temporary left by a write that stopped is taken away"; else echo "FAILS a stale temporary"; ls b; fi
for args in "check freestanding.cho" "build freestanding.cho -o out.img" "$line"; do
    ./board $args > c.out 2> c.err
    echo "$args: status $?, $(head -1 c.err)"
done
