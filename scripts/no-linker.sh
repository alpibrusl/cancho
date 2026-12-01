#!/bin/sh
# A machine, or a PATH, with no linker and no C compiler (docs/native-link.md section 8, issue #917).
#
#   scripts/no-linker.sh DIR            DIR is made to hold a link to every program of the PATH this runs with except the linkers and the C compilers, and
#                                       is then shown to have none of them; prints DIR. For a stage that sets PATH=DIR (the gate's stage native)
#   scripts/no-linker.sh --remove DIR   every linker and C compiler of the PATH, of /usr/bin, /bin and /usr/local/bin is moved into DIR (run as root, on a
#                                       machine that is thrown away: CI's), and the machine is then shown to have none; prints what it moved and what is absent
#
# Status 1 if one of ld, ld.lld, ld.bfd, ld.gold, gcc, cc, c++, clang or clang++ can still be found (or, after --remove, /usr/bin/clang, which the compiler
# starts by that path, still exists).
# The names left out, by their file name: ld and every ld.* (ld.bfd, ld.gold, ld.lld), lld, ld64.lld, gold, wasm-ld and the like; tcc; gcc, cc, c++, g++,
# c89, c99, collect2, clang, clang++ and every versioned or prefixed one of them (gcc-13, clang-18, aarch64-linux-gnu-gcc, x86_64-linux-gnu-ld). A program
# found twice on the PATH is linked once, to the first, as the shell would find it.
set -eu
left_out() {
  case $1 in
    ld|ld.*|*-ld|*-ld.*|*-ld-*|lld|lld-*|ld64*|*.lld|*-lld|gold|*-gold|tcc) return 0 ;;
    gcc|gcc-*|*-gcc|*-gcc-*|cc|*-cc|c++|*-c++|g++|g++-*|*-g++|*-g++-*|c89|c99|c89-gcc|c99-gcc|collect2) return 0 ;;
    clang|clang-*|clang++|clang++-*|*-clang|*-clang-*|*-clang++) return 0 ;;
  esac
  return 1
}
tools="ld ld.lld ld.bfd ld.gold gcc cc c++ clang clang++"
if [ $# -eq 2 ] && [ "$1" = --remove ]; then
  hidden=$2
  mkdir -p "$hidden"
  for p in $(echo "$PATH" | tr ':' ' ') /usr/bin /bin /usr/local/bin; do
    [ -d "$p" ] || continue
    for f in "$p"/*; do
      { [ -e "$f" ] || [ -L "$f" ]; } && [ ! -d "$f" ] || continue
      name=${f##*/}
      left_out "$name" || continue
      mv "$f" "$hidden/$(echo "$p" | tr / _)_$name"
      echo "moved: $f"
    done
  done
  hash -r 2> /dev/null || true
  found=
  for tool in $tools; do
    if command -v "$tool" > /dev/null 2>&1; then found="$found $(command -v "$tool")"; else echo "absent: $tool"; fi
  done
  [ ! -e /usr/bin/clang ] || found="$found /usr/bin/clang"
  [ -z "$found" ] || { echo "no-linker: still on the machine:$found" >&2; exit 1; }
  exit 0
fi
[ $# -eq 1 ] || { echo "usage: no-linker.sh DIR | --remove DIR" >&2; exit 2; }
dir=$1
mkdir -p "$dir"
old_ifs=$IFS
IFS=:
for p in $PATH; do
  IFS=$old_ifs
  [ -d "$p" ] || continue
  for f in "$p"/*; do
    [ -f "$f" ] && [ -x "$f" ] || continue
    name=${f##*/}
    left_out "$name" && continue
    [ -e "$dir/$name" ] || [ -L "$dir/$name" ] || ln -s "$f" "$dir/$name"
  done
done
IFS=$old_ifs
found=
for tool in $tools; do
  if PATH=$dir command -v "$tool" > /dev/null 2>&1; then found="$found $tool"; fi
done
[ -z "$found" ] || { echo "no-linker: still on the PATH made in $dir:$found" >&2; exit 1; }
echo "$dir"
