# mldsa.sh -- `std.mldsa`'s verification (docs/mldsa.md section 7, slice 1) against the files other people made: NIST's ACVP sigVer samples (tests/vectors/acvp) and Project
# Wycheproof's ML-DSA verify files (tests/vectors/wycheproof). Each check turns a file into lines for tests/programs/mldsa_driver.cho and compares what the driver prints with what
# the file says, line for line; the number of cases is part of what is compared, so a file that lost cases is a red gate. A case a file calls invalid must be refused with the tag of
# its fault. Then every length of every argument, bytes nobody chose, and the module's build for a machine with no system.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$1
work=$2
. tests/commands/script_lib.sh
vec=tests/vectors

# check NAME COUNT: $work/in holds the cases as driver lines and $work/want the answers; there are COUNT of them and the driver gives every one.
check() {
    same "$(wc -l < "$work/in" | tr -d ' ')" "$2" "the cases of $1"
    same "$(wc -l < "$work/want" | tr -d ' ')" "$2" "the answers of $1"
    "$work/driver" < "$work/in" > "$work/got" 2> "$work/err" || fail "the driver stopped on $1: $(head -c 200 "$work/err")"
    if ! cmp -s "$work/got" "$work/want"; then
        n=$(cmp "$work/got" "$work/want" 2>/dev/null | sed 's/.*line //')
        fail "$1: case $n is not what the file says"
    fi
}

