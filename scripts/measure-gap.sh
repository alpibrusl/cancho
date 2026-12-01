#!/bin/sh
# The measured gap between the native backend and clang -O2 (docs/native-gap.md, issue #854): every number of that document's table,
# with the machine, the date and the command that produced each. Not a test of the gate: it measures, and fails only when a run gives a
# wrong answer (two backends that disagree, a program that does not end as it should).
#
#   scripts/measure-gap.sh --cancho PATH [--machine aarch64|x86-64] [--os DIR --ssh DIR --tools DIR] [--rounds N] [--size MIB] [--work DIR] [--only PART]...
#
#   --cancho PATH  the compiler, built by clang (scripts/build-standalone.sh) for this machine. It builds everything below, and the two
#                  compilers for linux-aarch64 the parts `self` and `walk` compare (one by --backend llvm, one by --backend native)
#   --os DIR       a checkout of cancho-os (its HEAD is copied, the tree is not touched); --ssh, --tools: cancho-ssh and cancho-tools,
#                  at the commits cancho-os's workflow pins (SSH_REF, TOOLS_REF). Without all three, parts `os` and `tools` are skipped
#   --machine M    the processor the programs are built for: aarch64 (the default, as below), or x86-64 (docs/native-x64.md section 14), which
#                  needs Linux on x86-64 and runs every program natively; part `os` is AArch64's only and is skipped for it
#   --rounds N     timed rounds of each part (default 3); the two backends run in turn in every round, the order reversed every other one
#   --size MIB     the file `hash` and `seek` read (default 256)
#   --work DIR     where everything is built and the raw logs kept (default /tmp/measure-gap); emptied first
#   --only PART    run only this part (more than once runs each): compilers, self, walk, tls, tools, os. `compilers` is run whenever
#                  `self` or `walk` is (they need what it builds). Sizes are printed by the parts that build what they measure
#
# Every program is built for linux-aarch64, the one hosted machine the native backend writes code for, by both backends. On Linux on
# AArch64 they run as they are; on another machine (Linux on x86-64) under qemu-aarch64 user mode, and each part also prints the
# figure of the same work done by the x86-64 build (clang -O2, run natively), which is a separate row and not a comparison. cancho-os
# runs in qemu-system-aarch64 on every machine (scripts/measure_gap_os.py). Nothing here can reach a real board: the board's rows
# are "not measured". With --machine x86-64 every program is built for Linux on x86-64 instead (`--host linux`) and run natively, which
# is docs/native-x64.md section 14.4's table.
#
# Needs: clang with the AArch64 target and an AArch64 C library (on x86-64: aarch64-linux-gnu's, and qemu-aarch64); for `os`,
# qemu-system-aarch64, mkfs.fat and mtools, ssh and ssh-keygen; python3. Prints `== PART` headers, `+ COMMAND` before every command
# that is timed or built, and a `row:` line for each figure of the table. Exit status: 0, 1 if a part failed, 2 for a bad call.
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
cancho=
os=
ssh=
tools=
rounds=3
machine=aarch64
size=256
work=/tmp/measure-gap
only=" "
usage="usage: measure-gap.sh --cancho PATH [--machine aarch64|x86-64] [--os DIR --ssh DIR --tools DIR] [--rounds N] [--size MIB] [--work DIR] [--only compilers|self|walk|tls|tools|os]..."
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || { echo "measure-gap: $1 needs a value" >&2; echo "$usage" >&2; exit 2; }
  case $1 in
    --cancho) cancho=$2 ;;
    --os) os=$2 ;;
    --ssh) ssh=$2 ;;
    --tools) tools=$2 ;;
    --rounds) rounds=$2 ;;
    --machine) machine=$2 ;;
    --size) size=$2 ;;
    --work) work=$2 ;;
    --only) only="$only$2 " ;;
    *) echo "measure-gap: no option $1" >&2; echo "$usage" >&2; exit 2 ;;
  esac
  shift 2
