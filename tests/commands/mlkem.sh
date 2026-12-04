# mlkem.sh -- `std.mlkem` (docs/mlkem.md section 6) against the files other people made: NIST's ACVP samples (tests/vectors/acvp), Project Wycheproof's ML-KEM-768 files
# (tests/vectors/wycheproof) and C2SP's CCTV (tests/vectors/cctv), and the accumulated hash in Go's source. Each check turns a file into lines for tests/programs/mlkem_driver.cho and compares what the driver prints with
# what the file says, line for line; the number of cases is part of what is compared, so a file that lost cases is a red gate. A case a file calls invalid must be refused with the
# tag of its fault. Then every length of every argument, bytes nobody chose, and the module's build for a machine with no system.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$1
work=$2
. tests/commands/script_lib.sh
vec=tests/vectors

# check FILE COUNT: $work/in holds FILE's cases as driver lines and $work/want the answers; there are COUNT of them and the driver gives every one.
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

# wycheproof FILE COUNT: a case is its keys up to `result`. A key from a seed, an encapsulation, a decapsulation, by the keys the case has.
wycheproof() {
    awk -v into="$work/in" -v want="$work/want" "$json"'
        BEGIN { printf "" > into; printf "" > want }
        function clean() { seed = ""; ek = ""; m = ""; c = ""; k = "" }
        function emit(line, answer) { print line >> into; print answer >> want }
        field() && key == "tcId" { clean() }
        key == "seed" { seed = val }
        key == "ek" { ek = val }
        key == "m" { m = val }
        key == "c" { c = val }
        key == "K" { k = val }
        key == "result" {
            if (m != "") {
                if (val == "valid") emit("E " ek " " m, c " " k)
                else if (size(ek) != 1184) emit("E " ek " " m, "mlkem-key-length")
                else if (size(m) != 32) emit("E " ek " " m, "mlkem-coins-length")
                else emit("E " ek " " m, "mlkem-key-range")
            } else if (c == "") {
                emit("K " seed, ek)
            } else {
                if (size(seed) == 64) emit("K " seed, ek)
                if (val == "valid") emit("D " seed " " c, k)
                else if (size(seed) != 64) emit("D " seed " " c, "mlkem-seed-length")
                else emit("D " seed " " c, "mlkem-ciphertext-length")
            }
        }' "$vec/wycheproof/$1.json"
    check "$1" "$2"
}

# acvp MODE FUNCTION GROUP COUNT: the ML-KEM-768 cases of one function in the prompt file, and group GROUP of the answers (the answers name a group by its number only).
acvp() {
    awk -v into="$work/in" -v fn="$2" "$json"'
        BEGIN { printf "" > into }
        field() && key == "parameterSet" { set = val; f = "" }
        key == "function" { f = val }
        key == "tcId" { open = 1; d = ""; z = ""; ek = ""; m = "" }
        key == "d" { d = val }
        key == "z" { z = val }
        key == "ek" { ek = val }
        key == "m" { m = val }
        /^ *}/ && open {
            open = 0
            if (set != "ml-kem-768" || f != fn) next
            if (fn == "") print "K " d z >> into
            if (fn == "encapsulation") print "E " ek " " m >> into
            if (fn == "encapsulationkeycheck") print "C " ek >> into
        }' "$vec/acvp/ML-KEM-$1-prompt.json"
    awk -v want="$work/want" -v group="$3" "$json"'
        BEGIN { printf "" > want }
        field() && key == "tgId" { g = val }
        key == "tcId" { open = 1 }
        key == "ek" { ek = val }
        key == "c" { c = val }
        key == "k" { k = val }
        key == "testPassed" { passed = val }
        /^ *}/ && open {
            open = 0
            if (g != group) next
            if (group == 10) print (passed == "true" ? "ok" : "mlkem-key-range") >> want
            else if ("'"$2"'" == "") print ek >> want
            else print c " " k >> want
        }' "$vec/acvp/ML-KEM-$1-expectedResults.json"
    check "ACVP $1 $2" "$4"
}

# cctv FILE: the encapsulation of its `name = value` lines. Its key and its decapsulation are not run: the file's `d` makes its key by the draft of the standard, which did not
# put the rank after `d` (FIPS 203 section 7.1 does), so only what starts from `ek` is the standard's.
cctv() {
    awk -v into="$work/in" -v want="$work/want" '
        $1 == "ek" { ek = $3 } $1 == "m" { m = $3 } $1 == "K" { k = $3 } $1 == "c" { c = $3 }
        END { print "E " ek " " m > into; print c " " k > want }' "$vec/cctv/$1.txt"
    check "$1" 1
}

begin mlkem_gives_every_answer_of_the_nist_samples
if "$cancho" build tests/programs/mlkem_driver.cho --std -o "$work/driver" > "$work/build.txt" 2>&1; then
    acvp keyGen "" 2 25
    acvp encapDecap encapsulation 2 25
    acvp encapDecap encapsulationkeycheck 10 10
else
    fail "mlkem_driver.cho does not build: $(head -c 300 "$work/build.txt")"
fi
end

begin mlkem_gives_every_answer_of_wycheproof_and_refuses_what_it_calls_invalid
wycheproof mlkem_768_keygen_seed_test 100
wycheproof mlkem_768_test 382
wycheproof mlkem_768_encaps_test 265
end

