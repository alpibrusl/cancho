# vcs_dirview.sh -- the view of a directory of files (#520, docs/vcs-merge.md section 6, step 6, the first increment): `selfhost.vcsdirview` on the hand-written views of
# tests/vcs_fixtures/dirview. A: two files joined, each line tagged with its file. B: one name in both files, refused. C: an empty file beside one with two. D: the
# files' keys out of order, the union sorted by key. $1 is the compiler, $2 a scratch directory (unused: the driver writes nothing); run from the root of the
# repository. The transcript shows each NUL of a line as a space, and `vcs_dirview.expected` is it.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
"$cancho" run tests/vcs_fixtures/dirview/driver.cho compiler/vcsdirview.cho compiler/vcsmerge.cho compiler/ast.cho compiler/coderoom.cho compiler/kinds.cho compiler/lexcore.cho compiler/rules.cho compiler/tables.cho --std | tr '\000' ' '