done
[ -n "$cancho" ] && [ -x "$cancho" ] || { echo "measure-gap: --cancho names no compiler" >&2; echo "$usage" >&2; exit 2; }
case $rounds$size in ''|*[!0-9]*) echo "measure-gap: --rounds and --size take whole numbers" >&2; exit 2 ;; esac
case $machine in aarch64|x86-64) ;; *) echo "measure-gap: --machine takes aarch64 or x86-64" >&2; exit 2 ;; esac
for p in $only; do
  case $p in compilers|self|walk|tls|tools|os) ;; *) echo "measure-gap: no part called $p" >&2; exit 2 ;; esac
done
cancho=$(cd "$(dirname "$cancho")" && pwd)/$(basename "$cancho")
wanted() { [ "$only" = " " ] || case $only in *" $1 "*) true ;; *) false ;; esac; }
if [ "$only" != " " ] && { wanted self || wanted walk; }; then only="$only compilers "; fi
rm -rf "$work" && mkdir -p "$work" || exit 2
work=$(cd "$work" && pwd)

# The machine, and how a program for linux-aarch64 (or Linux on x86-64, `--host linux`) is linked and run here.
host=linux-aarch64
triple=aarch64-unknown-linux-gnu
if [ "$machine" = x86-64 ]; then
  [ "$(uname -sm)" = "Linux x86_64" ] || { echo "measure-gap: --machine x86-64 runs on Linux on x86-64" >&2; exit 2; }
  host=linux
  triple=x86_64-unknown-linux-gnu
  emu=
  printf '#!/bin/sh\nexec clang "$@"\n' > "$work/a64cc"
  os=
elif [ "$(uname -sm)" = "Linux aarch64" ]; then
  emu=
  printf '#!/bin/sh\nexec clang "$@"\n' > "$work/a64cc"
else
  emu="qemu-aarch64 -L /usr/aarch64-linux-gnu"
  printf '#!/bin/sh\n# clang for linux-aarch64, linked against the cross C library\nexec clang --target=aarch64-linux-gnu -fuse-ld=lld "$@"\n' > "$work/a64cc"
fi
chmod +x "$work/a64cc"
a64cc=$work/a64cc
echo "== the machine"
echo "date: $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
echo "machine: $(uname -srm), $(nproc) cores, $(grep -m1 'model name' /proc/cpuinfo 2>/dev/null | sed 's/.*: //')"
echo "load: $(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null)"
echo "clang: $(clang --version | head -n 1)"
[ -n "$emu" ] && echo "emulator: $(qemu-aarch64 --version | head -n 1) (programs for linux-aarch64 run under it)"
command -v qemu-system-aarch64 > /dev/null && echo "system emulator: $(qemu-system-aarch64 --version | head -n 1)"
echo "compiler: $("$cancho" --version) at $cancho"
echo "cancho: $(git -C "$here" rev-parse HEAD)"
for r in os ssh tools; do
  eval "d=\$$r"
  [ -n "$d" ] && echo "cancho-$r: $(git -C "$d" rev-parse HEAD) ($d)"
done
echo "rounds: $rounds"
echo "programs for: $host"

