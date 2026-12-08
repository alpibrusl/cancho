# vcs_claims.sh -- the claims of `cancho vcs` (#900, docs/vcs-cli.md section 22): a lease on a name, the ref `claims/NAME`, taken by the ref's compare-and-swap.
# C1 take a free claim; C2 another holder is refused (claim-held) while it is live; C3 the holder takes it again (since is kept); C4 renew; C5 renew by another holder
# (claim-not-held); C6 an expired claim is free for another holder; C7 --force takes a live one; C8 show, and an absent claim; C9 list; C10 release (another's is refused,
# --force and the holder's own succeed); C11 the refusals of the arguments; C12 no other command is stopped by a claim, and `verify` is ok.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. The transcript is what the commands print.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_claims"
mkdir -p "$2/vcs_claims"
cd "$2/vcs_claims" || exit 1
set -f

run() {
  label=$1
  shift
  echo "== $label"
  "$cancho" vcs "$@" --output json > ../vcs_claims.out 2>&1
  code=$?
  cat ../vcs_claims.out
  echo "exit $code"
}
quiet() { "$cancho" vcs "$@" --output json > ../vcs_claims.out 2>&1 || { echo "failed: $*"; cat ../vcs_claims.out; }; }

printf 'x\n' > a.txt
quiet init
quiet record --all --time 50 --author 'Ada <ada@example.com>' --intent-prompt base

run "C1 take a free claim" claim take issue-900 --holder agent-a --ttl 600 --note building --time 1000
run "C2 another holder is refused" claim take issue-900 --holder agent-b --ttl 600 --time 1100
run "C3 the holder takes it again" claim take issue-900 --holder agent-a --ttl 600 --time 1200
run "C4 renew" claim renew issue-900 --holder agent-a --ttl 900 --time 1300
run "C5 renew by another holder" claim renew issue-900 --holder agent-b --ttl 900 --time 1400
run "C6 an expired claim is free" claim take issue-900 --holder agent-b --ttl 100 --time 3000
run "C7 --force takes a live claim" claim take issue-900 --holder agent-a --ttl 100 --time 3050 --force
run "C8 show" claim show issue-900 --time 3060
run "C8 show an absent claim" claim show nothing --time 3060
quiet claim take other --holder agent-c --ttl 60 --time 3000
run "C9 list (other has expired)" claim list --time 3100
run "C10 release by another holder" claim release issue-900 --holder agent-b --time 3100
run "C10 release by the holder" claim release issue-900 --holder agent-a --time 3100
run "C10 release of an absent claim" claim release issue-900 --holder agent-a --time 3100
run "C10 release --force" claim release other --holder person --time 3100 --force
run "C11 no action" claim
run "C11 unknown action" claim steal x
run "C11 bad name" claim take .x --holder a --ttl 5
run "C11 no holder" claim take n --ttl 5
run "C11 bad ttl" claim take n --holder a --ttl 0
run "C11 ttl too long" claim take n --holder a --ttl 9999999
run "C11 note with a newline" claim take n --holder a --ttl 5 --note 'a
b'
run "C11 list with a name" claim list n
run "C11 list when empty" claim list --time 3100
quiet claim take guarded --holder agent-a --ttl 600 --time 4000
printf 'y\n' > a.txt
run "C12 record is not stopped by a claim" record --all --time 4100 --author 'Ada <ada@example.com>' --intent-prompt second
run "C12 verify" verify