begin mlkem_gives_the_intermediate_and_the_unlucky_ciphertexts_of_cctv
cctv ML-KEM-768-intermediate
cctv ML-KEM-768-unluckysample
end

begin mlkem_refuses_every_key_with_a_coefficient_that_is_not_reduced
gzip -dc "$vec/cctv/ML-KEM-768-modulus.txt.gz" | sed 's/^/C /' > "$work/in"
sed 's/.*/mlkem-key-range/' "$work/in" > "$work/want"
check ML-KEM-768-modulus 780
end

# Go's `TestAccumulated` (src/crypto/mlkem/mlkem_test.go, where the hash is): ten thousand keys, encapsulations and decapsulations of both kinds, from one stream.
begin mlkem_reaches_the_hash_go_publishes_for_ten_thousand_operations_of_each_kind
echo "A 10000" | "$work/driver" > "$work/got" 2>&1
same "$(cat "$work/got")" "8a518cc63da366322a8e7a818c7a0d63483cb3528d34a4cf42f35d5ad73f22fc" "the accumulated hash"
end

# Lengths 0 to 2,500 of each of the five arguments, the other argument of the call as it should be: the one right length is answered, every other is refused with its tag.
begin mlkem_refuses_every_wrong_length_of_every_argument_with_its_tag
awk -v into="$work/in" -v want="$work/want" '
    function bytes(n) { return n == 0 ? "-" : substr(hex, 1, 2 * n) }
    BEGIN {
        while (length(hex) < 5000) hex = hex "00010203040506070809"
        for (n = 0; n <= 2500; n++) {
            print "K " bytes(n) > into; print (n == 64 ? "" : "mlkem-seed-length") > want
            print "E " bytes(n) " " bytes(32) > into; print (n == 1184 ? "" : "mlkem-key-length") > want
            print "E " bytes(1184) " " bytes(n) > into; print (n == 32 ? "" : "mlkem-coins-length") > want
            print "D " bytes(n) " " bytes(1088) > into; print (n == 64 ? "" : "mlkem-seed-length") > want
            print "D " bytes(64) " " bytes(n) > into; print (n == 1088 ? "" : "mlkem-ciphertext-length") > want
        }
    }'
"$work/driver" < "$work/in" > "$work/got" 2> "$work/err" || fail "the driver stopped: $(head -c 200 "$work/err")"
same "$(wc -l < "$work/got" | tr -d ' ')" 12505 "the answers"
# The five that are answered are of the right shape; the rest are the tags.
sed 's/^[0-9a-f ]*$//' "$work/got" > "$work/tags"
cmp -s "$work/tags" "$work/want" || fail "case $(cmp "$work/tags" "$work/want" 2>/dev/null | sed 's/.*line //') has another tag"
same "$(grep -c '^[0-9a-f]' "$work/got")" 5 "the calls that were answered"
echo S | "$work/driver" > "$work/got" 2>&1
same "$(cat "$work/got")" "mlkem-work-length mlkem-work-length mlkem-work-length" "a work area one word short"
end

# Bytes nobody chose, of the right lengths: 300 keys as they come (refused: a coefficient is not reduced in nearly every one), 300 with every coefficient reduced (answered), and
# 300 ciphertexts for a seed (answered: no ciphertext of the right length is refused). No trap, and every answer of the right shape.
begin mlkem_reaches_no_trap_on_bytes_nobody_chose
awk -v into="$work/in" '
    function rnd(n,   s, i) { s = ""; for (i = 0; i < n; i++) s = s sprintf("%02x", int(rand() * 256)); return s }
    # Two coefficients under 3329, as the three bytes that hold them.
    function pair(   a, b) { a = int(rand() * 3329); b = int(rand() * 3329); return sprintf("%02x%02x%02x", a % 256, int(a / 256) + (b % 16) * 16, int(b / 16)) }
    BEGIN {
        srand(203)
        for (n = 0; n < 300; n++) {
            print "E " rnd(1184) " " rnd(32) > into
            key = ""; for (i = 0; i < 384; i++) key = key pair()
            print "E " key rnd(32) " " rnd(32) > into
            print "D " rnd(64) " " rnd(1088) > into
        }
    }'
"$work/driver" < "$work/in" > "$work/got" 2> "$work/err" || fail "the driver stopped: $(head -c 200 "$work/err")"
same "$(grep -c '^mlkem-key-range$' "$work/got")" 300 "keys refused"
# By length and not by a counted pattern: a BSD grep takes no count above 255.
same "$(awk '/^[0-9a-f]+ [0-9a-f]+$/ && length($1) == 2176 && length($2) == 64' "$work/got" | wc -l | tr -d ' ')" 300 "encapsulations answered"
same "$(awk '/^[0-9a-f]+$/ && length($0) == 64' "$work/got" | wc -l | tr -d ' ')" 300 "decapsulations answered"
same "$(grep -c dirty "$work/got")" 0 "work areas left with something in them"
end

begin mlkem_builds_for_a_machine_with_no_system
if "$cancho" build tests/programs/mlkem_bare.cho --std --target aarch64-none-elf --emit obj -o "$work/bare.o" > "$work/bare.txt" 2>&1; then
    same "$("$cancho" authority tests/programs/mlkem_bare.cho --std 2>&1 | head -1)" "performs nothing" "its authority"
else
    fail "does not build for aarch64-none-elf: $(head -c 300 "$work/bare.txt")"
fi
end