failed=
# seconds COMMAND...: run it, its output into $work/last.log, and print how many seconds it took (status 1 if it failed)
seconds() {
  t0=$(date +%s.%N)
  "$@" > "$work/last.log" 2>&1
  st=$?
  t1=$(date +%s.%N)
  awk -v a="$t0" -v b="$t1" 'BEGIN { printf "%.2f\n", b - a }'
  return $st
}
# summary NAME FILE: the median, least and most of the numbers in FILE
summary() {
  sort -n "$2" | awk -v n="$1" '{ v[NR] = $1 } END { if (NR == 0) { print "row: " n ": no figure"; exit } m = (NR % 2) ? v[(NR + 1) / 2] : (v[NR / 2] + v[NR / 2 + 1]) / 2; printf "row: %s: median %.2f s (least %.2f, most %.2f; %d runs)\n", n, m, v[1], v[NR], NR }'
}
# timed NAME COMMAND...: time it once, keep the figure under NAME, say it, and stop the part if it failed
timed() {
  name=$1; shift
  echo "+ $*"
  s=$(seconds "$@") || { echo "measure-gap: failed: $*" >&2; tail -n 20 "$work/last.log" >&2; return 1; }
  echo "$s" >> "$work/times.$name"
  echo "  $name: $s s"
}
order() { if [ $(($1 % 2)) = 1 ]; then echo "llvm native"; else echo "native llvm"; fi; }
bytes() { wc -c < "$1" | tr -d ' '; }
text_of() { { llvm-size "$1" 2>/dev/null || size "$1"; } | awk 'NR == 2 { print $1 }'; }

# The compiler's own sources, with version.cho stamped for the machine the programs are for.
VERSION_CHO="$work/version.cho" sh "$here/scripts/stamp-version.sh" "$(git -C "$here" rev-parse HEAD)" "$triple" || exit 2
files=
while IFS= read -r name; do
  [ -n "$name" ] || continue
  if [ "$name" = version.cho ]; then files="$files $work/version.cho"; else files="$files $here/compiler/$name"; fi
done < "$here/compiler/cancho.files"

if wanted compilers; then
  echo "== compilers: the compiler, from its sources to a linked program for $host, by $cancho with each backend (on this machine, not emulated)"
  r=1
  while [ $r -le "$rounds" ]; do
    for b in $(order $r); do
      # shellcheck disable=SC2086
      timed "build-compiler-$b" "$cancho" build $files --std --backend $b --host $host --clang "$a64cc" -o "$work/cancho-$b" || { failed="$failed compilers"; break 2; }
    done
    r=$((r + 1))
  done
  for b in llvm native; do
    summary "the compiler built with --backend $b (sources to program)" "$work/times.build-compiler-$b"
    echo "row: size of the compiler built with --backend $b: $(bytes "$work/cancho-$b") bytes, text $(text_of "$work/cancho-$b")"
  done
  echo "row: size of the compiler built for this machine by clang -O2: $(bytes "$cancho") bytes, text $(text_of "$cancho")"
fi

if wanted self && [ -z "$failed" ]; then
  echo "== self: each compiler for $host builds the compiler to an object with --backend native (the same work, the same object, its own code differs)"
  r=1
  while [ $r -le "$rounds" ]; do
    for b in $(order $r); do
      # shellcheck disable=SC2086
      timed "self-$b" $emu "$work/cancho-$b" build $files --std --backend native --host $host --emit obj -o "$work/self-$b.o" || { failed="$failed self"; break 2; }
    done
    r=$((r + 1))
  done
  cmp -s "$work/self-llvm.o" "$work/self-native.o" || { echo "measure-gap: the two compilers wrote different objects" >&2; failed="$failed self"; }
  summary "self-build to an object, the compiler built by LLVM" "$work/times.self-llvm"
  summary "self-build to an object, the compiler built natively" "$work/times.self-native"
  if [ -n "$emu" ]; then
    # shellcheck disable=SC2086
    timed self-x86 "$cancho" build $files --std --backend native --host $host --emit obj -o "$work/self-x86.o" || failed="$failed self"
    cmp -s "$work/self-x86.o" "$work/self-native.o" || { echo "measure-gap: the x86-64 compiler wrote another object" >&2; failed="$failed self"; }
    summary "the same work by the compiler for this machine (clang -O2, not emulated; a separate row)" "$work/times.self-x86"
  fi
fi

