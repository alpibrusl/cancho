# vcs_help.sh -- the help of `cancho vcs` says what the program takes (alpibrusl/cancho#1054). The table of `compiler/clivcshelp.cho` is what the help prints and what decides which words are commands, so this holds the rest to it:
# H1 `cancho vcs`, an unknown word and `--help`; H2 every command listed is taken, and answers `--help`; H3 every option listed is one its command takes, and every option `clivcsopts.cho` reads is listed; H4 `introspect` and
# `skill` carry every command listed, and `skill --output json` carries the text of `skill`; H5 an option that is not one answers the usage of that command.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opts=$(pwd)/compiler/clivcsopts.cho
rm -rf "$2/vcs_help"
mkdir -p "$2/vcs_help/empty"
cd "$2/vcs_help/empty" || exit 1
set -f
out=..

echo "== H1 no command, a word that is none, --help"
"$cancho" vcs > $out/o.txt 2> $out/none.txt; echo "exit $?, $(wc -c < $out/o.txt | tr -d ' ') bytes on standard output"
"$cancho" vcs nothing 2>&1 > $out/o.txt | head -1
"$cancho" vcs nothing > $out/o.txt 2>&1; echo "exit $?"
"$cancho" vcs --help > $out/help.txt; echo "exit $?"
cmp $out/help.txt $out/none.txt && echo "ok no command says the help"
"$cancho" --help | grep -c 'cancho vcs --help'

# One line per command: `WORDS<TAB>ARGUMENTS`, the words being what comes before the first argument.
grep '^    cancho vcs ' $out/help.txt | sed -e 's/^    cancho vcs //' > $out/usages.txt
sed -e 's/ [[(<-].*//' $out/usages.txt > $out/names.txt
echo "commands: $(wc -l < $out/names.txt | tr -d ' ')"

echo "== H2 every command is taken, and answers --help"
cut -d' ' -f1 $out/names.txt | sort -u > $out/words.txt
echo "words: $(wc -l < $out/words.txt | tr -d ' ')"
while read -r word; do
  "$cancho" vcs "$word" < /dev/null > $out/o.txt 2>&1
  grep -q 'has no command\|^usage: cancho (fmt' $out/o.txt && echo "FAILS $word is listed and is not a command"
  "$cancho" vcs "$word" --help > $out/o.txt 2>&1 || echo "FAILS $word --help: exit $?"
  [ "$(grep -c '^    cancho vcs ' $out/o.txt)" = "$(grep -c "^$word\( \|\$\)" $out/names.txt)" ] || echo "FAILS $word --help does not list its commands"
done < $out/words.txt
"$cancho" vcs proposal --help > $out/o.txt; "$cancho" vcs proposal open --help | cmp - $out/o.txt && echo "ok the action of a command answers --help"

echo "== H3 the options"
while read -r usage; do
  word=${usage%% *}
  for option in $(echo "$usage" | grep -o -- '--[a-z][a-z-]*'); do
    "$cancho" vcs "$word" "$option" x < /dev/null > $out/o.txt 2>&1
    grep -q "unknown option" $out/o.txt && echo "FAILS $word does not take $option"
  done
done < $out/usages.txt
echo "options listed: $(grep -o -- '--[a-z][a-z-]*' $out/usages.txt | sort | uniq | wc -l | tr -d ' ')"
grep -o 'equal(key, "--[a-z-]*")' "$opts" | sed -e 's/.*"\(--.*\)".*/\1/' | sort -u | while read -r option; do
  grep -q -- "$option\([]) ]\|\$\)" $out/usages.txt || echo "not listed: $option"
done

echo "== H4 introspect and skill"
"$cancho" introspect --output json > $out/tree.json
"$cancho" introspect --output text > $out/tree.txt
"$cancho" skill > $out/skill.md
while read -r name; do
  grep -qF "\"name\": \"$name\"" $out/tree.json || echo "FAILS introspect --output json omits $name"
  grep -qF "\"name\":\"$name\"" $out/tree.txt || echo "FAILS introspect omits $name"
done < $out/names.txt
while read -r usage; do
  grep -qF -- "- \`cancho vcs $usage\` — " $out/skill.md || echo "FAILS skill omits $usage"
done < $out/usages.txt
said=$("$cancho" skill --output json | sed -n 's/^    "content": "\(.*\)",$/\1/p' | sed -e 's/\\n/\
/g' -e 's/\\"/"/g' -e 's/\\\\/\\/g')
[ "$said" = "$(cat $out/skill.md)" ] && echo "ok skill --output json is the text of skill"
grep -A 100 '"description": "ask for a change to land on a branch"' $out/tree.json | sed -n '1,/"usage"/p'

echo "== H5 an option that is none"
"$cancho" vcs status --bogus 2>&1; echo "exit $?"
