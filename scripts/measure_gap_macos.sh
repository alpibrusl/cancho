#!/bin/sh
# The parts compilers, self, tls and tools of scripts/measure-gap.sh, on macOS on AArch64 (`--host darwin`, N15), run on the machine
# itself: no emulator, so these are the hosted figures of a real AArch64 processor (docs/native-gap.md section 2b).
#
#   scripts/measure_gap_macos.sh LLVM_CANCHO NATIVE_CANCHO TOOLS_DIR WORK [ROUNDS]
#
#   LLVM_CANCHO    the compiler built by clang -O2:      sh scripts/build-standalone.sh --seed --out DIR --rev $(git rev-parse HEAD)
#   NATIVE_CANCHO  the compiler built by its own backend: the same with --backend native
#   TOOLS_DIR      a checkout of cancho-tools (cancho-os's workflow pins TOOLS_REF); WORK is emptied of times and gets a 256 MiB corpus
#
# The clang-built compiler builds every program with each backend. Each part runs ROUNDS times (default 3), the backends in turn and the
# order reversed every other round, and prints a `row:` line with the median, the least and the most. Answers are checked, not only timed:
# the two compilers' objects must be the same, `hash` must give the corpus's SHA-256, and each pair of runs must answer the same.
# Exit status 1 if a build or a run fails or a check does not hold.
set -u
repo=$(cd "$(dirname "$0")/.." && pwd)
CL=$1; NA=$2; tools=$3; work=$4; rounds=${5:-3}
mkdir -p "$work"
echo "machine: $(sysctl -n machdep.cpu.brand_string), macOS $(sw_vers -productVersion), $(clang --version | head -1); cancho $(git -C "$repo" rev-parse --short HEAD); $(date -u)"
host=darwin
order() { if [ $(($1 % 2)) = 1 ]; then echo "llvm native"; else echo "native llvm"; fi; }
now() { python3 -c 'import time; print(time.monotonic())'; }
timed() { name=$1; shift; a=$(now); "$@" > "$work/last.out" 2> "$work/last.err"; st=$?; b=$(now)
  python3 -c "print(round($b - $a, 3))" >> "$work/times.$name"; [ $st = 0 ] || { echo "FAILED $name: $(tail -3 "$work/last.err")"; return 1; }; }
summary() { python3 - "$work/times.$2" "$1" <<'EOF'
import sys, statistics
v = [float(x) for x in open(sys.argv[1]).read().split()]
print("row: %s: median %.3f s (min %.3f, max %.3f), %d rounds" % (sys.argv[2], statistics.median(v), min(v), max(v), len(v)))
EOF
}
bytes() { wc -c < "$1" | tr -d ' '; }
text_of() { size "$1" | awk 'NR == 2 { print $1 }'; }
rm -f "$work"/times.*

VERSION_CHO="$work/version.cho" sh "$repo/scripts/stamp-version.sh" "$(git -C "$repo" rev-parse HEAD)" aarch64-apple-darwin || exit 2
files=
while IFS= read -r name; do
  [ -n "$name" ] || continue
  if [ "$name" = version.cho ]; then files="$files $work/version.cho"; else files="$files $repo/compiler/$name"; fi
done < "$repo/compiler/cancho.files"

echo "== compilers: the compiler, sources to a linked program for $host, by the clang-built compiler with each backend"
r=1; while [ $r -le "$rounds" ]; do for b in $(order $r); do
  # shellcheck disable=SC2086
  timed "build-$b" "$CL" build $files --std --backend $b --host $host -o "$work/cancho-$b" || exit 1
done; r=$((r + 1)); done
summary "build the compiler, --backend llvm (clang -O2)" build-llvm
summary "build the compiler, --backend native" build-native
for b in llvm native; do echo "row: size of the compiler, --backend $b: $(bytes "$work/cancho-$b") bytes, text $(text_of "$work/cancho-$b")"; done

echo "== self: each compiler builds the compiler to an object with --backend native (the same work; only the compiler's own code differs)"
r=1; while [ $r -le "$rounds" ]; do for b in $(order $r); do
  if [ $b = llvm ]; then c=$CL; else c=$NA; fi
  # shellcheck disable=SC2086
  timed "self-$b" "$c" build $files --std --backend native --host $host --emit obj -o "$work/self-$b.o" || exit 1
done; r=$((r + 1)); done
summary "self-build, the clang-built compiler" self-llvm
summary "self-build, the natively built compiler" self-native
cmp -s "$work/self-llvm.o" "$work/self-native.o" && echo "check: the two compilers wrote the same object ($(bytes "$work/self-llvm.o") bytes)" || { echo "CHECK FAILED: the objects differ"; exit 1; }

