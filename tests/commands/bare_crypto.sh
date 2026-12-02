# bare_crypto.sh -- the script of tests/commands/script_tests.cho for the library's hashes and AES-GCM on a machine with no system
# (docs/freestanding.md section 9): `hw_sha256()` and `hw_aes_gcm()` answer no there, the instructions behind them trap, and the library
# takes its own paths, with either backend. Where there are a qemu-system-aarch64 and an ld.lld the probe is booted as QEMU's `virt`, on a
# processor model that has the instructions, and its serial line is the judge.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$1
work=$2
. tests/commands/script_lib.sh

# calls_undefined FILE: the names the module FILE calls and does not define, apart from LLVM's own intrinsics, sorted, on one line.
calls_undefined() {
    grep '^define' "$1" | sed 's/^[^@]*@\([A-Za-z0-9_.]*\).*/\1/' | LC_ALL=C sort -u > "$work/defined.txt"
    grep -o 'call [^@]*@[A-Za-z0-9_.]*' "$1" | sed 's/.*@//' | grep -v '^llvm\.' | LC_ALL=C sort -u > "$work/called.txt"
    LC_ALL=C comm -23 "$work/called.txt" "$work/defined.txt" | tr '\n' ' '
}
# answers FILE NAME: what the module FILE's function NAME returns, if it is one `ret i8` (the question written as a constant), else nothing.
answers() { grep -A2 "^define internal i8 @$2() {" "$1" | sed -n 's/^  ret i8 \([0-9]*\)$/\1/p'; }

tls="packages/tls/tls.cho packages/tls/record.cho packages/tls/message.cho packages/tls/slot.cho packages/tls/cident.cho packages/tls/client12.cho packages/tls/client.cho packages/tls/hello.cho packages/tls/identity.cho packages/tls/ticket.cho packages/tls/clientauth.cho packages/tls/server.cho packages/tls/saved.cho packages/x509/verify.cho packages/x509/names.cho packages/x509/x509.cho packages/x509/key.cho"

# The asker: a TLS client in a kernel. Until section 9 `check` refused it (`unsupported-on-target`, packages/tls/server.cho:605).
begin the_tls_client_builds_for_no_system
for b in llvm native; do
    # shellcheck disable=SC2086
    "$cancho" check tests/probes/bare_tls.cho $tls --std --target aarch64-none-elf --backend $b --output json > "$work/tls-$b.json" 2>&1
    same "$(tr -d ' \n' < "$work/tls-$b.json")" '{"refused":[]}' "check, --backend $b"
    # shellcheck disable=SC2086
    if "$cancho" build tests/probes/bare_tls.cho $tls --std --target aarch64-none-elf --backend $b --emit ll -o "$work/tls-$b.ll" > "$work/tls-$b.txt" 2>&1; then
        same "$(calls_undefined "$work/tls-$b.ll")" "" "what the module calls and does not define, --backend $b"
        same "$(answers "$work/tls-$b.ll" cancho_hw_aes_gcm) $(answers "$work/tls-$b.ll" cancho_hw_sha256)" "0 0" "the two questions, --backend $b"
    else
        fail "--emit ll, --backend $b, said: $(head -c 300 "$work/tls-$b.txt")"
    fi
    # shellcheck disable=SC2086
    "$cancho" build tests/probes/bare_tls.cho $tls --std --target aarch64-none-elf --backend $b --emit obj -o "$work/tls-$b.o" > "$work/tlso-$b.txt" 2>&1 \
        || fail "--emit obj, --backend $b, said: $(head -c 300 "$work/tlso-$b.txt")"
done
end

# The probe of the hashes and AES-GCM (tests/probes/bare_crypto.cho): its module for no system answers no to both questions, carries no
# hardware file (no cached answer) and calls nothing but the boot page's foreign function; the module for this machine carries its own
# target's hardware file, as before, and its question.
begin the_questions_answer_no_with_no_system_and_are_asked_on_this_machine
for b in llvm native; do
    if "$cancho" build tests/probes/bare_crypto.cho --std --target aarch64-none-elf --backend $b --emit ll -o "$work/crypto-$b.ll" > "$work/crypto-$b.txt" 2>&1; then
        same "$(calls_undefined "$work/crypto-$b.ll")" "probe_out " "what the module calls and does not define, --backend $b"
        same "$(answers "$work/crypto-$b.ll" cancho_hw_aes_gcm) $(answers "$work/crypto-$b.ll" cancho_hw_sha256)" "0 0" "the two questions, --backend $b"
        same "$(grep -c 'cancho_hw_sha_cache\|cancho_hw_cache' "$work/crypto-$b.ll")" 0 "no answer kept, --backend $b"
    else
        fail "--emit ll, --backend $b, said: $(head -c 300 "$work/crypto-$b.txt")"
    fi
    if "$cancho" build tests/probes/bare_crypto.cho --std --backend $b --emit ll -o "$work/host-$b.ll" > "$work/host-$b.txt" 2>&1; then
        same "$(answers "$work/host-$b.ll" cancho_hw_aes_gcm)$(answers "$work/host-$b.ll" cancho_hw_sha256)" "" "the questions are not constants for this machine, --backend $b"
        same "$(grep -c '^@cancho_hw_sha_cache = ' "$work/host-$b.ll") $(grep -c '^@cancho_hw_cache = ' "$work/host-$b.ll")" "1 1" "the answers kept for this machine, --backend $b"
    else
        fail "--emit ll for this machine, --backend $b, said: $(head -c 300 "$work/host-$b.txt")"
    fi
