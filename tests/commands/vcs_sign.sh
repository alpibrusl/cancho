# vcs_sign.sh -- the signed requests of the HTTP remote (#893 slice S4, docs/vcs-http.md section 7.5), over `vcs serve --stdio` and `keys sign-via`.
# G1 the store with no root answers what it answered; G2 a root, and a signed request; G3 the refusals of a request (unsigned, stale, a body changed, a path changed, another key, another root, expired);
# G4 the rights (a read-only attenuation, an attenuation that asks for more, a branch outside the scope); G5 push, pull and clone through the signer; G6 revocation (a token and what was made from it);
# G7 the refusals left the store as it was; G8 the copy of cancho-token is the one that was recorded.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository. The transcript is what this prints.
cancho=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
root=$(pwd)
rm -rf "$2/vcs_sign"
mkdir -p "$2/vcs_sign"
cd "$2/vcs_sign" || exit 1
base=$(pwd)
set -f
AUTH='Ada <ada@example.com>'
mkdir cli srv
n=1
for k in root agent sub other root2; do printf '%064d' $n > "seed_$k"; n=$((n + 1)); done
q() { dir=$1; shift; (cd "$dir" && "$cancho" vcs "$@" > ../quiet.txt 2>&1) || { echo "failed: $dir $*"; cat quiet.txt; }; }
tagof() { sed -n 's/.*"tag": "\(.*\)".*/\1/p'; }
statusof() { sed -n '1s/^HTTP\/1.1 \([0-9]*\).*/\1/p'; }
now_s() { printf '%s' "$1" > "$base/now"; }
now_c() { printf '%s' "$1" > "$base/cnow"; }

(cd cli && "$cancho" vcs init > /dev/null)
(cd srv && "$cancho" vcs init > /dev/null)
for k in root agent sub other root2; do (cd cli && "$cancho" vcs keys new $k --seed-file "$base/seed_$k" 2>&1 | sed -n 's/.*"key": "\(.*\)".*/\1/p' > "$base/pub_$k"); done
pub() { cat "$base/pub_$1"; }

# The server: its store, behind a script that gives a request to `serve --stdio` at the server's clock (the file `now`).
printf '#!/bin/sh\nexec %s vcs serve --stdio --repo %s/srv --time "$(cat %s/now)"\n' "$cancho" "$base" "$base" > via_srv.sh
# The client: a signer with a key and a token, at the client's clock (the file `cnow`).
signer() {
  printf '#!/bin/sh\ncd %s/cli && exec %s vcs keys sign-via --key %s --token %s/%s.tok --time "$(cat %s/cnow)" -- /bin/sh %s/via_srv.sh\n' "$base" "$cancho" "$1" "$base" "$2" "$base" "$base" > "via_$1_$2.sh"
}
now_s 1000
now_c 1000
GET='GET /vcs/v1/refs HTTP/1.1\r\nHost: cancho\r\nContent-Length: 0\r\n\r\n'
ask() { printf "$1" | /bin/sh "$base/$2"; }

echo "== G1 no root: a request with no signature is answered"
ask "$GET" via_srv.sh | statusof

echo "== G2 a root, and a signed request"
(cd srv && "$cancho" vcs keys token-root "$(pub root)" > /dev/null; echo "root: $(wc -c < .cancho/vcs/serve/root | tr -d ' ') bytes")
(cd cli && "$cancho" vcs keys mint --key root --to agent --allow 'read:*,write:*,move-branch:agent-7/*' > ../agent.tok; echo "mint exit $?")
(cd cli && "$cancho" vcs keys mint --key agent --from ../agent.tok --to sub --allow 'read:*' > ../sub.tok; echo "attenuate exit $?")
(cd cli && "$cancho" vcs keys mint --key sub --from ../sub.tok --to other --allow 'write:*' 2>&1 | tagof)
(cd cli && "$cancho" vcs keys mint --key other --from ../sub.tok --to other --allow 'read:*' 2>&1 | tagof)
(cd cli && "$cancho" vcs keys mint --key root2 --to agent --allow 'read:*,write:*' > ../root2.tok; echo "other root exit $?")
(cd cli && "$cancho" vcs keys mint --key root --to agent --allow 'read:*,write:*,move-branch:*' > ../lead.tok)
for pair in agent:agent sub:sub other:agent agent:root2 agent:lead; do signer "${pair%%:*}" "${pair##*:}"; done
echo "unsigned:"; ask "$GET" via_srv.sh | tagof
echo "agent:"; ask "$GET" via_agent_agent.sh | statusof

