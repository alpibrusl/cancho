# vcs_merge_cmd.sh -- `cancho vcs merge --base DIR VARIANT... -o OUT` (#520, docs/vcs-merge.md section 6, slice 3, step 3) on the directories of
# tests/vcs_fixtures/merge_cmd, each holding one program file, program.cho: base (the gate's base), five (f changed to 5), uses (h calls f), bool (f and g changed to
# bool), imports (base with an import), two (base and a second file). M1 merges five and uses into OUT and writes it; M2 conflicts on f; M3 is refused gate-failed (rule 3);
# M4 takes the import of the standard library (#986); M5 merges a directory of two
# files (extra.cho holds only a comment, which is not written); M6 is refused bad-argument (OUT is not a directory); M7 is
# refused bad-argument (OUT already holds the file); M8 is refused bad-argument (no variant); M9 merges five and remove (a removal of g and h), and its document lists the
# declaration records (`decls`). $1 is the compiler, $2 a scratch directory; run from the root of the
# repository. The transcript is what the command prints, with the scratch directory named SCRATCH; `vcs_merge_cmd.expected` is it.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_merge_cmd"
mkdir -p "$2/vcs_merge_cmd"
scratch=$(cd "$2/vcs_merge_cmd" && pwd)
out=$scratch/out
mkdir -p "$out"
fx=tests/vcs_fixtures/merge_cmd

scenario() {
  label=$1
  shift
  echo "== $label"
  "$cancho" vcs merge "$@" > "$scratch/o.txt" 2>&1
  code=$?
  sed "s#$scratch#SCRATCH#g" "$scratch/o.txt"
  echo "exit $code"
}

scenario "M1 merged" --base $fx/base -o "$out" $fx/five $fx/uses
echo "== M1 the written file"
cat "$out/program.cho"
scenario "M7 OUT already holds the file" --base $fx/base -o "$out" $fx/five $fx/uses
scenario "M2 conflicts" --base $fx/base -o "$out" $fx/five $fx/bool
scenario "M3 gate-failed" --base $fx/base -o "$out" $fx/bool $fx/uses
mkdir -p "$scratch/out4"
scenario "M4 an import of the standard library" --base $fx/base -o "$scratch/out4" $fx/imports
cat "$scratch/out4/program.cho"
mkdir -p "$scratch/out5"
scenario "M5 two files, one a comment" --base $fx/two -o "$scratch/out5" $fx/five
echo "== M5 the files written"
ls "$scratch/out5"
scenario "M6 OUT is not a directory" --base $fx/base -o "$scratch/nope" $fx/five
scenario "M8 no variant" --base $fx/base -o "$out"
mkdir -p "$scratch/out9"
scenario "M9 two removals and a change, with the declaration records" --base $fx/base -o "$scratch/out9" $fx/five $fx/remove
echo "== M9 the written file"
cat "$scratch/out9/program.cho"
scenario "M10 two files declaring one name" --base tests/vcs_fixtures/merge_files/dup -o "$out" $fx/five