if wanted walk && [ -z "$failed" ]; then
  echo "== walk: stage walk of the gate (tests/run.cho over reject, accept, examples), every program built for $host by one backend and run${emu:+ under qemu-aarch64}"
  "$cancho" build "$here/tests/run.cho" "$here/tests/support/harness.cho" --std -o "$work/fixtures-run" || exit 1
  for b in llvm native; do
    # A `cancho` that builds for linux-aarch64 with backend $b (as stage native's wrapper adds --backend native), and leaves at -o a script that
    # runs the program${emu:+ under the emulator}: the walker runs what it built, by its name.
    mkdir -p "$work/walk-$b/bin"
    {
      echo '#!/bin/sh'
      echo "case \"\$1\" in build|run|test) ;; *) exec \"$cancho\" \"\$@\" ;; esac"
      echo 'out=; prev=; emit=exe'
      echo 'for a in "$@"; do [ "$prev" = -o ] && out=$a; [ "$prev" = --emit ] && emit=$a; prev=$a; done'
      # `--link system` for the native backend: the programs are linked as the LLVM backend's are, as when this was measured (docs/native-link.md 9.5).
      link=; [ "$b" = native ] && link="--link system"
      echo "\"$cancho\" \"\$@\" --backend $b $link --host $host --clang \"$a64cc\" || exit \$?"
      if [ -n "$emu" ]; then
        echo 'if [ "$1" = build ] && [ "$emit" = exe ] && [ -n "$out" ]; then'
        echo "  prog=\"$work/walk-$b/bin/\$(basename \"\$out\").a64\""
        echo "  mv \"\$out\" \"\$prog\" && printf '#!/bin/sh\\nexec $emu \"%s\" \"\$@\"\\n' \"\$prog\" > \"\$out\" && chmod +x \"\$out\""
        echo 'fi'
      fi
    } > "$work/walk-$b/cancho"
    chmod +x "$work/walk-$b/cancho"
  done
  walk() {
    for kind in reject accept examples; do
      rm -rf "$work/walk-$1/cache"
      (cd "$here" && "$work/fixtures-run" "$work/walk-$1/cancho" $kind --selfhost --cache "$work/walk-$1/cache") > "$work/walk-$1/$kind.log" 2>&1
    done
    return 0
  }
  r=1
  while [ $r -le "$rounds" ]; do
    for b in $(order $r); do
      timed "walk-$b" walk $b
    done
    r=$((r + 1))
  done
  for b in llvm native; do
    summary "stage walk, programs by --backend $b" "$work/times.walk-$b"
    for kind in reject accept examples; do
      echo "row: walk $kind, --backend $b: $(grep -h '^ok:' "$work/walk-$b/$kind.log" || echo "$(grep -c "^$kind/[^:]*: " "$work/walk-$b/$kind.log") fixtures failed"), the log $work/walk-$b/$kind.log"
    done
  done
  for kind in reject accept examples; do
    grep -h "^$kind/[^:]*: " "$work/walk-llvm/$kind.log" | sort > "$work/walk-llvm.$kind.fail"
    grep -h "^$kind/[^:]*: " "$work/walk-native/$kind.log" | sort > "$work/walk-native.$kind.fail"
    # Reported, not failed on: a fixture that fails one way only is a row to read (process_group_kill is a race under qemu, docs/native-backend.md
    # 17.8; the exec_spawn_* fixtures run themselves again by name, which here is the emulator's script, and fail both ways).
    cmp -s "$work/walk-llvm.$kind.fail" "$work/walk-native.$kind.fail" ||
      echo "row: walk $kind, failed one way only: $(diff "$work/walk-llvm.$kind.fail" "$work/walk-native.$kind.fail" | sed -n 's/^< /llvm: /p; s/^> /native: /p' | tr '\n' ';')"
  done
fi