echo "== G3 the refusals of a request"
echo "unsigned have:"; ask 'POST /vcs/v1/have HTTP/1.1\r\nHost: cancho\r\nContent-Length: 0\r\n\r\n' via_srv.sh | tagof
cat_signed() { (cd cli && "$cancho" vcs keys sign-via --key "$1" --token "$base/$2.tok" --time "$3" -- /bin/cat); }
before=$(find srv/.cancho -type f | sort | xargs cksum | cksum)
now_s 1100
echo "stale (100 s):"; ask "$GET" via_agent_agent.sh | tagof
now_s 1000
echo "future (61 s):"; now_c 1061; ask "$GET" via_agent_agent.sh | tagof; now_c 1000
ZERO=$(printf '%064d' 0)
BODY="POST /vcs/v1/have HTTP/1.1\r\nHost: cancho\r\nContent-Length: 65\r\n\r\n$ZERO\n"
printf "$BODY" | cat_signed agent agent 1000 > signed_have.txt
echo "the same request, signed:"; /bin/sh via_srv.sh < signed_have.txt | statusof
echo "its body changed after signing:"; sed 's/^0000/1111/' signed_have.txt | /bin/sh via_srv.sh | tagof
printf 'POST /vcs/v1/ref?branch=agent-7/x&expect=absent&to=%064d HTTP/1.1\r\nHost: cancho\r\nContent-Length: 0\r\n\r\n' 0 | cat_signed agent agent 1000 > signed_ref.txt
echo "its target changed after signing:"; sed 's#agent-7/x#agent-7/y#' signed_ref.txt | /bin/sh via_srv.sh | tagof
echo "the key of another, with the token:"; printf "$GET" | (cd cli && "$cancho" vcs keys sign-via --key other --token "$base/agent.tok" --time 1000 -- /bin/sh "$base/via_srv.sh") | tagof
echo "a token that does not start at the root:"; ask "$GET" via_agent_root2.sh | tagof
echo "an expired token:"; now_s 3000000000; now_c 3000000000; ask "$GET" via_agent_agent.sh | tagof; now_s 1000; now_c 1000
echo "a request that is not signed over its method (a GET signed, sent as a POST):"; printf "$GET" | cat_signed agent agent 1000 | sed '1s/^GET/POST/' | /bin/sh via_srv.sh | tagof

echo "== G4 the rights"
echo "read-only token reads:"; ask "$GET" via_sub_sub.sh | statusof
echo "read-only token has:"; ask 'POST /vcs/v1/have HTTP/1.1\r\nHost: cancho\r\nContent-Length: 0\r\n\r\n' via_sub_sub.sh | statusof
echo "read-only token writes objects:"; ask 'POST /vcs/v1/objects HTTP/1.1\r\nHost: cancho\r\nContent-Length: 0\r\n\r\n' via_sub_sub.sh | tagof
echo "agent moves main:"; ask "POST /vcs/v1/ref?branch=main&expect=absent&to=$(printf '%064d' 0) HTTP/1.1\r\nHost: cancho\r\nContent-Length: 0\r\n\r\n" via_agent_agent.sh | tagof
echo "agent fetches main:"; ask 'POST /vcs/v1/fetch?branch=main HTTP/1.1\r\nHost: cancho\r\nContent-Length: 0\r\n\r\n' via_agent_agent.sh | statusof
echo "agent moves agent-7/x (past the rights, to the route):"; ask "POST /vcs/v1/ref?branch=agent-7/x&expect=absent&to=$(printf '%064d' 0) HTTP/1.1\r\nHost: cancho\r\nContent-Length: 0\r\n\r\n" via_agent_agent.sh | tagof
after=$(find srv/.cancho -type f | sort | xargs cksum | cksum)
echo "== G7 the store after the refusals"
if [ "$before" = "$after" ]; then echo "unchanged"; else echo "CHANGED"; fi