echo "== tls: tests/programs/tls_prims_bench.cho, nanoseconds a call (the least of 3 of at least 300 ms; the median of the rounds)"
for b in llvm native; do
  "$CL" build --std "$repo/tests/programs/tls_prims_bench.cho" --backend $b --host $host -o "$work/tls-$b" || exit 1
  echo "row: size of tls_prims_bench, --backend $b: $(bytes "$work/tls-$b") bytes, text $(text_of "$work/tls-$b")"
done
r=1; while [ $r -le "$rounds" ]; do for b in $(order $r); do "$work/tls-$b" 300 3 > "$work/tls-$b.$r" || exit 1; done; r=$((r + 1)); done
python3 - "$work" "$rounds" <<'EOF2'
import sys, statistics
work, rounds = sys.argv[1], int(sys.argv[2])
def load(b):
    d = {}
    for r in range(1, rounds + 1):
        for line in open("%s/tls-%s.%d" % (work, b, r)):
            p = line.split()
            if len(p) == 4 and p[0] != "calibrate":
                d.setdefault(p[0], []).append(float(p[2]))
    return {k: statistics.median(v) for k, v in d.items()}
l, n = load("llvm"), load("native")
ratios = []
for k in sorted(l):
    ratios.append(n[k] / l[k])
    print("row: tls %s: llvm %.0f ns, native %.0f ns, ratio %.2f" % (k, l[k], n[k], n[k] / l[k]))
print("row: tls, %d operations: ratio median %.2f, least %.2f, most %.2f" % (len(ratios), statistics.median(ratios), min(ratios), max(ratios)))
EOF2
# each operation alone, a few calls, the same checksum both ways (the whole run's differs: how many calls each makes depends on its speed)
for op in $(awk 'NF == 4 && $1 != "calibrate" { print $1 }' "$work/tls-llvm.1"); do
  a=$("$work/tls-llvm" 1 1 "$op" 4 | grep checksum); b=$("$work/tls-native" 1 1 "$op" 4 | grep checksum)
  [ "$a" = "$b" ] || { echo "CHECK FAILED: tls $op: $a / $b"; exit 1; }
done
echo "check: every TLS operation alone gives the same checksum both ways"

echo "== tools: cancho-tools' hash and seek on 256 MiB"
for t in hash seek; do for b in llvm native; do
  "$CL" build "$tools"/contract/*.cho "$tools"/tools/$t/*.cho "$tools"/generated/$t/*.cho --std --backend $b --host $host -o "$work/$t-$b" || exit 1
  echo "row: size of $t, --backend $b: $(bytes "$work/$t-$b") bytes, text $(text_of "$work/$t-$b")"
done; done
[ -f "$work/corpus.txt" ] || python3 - "$work/corpus.txt" 256 <<'EOF'
import random, sys
words = ["alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta", "theta", "iota", "kappa"]
r, n, size = random.Random(1), 0, int(sys.argv[2]) << 20
with open(sys.argv[1], "w") as f:
    while n < size:
        line = " ".join(r.choice(words) for _ in range(r.randint(1, 12))) + "\n"
        f.write(line); n += len(line)
EOF
echo "corpus: $(bytes "$work/corpus.txt") bytes, sha256 $(shasum -a 256 "$work/corpus.txt" | cut -d' ' -f1)"
# a tool is given its arguments only (measure-gap.sh's `tool`); `seek` ends 1 when nothing matched, as grep does
tool() { case $1 in
    hash) "$work/hash-$2" --root "$work" corpus.txt > "$work/out.hash.$2" ;;
    seek-many) "$work/seek-$2" --root "$work" gamma corpus.txt > "$work/out.seek.$2" ;;
    seek-none) "$work/seek-$2" --root "$work" omega corpus.txt > "$work/out.seek.$2"; [ $? -le 1 ] ;;
  esac; }
for m in hash seek-many seek-none; do
  r=1; while [ $r -le "$rounds" ]; do for b in $(order $r); do timed "$m-$b" tool $m $b || exit 1; done; r=$((r + 1)); done
  t=${m%%-*}
  cmp -s "$work/out.$t.llvm" "$work/out.$t.native" && echo "check: $m, both backends answered the same" || { echo "CHECK FAILED: $m answers differ"; exit 1; }
  summary "$m, --backend llvm" "$m-llvm"; summary "$m, --backend native" "$m-native"
done
want=$(shasum -a 256 "$work/corpus.txt" | cut -d' ' -f1)
grep -q "\"hex\":\"$want\"" "$work/out.hash.native" && echo "check: hash gave the SHA-256 shasum gives" || { echo "CHECK FAILED: hash"; exit 1; }