if wanted tls; then
  echo "== tls: tests/programs/tls_prims_bench.cho (the primitives tls-perf guards), each line nanoseconds a call, the least of 3 of at least 300 ms"
  for b in llvm native; do
    echo "+ $cancho build --std tests/programs/tls_prims_bench.cho --backend $b --host $host --clang $a64cc -o $work/tls-$b"
    "$cancho" build --std "$here/tests/programs/tls_prims_bench.cho" --backend $b --host $host --clang "$a64cc" -o "$work/tls-$b" || { failed="$failed tls"; }
    echo "row: size of tls_prims_bench, --backend $b: $(bytes "$work/tls-$b") bytes, text $(text_of "$work/tls-$b")"
  done
  r=1
  while [ $r -le "$rounds" ] && [ -f "$work/tls-native" ]; do
    for b in $(order $r); do
      echo "+ $emu $work/tls-$b 300 3"
      # shellcheck disable=SC2086
      $emu "$work/tls-$b" 300 3 > "$work/tls-$b.$r" || failed="$failed tls"
    done
    r=$((r + 1))
  done
  if [ -n "$emu" ]; then
    "$cancho" build --std "$here/tests/programs/tls_prims_bench.cho" -o "$work/tls-x86" && echo "+ $work/tls-x86 300 3" && "$work/tls-x86" 300 3 > "$work/tls-x86.1"
  fi
  # The same answer: every operation run exactly 4 times (`1 1 0 4 0`), so the checksum depends on the work alone, not on how many rounds the clock asked for.
  for b in llvm native x86; do
    [ -f "$work/tls-$b" ] || continue
    if [ $b = x86 ]; then "$work/tls-x86" 1 1 0 4 0; else $emu "$work/tls-$b" 1 1 0 4 0; fi | grep '^checksum' > "$work/tls-$b.sum"
  done
  # (aes128gcm_prepare adds the first byte of the hardware path's table, which a build without the instructions does not make: 28 for 4 calls
  # with them, 0 without. So each checksum is compared less its own build's part of it: since docs/native-ciphers.md the native build for AArch64
  # has the instructions too and the two parts are the same, and since its section 13 so does the native build for x86-64.)
  hw=$($emu "$work/tls-llvm" 1 1 17 4 0 | sed -n 's/^checksum //p')
  hwn=$($emu "$work/tls-native" 1 1 17 4 0 | sed -n 's/^checksum //p')
  want=$(($(sed -n 's/^checksum //p' "$work/tls-llvm.sum") - hw))
  got=$(($(sed -n 's/^checksum //p' "$work/tls-native.sum") - hwn))
  [ "$want" = "$got" ] || { echo "measure-gap: tls: the native checksum is not LLVM's (each less its hardware table's)" >&2; failed="$failed tls"; }
  [ ! -f "$work/tls-x86.sum" ] || cmp -s "$work/tls-llvm.sum" "$work/tls-x86.sum" || { echo "measure-gap: tls: the x86-64 checksum differs" >&2; failed="$failed tls"; }
  echo "row: tls checksum of 4 calls of each operation: LLVM $(cat "$work/tls-llvm.sum") (hardware table $hw), native $(cat "$work/tls-native.sum") (hardware table $hwn)"
  # Each operation's median over the rounds, the ratio native / LLVM, and their geometric mean.
  python3 - "$work" "$rounds" <<'EOF' || failed="$failed tls"
import math, os, statistics, sys
work, rounds = sys.argv[1], int(sys.argv[2])
def rows(name):
    by, sums = {}, set()
    for r in range(1, rounds + 1):
        path = os.path.join(work, "%s.%d" % (name, r))
        if not os.path.exists(path):
            continue
        for line in open(path):
            f = line.split()
            if f and f[0] == "checksum":
                sums.add(f[1])
            elif len(f) == 4:
                by.setdefault(f[0] + "/" + f[1], []).append(int(f[2]))
    return by, sums
