# vcs_proposal_moved.sh -- a proposal whose target moved after it was opened (alpibrusl/cancho#1053, docs/vcs-cli.md section 25.5): it merges after what the refusal and `show` say to do, and only with a decision on the new base.
# V1 two proposals from one base: the first merges, the second is refused and `next` is `replay`; V2 replay, update, decide: it merges; V3 it stays merged when the target moves on; V4 the target moves again between the decision
# and the merge: an acceptance of the old base does not count; V5 a head that descends from where the target went: no update, a new decision; V6 the bytes another signer signs name the new base.
# Every time is given, so every id is the same on every machine. $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
rm -rf "$2/vcs_proposal_moved"
mkdir -p "$2/vcs_proposal_moved/a"
cd "$2/vcs_proposal_moved/a" || exit 1
set -f
AUTH='Ada <ada@example.com>'
PUB=2152f8d19b791d24453242e15f2eab6cb7cffa7b6a5ed30097960e069881db12
printf '4242424242424242424242424242424242424242424242424242424242424242\n' > ../seed.txt

q() { "$cancho" vcs "$@" > ../quiet.txt 2>&1 || { echo "failed: $*"; cat ../quiet.txt; }; }
tip() { "$cancho" vcs log "$1" --limit 1 | sed -n 's/.*"change": "\([0-9a-f]\{64\}\)".*/\1/p' | head -1; }
opened() { "$cancho" vcs proposal open "$@" | sed -n 's/.*"id": "\([0-9a-f]*\)".*/\1/p'; }
# Each name a change is known by, for the transcript: `name` gives the name of the id in $1.
named() { for b in start main one two two2 three three2 four five; do [ "$(tip "$b" 2> /dev/null)" = "$1" ] && { echo "$b"; return; }; done; echo "another"; }
merge() { printf 'merge: '; "$cancho" vcs proposal merge "$1" | sed -n -E 's/.*"(ok|tag)": "?([a-z-]+)"?,?$/\2/p' | tr '\n' ' '; echo; }
show() { "$cancho" vcs proposal show "$1" > ../show.txt; for m in next state; do printf '%s: %s  ' "$m" "$(sed -n "s/^  \"$m\": \"\(.*\)\",*\$/\1/p" ../show.txt)"; done; echo "base: $(named "$(sed -n 's/^  "base": "\(.*\)",*$/\1/p' ../show.txt)")"; }
yes() { q proposal decide "$1" --decision accepted --key owner --time "$2"; }
change() { printf '%s\n' "$2" > "$2.txt"; q record --all --time "$1" --author "$AUTH" --intent-prompt "$2"; }
on() { q switch "$2" --discard; q switch "$1" --create --discard; change "$3" "$1"; q switch main --discard; }

q init
change 100 base
q keys new owner --seed-file ../seed.txt
q branch create start
on one main 200
on two main 210
q proposal require main --approver "$PUB"

echo "== V1 two proposals from one base"
P1=$(opened --target main --head one --time 300)
P2=$(opened --target main --head two --time 310)
yes "$P1" 320
yes "$P2" 330
show "$P2"
merge "$P1"
merge "$P2"
show "$P2"

echo "== V2 replay, update, decide"
q branch create two2 --from main
q replay "$(tip two)" --onto two2 --time 400 --author "$AUTH"
q proposal update "$P2" --head two2 --time 410
show "$P2"
merge "$P2"
yes "$P2" 420
show "$P2"
merge "$P2"
[ "$(tip main)" = "$(tip two2)" ] && echo "main is at the replayed change"
show "$P2"

echo "== V3 the target moves on"
on three main 500
P3=$(opened --target main --head three --time 510)
yes "$P3" 520
merge "$P3"
show "$P2"
"$cancho" vcs proposal decide "$P2" --decision refused --key owner --time 530 | grep '"tag"'

echo "== V4 the target moves between the decision and the merge"
on four main 600
on five main 610
P4=$(opened --target main --head four --time 620)
P5=$(opened --target main --head five --time 630)
yes "$P4" 640
yes "$P5" 650
merge "$P5"
merge "$P4"
yes "$P4" 660
echo "a new decision without a replay:"
merge "$P4"
show "$P4"

echo "== V5 one proposal on top of another: the target goes to where the head comes from"
q switch main --discard
q switch six --create --discard
change 700 six
q switch seven --create
change 710 seven
P6=$(opened --target main --head six --time 720)
P7=$(opened --target main --head seven --time 730)
yes "$P6" 740
yes "$P7" 750
merge "$P6"
merge "$P7"
show "$P7"
yes "$P7" 760
merge "$P7"

echo "== V6 the bytes to sign name the base of now"
on eight main 800
on nine main 810
P8=$(opened --target main --head eight --time 820)
P9=$(opened --target main --head nine --time 830)
yes "$P8" 840
merge "$P8"
q branch create nine2 --from main
q replay "$(tip nine)" --onto nine2 --time 850 --author "$AUTH"
q proposal update "$P9" --head nine2 --time 860
"$cancho" vcs proposal body "$P9" --decision accepted --public "$PUB" --time 870 | grep -c "base.\{5\}$(tip main)"

echo "== verify"
"$cancho" vcs verify | grep -E '"(ok|sound)"'