echo "== G5 push, pull, clone"
mkdir -p w/a
(cd w/a && "$cancho" vcs init > /dev/null && printf 'one\n' > f.txt && "$cancho" vcs record --all --time 100 --author "$AUTH" --intent-prompt base > /dev/null)
VIA="/bin/sh $base/via_agent_agent.sh"
echo "push main:"; (cd w/a && "$cancho" vcs push --via "$VIA" main --output json 2>&1 | tagof)
(cd w/a && "$cancho" vcs branch create agent-7/x > /dev/null 2>&1)
echo "push agent-7/x:"; (cd w/a && "$cancho" vcs push --via "$VIA" agent-7/x --output json 2>&1 | sed -n 's/.*"ok": \(true\|false\).*/ok \1/p;s/.*"tag": "\(.*\)".*/\1/p')
echo "the server's branches:"; (cd srv && "$cancho" vcs branch list 2>&1 | sed -n 's/.*"name": "\(.*\)".*/\1/p')
mkdir w/b
(cd w/b && "$cancho" vcs init > /dev/null)
echo "pull agent-7/x by the read-only token:"; (cd w/b && "$cancho" vcs pull --via "/bin/sh $base/via_sub_sub.sh" agent-7/x --output json 2>&1 | sed -n 's/.*"ok": \(true\|false\).*/ok \1/p;s/.*"tag": "\(.*\)".*/\1/p')
(cd w/a && printf 'two\n' >> f.txt && "$cancho" vcs record --all --time 200 --author "$AUTH" --intent-prompt more > /dev/null 2>&1; "$cancho" vcs branch list > /dev/null 2>&1)
echo "push by the read-only token:"; (cd w/a && "$cancho" vcs push --via "/bin/sh $base/via_sub_sub.sh" main --output json 2>&1 | tagof)
echo "push main by a token that may move any branch:"; (cd w/a && "$cancho" vcs push --via "/bin/sh $base/via_agent_lead.sh" main --output json 2>&1 | sed -n 's/.*"ok": \(true\|false\).*/ok \1/p;s/.*"tag": "\(.*\)".*/\1/p')
echo "clone:"; (cd w && "$cancho" vcs clone --via "$VIA" c1 --output json 2>&1 | sed -n 's/.*"ok": \(true\|false\).*/ok \1/p;s/.*"tag": "\(.*\)".*/\1/p')
echo "a file in the clone:"; ls w/c1 | head -3

echo "== G6 revocation"
echo "before:"; ask "$GET" via_agent_agent.sh | statusof
(cd srv && "$cancho" vcs keys revoke --from ../agent.tok --blocks 1 > /dev/null; echo "revoked lines: $(wc -l < .cancho/vcs/serve/revoked | tr -d ' ')")
echo "the token:"; ask "$GET" via_agent_agent.sh | tagof
echo "the attenuation made from it:"; ask "$GET" via_sub_sub.sh | tagof
echo "another root's token is not revoked (it is not valid):"; ask "$GET" via_agent_root2.sh | tagof

echo "== G8 the copy of cancho-token"
want=38472f60f3c5ad0eede4e1d9f76b2360bbcb2b51d31201673399d109b48ee1a4
got=$(tail -n +3 "$root/compiler/vcstoken.cho" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)
[ "$got" = "$want" ] && echo "the copy is cancho-token e338e60c, less its first line" || echo "the copy differs: $got"