done
end

# boot ELF NAME [TENTHS]: the probe booted as QEMU's `virt` on a Cortex-A72 (whose model has AES, PMULL and SHA-2), its serial line in
# $work/NAME.serial, until it says `probe ee` or TENTHS tenths of a second (600) have passed.
boot() {
    rm -f "$work/$2.serial"
    (qemu-system-aarch64 -M virt -cpu cortex-a72 -m 1G -display none -nic none -serial "file:$work/$2.serial" -kernel "$1" > /dev/null 2>&1 &
     pid=$!; n=0; while [ $n -lt "${3:-600}" ] && ! grep -q '^probe ee' "$work/$2.serial" 2> /dev/null; do sleep 0.1; n=$((n + 1)); done; sleep 0.5; kill $pid 2> /dev/null; wait $pid 2> /dev/null)
}
seen() { tr '\n' ' ' < "$work/$1.serial" | sed 's/probe //g'; }
# no, no; SHA-256: four vectors, no byte wrong; AES-GCM with a 16- and a 32-byte key: sealed (0), no byte wrong, opened (0), no byte wrong, and with
# a bit changed refused (6, `refused_tag_mismatch`); the end.
line="00 00 00 00 00 00 00 00 00 00 06 00 00 00 00 06 ee "
begin the_librarys_hashes_and_aes_gcm_give_the_right_bytes_with_no_system
if command -v qemu-system-aarch64 > /dev/null 2>&1 && command -v ld.lld > /dev/null 2>&1; then
    clang --target=aarch64-none-elf -c tests/native/asm/virt.S -o "$work/boot.o"
    for b in llvm native; do
        if "$cancho" build tests/probes/bare_crypto.cho --std --target aarch64-none-elf --backend $b --emit obj -o "$work/crypto-$b.o" > "$work/cryptoo-$b.txt" 2>&1; then
            ld.lld -T tests/probes/bare_runs/virt.ld "$work/boot.o" "$work/crypto-$b.o" -o "$work/crypto-$b.elf" > "$work/link-$b.txt" 2>&1 \
                || fail "the link, --backend $b, said: $(head -c 300 "$work/link-$b.txt")"
            boot "$work/crypto-$b.elf" "crypto-$b"
            same "$(seen "crypto-$b")" "$line" "what the probe prints on the serial line, --backend $b"
        else
            fail "--emit obj, --backend $b, said: $(head -c 300 "$work/cryptoo-$b.txt")"
        fi
    done
    # the test can fail: with the question answering yes the library calls `sha256_blocks`, which traps, and the probe stops after the answers
    if [ -f "$work/crypto-llvm.ll" ]; then
        awk '/^define internal i8 @cancho_hw_sha256\(\) \{/ { yes = 1 } yes && /^  ret i8 0$/ { $0 = "  ret i8 1"; yes = 0 } { print }' "$work/crypto-llvm.ll" > "$work/yes.ll"
        if clang --target=aarch64-none-elf -mstrict-align -O2 -Wno-override-module -c "$work/yes.ll" -o "$work/yes.o" > "$work/yes.txt" 2>&1 \
            && ld.lld -T tests/probes/bare_runs/virt.ld "$work/boot.o" "$work/yes.o" -o "$work/yes.elf" >> "$work/yes.txt" 2>&1; then
            boot "$work/yes.elf" yes 50
            same "$(seen yes)" "01 00 " "what the probe prints when the question answers yes"
        else
            fail "the module with the question answering yes did not build: $(head -c 300 "$work/yes.txt")"
        fi
    fi
else
    echo "bare_crypto: no qemu-system-aarch64 or ld.lld here: the probe was built and not booted" >&2
fi
end