l, ls = rows("tls-llvm")
n, ns = rows("tls-native")
x, xs = rows("tls-x86") if os.path.exists(os.path.join(work, "tls-x86.1")) else ({}, set())
# With LLVM, AES-GCM and SHA-256 are the processor's instructions (compiler/runtime/crypto_aarch64_linux.ll). The native backend left
# that file out (docs/native-backend.md 3.3) until docs/native-ciphers.md, and still does for x86-64, where the software paths run. So the
# rows are in three groups: both backends in software; the processor's instructions where the build has them (AES, GHASH, SHA-256, and HMAC
# and HKDF over SHA-256: both on AArch64, LLVM only on x86-64); mixed (ECDSA signing, which hashes with HMAC-SHA-256 beside the arithmetic).
def group(k):
    if k.startswith(("aes128gcm", "sha256", "hmac_sha256", "hkdf_extract_32", "hkdf_expand_label_32", "hkdf_expand_label_prepared_32")):
        return "the processor's AES and SHA-256 instructions where the build has them"
    if k.startswith("ecdsa_p256_sign"):
        return "mixed (ECDSA signing: arithmetic and HMAC-SHA-256)"
    return "both in software"
logs = {}
for k in l:
    if k.startswith("calibrate"):
        continue
    a, b = statistics.median(l[k]), statistics.median(n[k])
    logs.setdefault(group(k), []).append(math.log(b / a))
    xc = " x86-64 %d ns" % statistics.median(x[k]) if k in x else ""
    print("row: tls %s: llvm %d ns (%d..%d), native %d ns (%d..%d), native/llvm %.2f;%s [%s]" % (k, a, min(l[k]), max(l[k]), b, min(n[k]), max(n[k]), b / a, xc, group(k)))
for g, v in logs.items():
    print("row: tls, %s: geometric mean of native/llvm over %d operations %.2f (least %.2f, most %.2f)" % (g, len(v), math.exp(sum(v) / len(v)), math.exp(min(v)), math.exp(max(v))))
EOF
fi