# The awk that reads a file of one `"key": "value"` a line (Wycheproof's and ACVP's are): `key` and `val` of the line, a value in lowercase and `-` when it is empty.
json='
    function field() {
        key = ""; val = ""
        if (match($0, /"[A-Za-z]+" *: */) == 0) return 0
        key = substr($0, RSTART + 1); sub(/".*/, "", key)
        val = substr($0, RSTART + RLENGTH); sub(/,? *$/, "", val); gsub(/"/, "", val)
        val = tolower(val); if (val == "") val = "-"
        return 1
    }
    function size(v) { return v == "-" ? 0 : length(v) / 2 }'

# acvp INTERFACE COUNT: the groups of the sigVer prompt for one interface (`external` with `pure`, `internal`, or `mu`: internal with external mu), each case's answer from
# the expected results by its group and case. HashML-DSA (`preHash`) is not built (docs/mldsa.md section 4.1) and is counted, not run.
acvp() {
    gzip -dc "$vec/acvp/ML-DSA-sigVer-prompt.json.gz" | awk -v into="$work/in" -v cases="$work/cases" -v which="$1" "$json"'
        BEGIN { printf "" > into; printf "" > cases }
        field() && key == "tgId" { g = val; set = ""; iface = ""; pre = ""; mu = "" }
        key == "parameterSet" { set = substr(val, 8) }
        key == "signatureInterface" { iface = val }
        key == "preHash" { pre = val }
        key == "externalMu" { mu = val }
        key == "tcId" { open = 1; t = val; pk = ""; m = "-"; c = "-"; s = ""; u = "" }
        key == "pk" { pk = val }
        key == "message" { m = val }
        key == "context" { c = val }
        key == "mu" { u = val }
        key == "signature" { s = val }
        /^ *}/ && open {
            open = 0
            kind = iface == "external" ? (pre == "pure" ? "external" : "prehash") : (mu == "true" ? "mu" : "internal")
            if (kind != which) next
            if (kind == "external") print "V " set " " pk " " m " " c " " s >> into
            if (kind == "internal") print "I " set " " pk " " m " " s >> into
            if (kind == "mu") print "M " set " " pk " " u " " s >> into
            print g " " t >> cases
        }'
    awk -v cases="$work/cases" -v want="$work/want" "$json"'
        BEGIN { printf "" > want }
        field() && key == "tgId" { g = val }
        key == "tcId" { t = val }
        key == "testPassed" { passed[g " " t] = val }
        END { while ((getline line < cases) > 0) print (passed[line] == "true" ? "ok" : "mldsa-bad-signature") >> want }' "$vec/acvp/ML-DSA-sigVer-expectedResults.json"
    check "ACVP sigVer $1" "$2"
}

# wycheproof LEVEL COUNT: a group is a public key, then its cases. An invalid case is refused with the tag of the length that is wrong, or as a bad signature.
wycheproof() {
    gzip -dc "$vec/wycheproof/mldsa_$1_verify_test.json.gz" | awk -v into="$work/in" -v want="$work/want" -v level="$1" "$json"'
        BEGIN { printf "" > into; printf "" > want; pklen = level == 44 ? 1312 : level == 65 ? 1952 : 2592; siglen = level == 44 ? 2420 : level == 65 ? 3309 : 4627 }
        field() && key == "publicKey" { pk = val }
        key == "tcId" { m = "-"; c = "-"; s = "" }
        key == "msg" { m = val }
        key == "ctx" { c = val }
        key == "sig" { s = val }
        key == "result" {
            print "V " level " " pk " " m " " c " " s >> into
            if (val == "valid") print "ok" >> want
            else if (size(pk) != pklen) print "mldsa-key-length" >> want
            else if (size(s) != siglen) print "mldsa-signature-length" >> want
            else if (size(c) > 255) print "mldsa-context-length" >> want
            else print "mldsa-bad-signature" >> want
        }'
    check "Wycheproof ML-DSA-$1" "$2"
}

begin mldsa_gives_every_verdict_of_the_nist_samples
if "$cancho" build tests/programs/mldsa_driver.cho --std -o "$work/driver" > "$work/build.txt" 2>&1; then
    acvp external 45
    acvp internal 45
    acvp mu 45
    gzip -dc "$vec/acvp/ML-DSA-sigVer-prompt.json.gz" | grep -c '"hashAlg"' > "$work/prehash"
    same "$(tr -d ' ' < "$work/prehash")" 45 "the HashML-DSA cases, not run"
else
    fail "mldsa_driver.cho does not build: $(head -c 300 "$work/build.txt")"
fi
end

begin mldsa_gives_every_verdict_of_wycheproof
wycheproof 44 180
wycheproof 65 210
wycheproof 87 241
end

# A hint position written twice is refused (FIPS 204 algorithm 21: positions within a row increase). The files do not
# have it where it matters: at the end of a row, where reading the positions in order still gives the honest hint, so
# only the check of the encoding tells it from the valid signature it was made from. Every valid case of Wycheproof's
# three files, so edited by the driver (`H`), must be refused.
begin mldsa_refuses_a_hint_position_written_twice
for l in 44 65 87; do
    gzip -dc "$vec/wycheproof/mldsa_${l}_verify_test.json.gz" | awk -v level="$l" "$json"'
        field() && key == "publicKey" { pk = val }
        key == "tcId" { m = "-"; c = "-"; s = "" }
        key == "msg" { m = val }
        key == "ctx" { c = val }
        key == "sig" { s = val }
        key == "result" && val == "valid" { print "H " level " " pk " " m " " c " " s }'
done > "$work/in"
"$work/driver" < "$work/in" > "$work/got" 2> "$work/err" || fail "the driver stopped: $(head -c 200 "$work/err")"
same "$(wc -l < "$work/got" | tr -d ' ')" 227 "the valid cases edited"
same "$(grep -c '^mldsa-bad-signature$' "$work/got")" 217 "the edited signatures refused"
same "$(grep -c '^full$' "$work/got")" 10 "hints with no room for one more, not edited"
end

# Lengths 0 to 5,000 of the key and the signature at each level, the other arguments as they should be: every wrong length is refused with its tag before a byte is read, and the
# one right length is read (the bytes are a pattern, so it is refused as a bad signature). A context of 0 to 300 bytes: refused above 255. A mu of 0 to 100: refused but at 64.
begin mldsa_refuses_every_wrong_length_of_every_argument_with_its_tag
awk -v into="$work/in" -v want="$work/want" '
    function bytes(n) { return n == 0 ? "-" : substr(hex, 1, 2 * n) }
    BEGIN {
        while (length(hex) < 10000) hex = hex "00010203040506070809"
        split("44 65 87", levels, " "); split("1312 1952 2592", pks, " "); split("2420 3309 4627", sigs, " ")
        for (v = 1; v <= 3; v++) {
            l = levels[v]; pk = pks[v]; sg = sigs[v]
            for (n = 0; n <= 5000; n++) {
                print "V " l " " bytes(n) " - - " bytes(sg) > into; print (n == pk ? "mldsa-bad-signature" : "mldsa-key-length") > want
                print "V " l " " bytes(pk) " - - " bytes(n) > into; print (n == sg ? "mldsa-bad-signature" : "mldsa-signature-length") > want
            }
            for (n = 0; n <= 300; n++) {
                print "V " l " " bytes(pk) " - " bytes(n) " " bytes(sg) > into; print (n <= 255 ? "mldsa-bad-signature" : "mldsa-context-length") > want
            }
            for (n = 0; n <= 100; n++) {
                print "M " l " " bytes(pk) " " bytes(n) " " bytes(sg) > into; print (n == 64 ? "mldsa-bad-signature" : "mldsa-mu-length") > want
            }
        }
        for (l = 0; l <= 100; l++) {
            if (l == 44 || l == 65 || l == 87) continue
            print "V " l " " bytes(1312) " - - " bytes(2420) > into; print "mldsa-level" > want
        }
    }'
check "the lengths" 31310
for l in 44 65 87; do echo "S $l"; done | "$work/driver" > "$work/got" 2>&1
same "$(cat "$work/got" | tr '\n' ' ')" "mldsa-work-length mldsa-work-length mldsa-work-length mldsa-work-length mldsa-work-length mldsa-work-length mldsa-work-length mldsa-work-length mldsa-work-length " "a work area one word short"
end

# Bytes nobody chose, of the right lengths, 200 at each level: no trap, every one refused as a bad signature, and the work area left zero. A signature whose hint is random is
# nearly always malformed; so 200 more at each level have a well-formed hint (no ones) and a z inside its bound, which reach the end of the verification.
begin mldsa_reaches_no_trap_on_bytes_nobody_chose
awk -v into="$work/in" '
    function rnd(n,   s, i) { s = ""; for (i = 0; i < n; i++) s = s sprintf("%02x", int(rand() * 256)); return s }
    function zeros(n,   s, i) { s = ""; for (i = 0; i < n; i++) s = s "00"; return s }
    BEGIN {
        srand(204)
        split("44 65 87", levels, " "); split("1312 1952 2592", pks, " "); split("2420 3309 4627", sigs, " ")
        split("32 48 64", cts, " "); split("2304 3200 4480", zs, " "); split("84 61 83", hs, " ")
        for (v = 1; v <= 3; v++) {
            for (n = 0; n < 200; n++) {
                print "V " levels[v] " " rnd(pks[v]) " " rnd(int(rand() * 100)) " - " rnd(sigs[v]) > into
                # Every packed value gamma1, which is z = 0: four 18-bit values in 9 bytes at 44, two 20-bit values in 5 above.
                z = ""; pat = v == 1 ? "000002000800200080" : "0000080080"
                while (length(z) < 2 * zs[v]) z = z pat
                print "V " levels[v] " " rnd(pks[v]) " " rnd(int(rand() * 100)) " - " rnd(cts[v]) z zeros(hs[v]) > into
            }
        }
    }'
"$work/driver" < "$work/in" > "$work/got" 2> "$work/err" || fail "the driver stopped: $(head -c 200 "$work/err")"
same "$(wc -l < "$work/got" | tr -d ' ')" 1200 "the answers"
same "$(grep -c '^mldsa-bad-signature$' "$work/got")" 1200 "signatures refused"
same "$(grep -c dirty "$work/got")" 0 "work areas left with something in them"
end

begin mldsa_builds_for_a_machine_with_no_system
if "$cancho" build tests/programs/mldsa_bare.cho --std --target aarch64-none-elf --emit obj -o "$work/bare.o" > "$work/bare.txt" 2>&1; then
    same "$("$cancho" authority tests/programs/mldsa_bare.cho --std 2>&1 | head -1)" "performs nothing" "its authority"
else
    fail "does not build for aarch64-none-elf: $(head -c 300 "$work/bare.txt")"
fi
end
