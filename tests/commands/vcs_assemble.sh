# vcs_assemble.sh -- the merged program text of the structural merge (#520, docs/vcs-merge.md section 6, slice 3) on the fixtures of tests/vcs_fixtures/assemble: a
# change and an addition taken together, a conflict, an import in the variant that changes g, and a variant whose module line is not the base's. $1 is the compiler,
# $2 a scratch directory; run from the root of the repository. The transcript is what the driver prints; `vcs_assemble.expected` is it.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
"$cancho" run tests/vcs_fixtures/assemble/driver.cho compiler/vcsassemble.cho compiler/vcsstd.cho compiler/stdorder.cho compiler/stdsource.cho compiler/vcsmerge.cho compiler/ast.cho compiler/coderoom.cho compiler/kinds.cho compiler/lexcore.cho compiler/rules.cho compiler/tables.cho --std