if wanted tools && [ -n "$tools" ]; then
  echo "== tools: cancho-tools' hash and seek on a file of $size MiB (seeded text: lines of 1 to 12 of ten words, as its scripts/toolbench.py makes)"
  for t in hash seek; do
    for b in llvm native; do
      echo "+ $cancho build $tools/contract/*.cho $tools/tools/$t/*.cho $tools/generated/$t/*.cho --std --backend $b --host $host --clang $a64cc -o $work/$t-$b"
      "$cancho" build "$tools"/contract/*.cho "$tools"/tools/$t/*.cho "$tools"/generated/$t/*.cho --std --backend $b --host $host --clang "$a64cc" -o "$work/$t-$b" || failed="$failed tools"
      echo "row: size of $t, --backend $b: $(bytes "$work/$t-$b") bytes, text $(text_of "$work/$t-$b")"
    done
    [ -n "$emu" ] && "$cancho" build "$tools"/contract/*.cho "$tools"/tools/$t/*.cho "$tools"/generated/$t/*.cho --std -o "$work/$t-x86"
  done
  python3 - "$work/corpus.txt" "$size" <<'EOF'
import random, sys
words = ["alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta", "theta", "iota", "kappa"]
r, n, size = random.Random(1), 0, int(sys.argv[2]) << 20
with open(sys.argv[1], "w") as f:
    while n < size:
        line = " ".join(r.choice(words) for _ in range(r.randint(1, 12))) + "\n"
        f.write(line)
        n += len(line)
EOF
  echo "corpus: $(bytes "$work/corpus.txt") bytes, sha256 $(sha256sum "$work/corpus.txt" | cut -d' ' -f1)"
  # tool NAME BACKEND: one run of the tool on the corpus, its answer kept
  tool() {
    case $1 in
      hash) set -- "$2" hash --root "$work" corpus.txt ;;
      seek-many) set -- "$2" seek --root "$work" gamma corpus.txt ;;
      seek-none) set -- "$2" seek --root "$work" omega corpus.txt ;;
    esac
    b=$1; t=$2; shift 2
    if [ "$b" = x86 ]; then "$work/$t-x86" "$@" > "$work/out.$t.$b"; else $emu "$work/$t-$b" "$@" > "$work/out.$t.$b"; fi
  }
  for m in hash seek-many seek-none; do
    r=1
    while [ $r -le "$rounds" ]; do
      for b in $(order $r); do
        timed "$m-$b" tool $m $b || failed="$failed tools"
      done
      r=$((r + 1))
    done
    t=${m%%-*}
    cmp -s "$work/out.$t.llvm" "$work/out.$t.native" || { echo "measure-gap: $m: the backends answered differently" >&2; failed="$failed tools"; }
    summary "$m, --backend llvm" "$work/times.$m-llvm"
    summary "$m, --backend native" "$work/times.$m-native"
    if [ -n "$emu" ]; then
      timed "$m-x86" tool $m x86 && summary "$m, the x86-64 build (clang -O2, not emulated; a separate row)" "$work/times.$m-x86"
    fi
  done
  echo "row: hash answers $(grep -o '"hex":"[0-9a-f]*"' "$work/out.hash.native"); sha256sum says $(sha256sum "$work/corpus.txt" | cut -d' ' -f1)"
fi

if wanted os && [ -n "$os" ] && [ -n "$ssh" ] && [ -n "$tools" ]; then
  echo "== os: cancho-os built by each backend (its own build.sh), then booted in qemu-system-aarch64 (scripts/measure_gap_os.py)"
  mkdir -p "$work/os" && git -C "$os" archive HEAD | tar -x -C "$work/os" || exit 1
  ssh-keygen -q -t ed25519 -N "" -C measure-gap -f "$work/sshkey" || exit 1
  for b in llvm native; do
    echo "+ (cd $work/os && SSH=$ssh TOOLS=$tools COMPILER=$here AUTHORIZED=$work/sshkey.pub CANCHO=$cancho BACKEND=$b ./build.sh)"
    (cd "$work/os" && SSH=$ssh TOOLS=$tools COMPILER=$here AUTHORIZED=$work/sshkey.pub CANCHO=$cancho BACKEND=$b ./build.sh) > "$work/os-build-$b.log" 2>&1 || { tail -n 20 "$work/os-build-$b.log" >&2; failed="$failed os"; continue; }
    mkdir -p "$work/os-$b" && cp "$work/os/build/kernel8.img" "$work/os/build/kernel-virt.elf" "$work/os/build/servos" "$work/os-$b/"
    echo "row: cancho-os kernel8.img, --backend $b: $(bytes "$work/os-$b/kernel8.img") bytes; kernel-virt.elf $(bytes "$work/os-$b/kernel-virt.elf") bytes"
  done
  python3 -c "import random; open('$work/BIG2M.BIN', 'wb').write(random.Random(2).randbytes(2 << 20))"
  mkfs.fat -F 32 -s 1 -C "$work/fat32.img" 65536 > /dev/null && mcopy -i "$work/fat32.img" "$work/BIG2M.BIN" :: || exit 1
  echo "+ python3 scripts/measure_gap_os.py --image llvm=$work/os-llvm --image native=$work/os-native --key $work/sshkey --disk $work/fat32.img --rounds $rounds"
  python3 "$here/scripts/measure_gap_os.py" --image llvm="$work/os-llvm" --image native="$work/os-native" --key "$work/sshkey" --disk "$work/fat32.img" --rounds "$rounds" > "$work/os.log" || failed="$failed os"
  sed 's/^  /row: os, /' "$work/os.log"
  echo "row: the same on a real Raspberry Pi: not measured (needs the board on the serial link: the lines are the same, typed over board/send.py's link instead of QEMU's console)"
fi

echo "== done: $(date -u '+%Y-%m-%d %H:%M:%S UTC'), the raw logs in $work"
[ -z "$failed" ] || { echo "measure-gap: failed:$failed" >&2; exit 1; }
