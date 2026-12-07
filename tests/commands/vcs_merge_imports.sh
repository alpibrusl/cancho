# vcs_merge_imports.sh -- `cancho vcs merge` on programs that import the standard library (#986, docs/vcs-merge.md section 6, step 7) in
# tests/vcs_fixtures/merge_imports. I1: the base imports nothing, one variant adds `import std.bytes;` and a function that uses it, another `import std.crc;`
# and its function: both imports and both functions are taken. I2: the base imports std.bytes, one variant drops the import with its only user, another adds
# a second user: the merged text does not check, gate-failed (rule 14). I3: an import that is not of the library is refused merge-unsupported. I4: a directory
# of two files, each variant adding an import to another file. I5: a dropped import goes, with the blank line after it.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. The transcript is what the command prints, with the scratch directory named
# SCRATCH; `vcs_merge_imports.expected` is it.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_merge_imports"
mkdir -p "$2/vcs_merge_imports"
scratch=$(cd "$2/vcs_merge_imports" && pwd)
fx=tests/vcs_fixtures/merge_imports

scenario() {
  label=$1
  shift
  echo "== $label"
  "$cancho" vcs merge "$@" > "$scratch/o.txt" 2>&1
  code=$?
  sed "s#$scratch#SCRATCH#g" "$scratch/o.txt"
  echo "exit $code"
}

mkdir -p "$scratch/o1" "$scratch/o2" "$scratch/o3" "$scratch/o4" "$scratch/o5"
scenario "I1 two variants, each adding an import and a function that uses it" --base $fx/base -o "$scratch/o1" $fx/bytes $fx/crc
cat "$scratch/o1/program.cho"
scenario "I2 an import dropped by one variant and still used by another" --base $fx/kept -o "$scratch/o2" $fx/dropped $fx/user
echo "-- written $(ls "$scratch/o2" | tr '\n' ' ')"
scenario "I3 an import that is not of the standard library" --base $fx/base -o "$scratch/o3" $fx/foreign
scenario "I4 a directory, an import added to each file" --base $fx/dir_base -o "$scratch/o4" $fx/dir_a $fx/dir_b
for f in "$scratch/o4"/*.cho; do echo "-- written $(basename "$f")"; cat "$f"; done
scenario "I5 an import dropped with its only user" --base $fx/kept -o "$scratch/o5" $fx/dropped
cat "$scratch/o5/program.cho"
