# native_rot32.sh -- the script of tests/commands/script_tests.cho for the 32-bit rotations of the library and the compiler (docs/native-backend.md
# section 34). `std.chacha20.rotl32`, `std.crypto.rotr32`, `std.aes.rotr8` and `rotr16`, and the compiler's `blake3.rotr` and `sha1.rotl` cut their word to
# 32 bits before they rotate it, which proves the rotation to `rotate.cho`; tests/programs/rotations32.cho reaches each once. Built natively, its code has
# 39 rotations of a 32-bit register on each machine (ChaCha20's `quarter` 4, SHA-256's `compress` 10, AES's `mix_columns` 16 and `rotr8` and `rotr16`
# themselves 1 each, BLAKE3's `g` 4, SHA-1's 3), 12 of them in loops the compiler writes twice (docs/loop-versions.md), so 51 in the code, and none with
# `--without rotate`: a helper that no longer cuts its word, or a proof that no longer sees the cut, takes some of them away. Where the machine is Linux on x86-64 it is run too, and answers each primitive's published vector.
# $1 is the compiler, $2 a scratch directory; run from the root of the repository.
cancho=$1
work=$2
. tests/commands/script_lib.sh
files="tests/programs/rotations32.cho compiler/blake3.cho compiler/sha1.cho"
# The bytes of a file, sixteen to a line, written the same way whatever `od` this machine has.
hex() { od -An -v -tx1 "$1" | tr -s ' \n' '\n\n' | grep . | awk '{ printf "%s%s", $0, (NR % 16 == 0 ? "\n" : " ") } END { if (NR % 16) print "" }'; }
# The words of an AArch64 object that are `ror` of a `w` register (`extr` of 32 bits, `0x138`/`0x139`).
a64_rors() { od -An -v -tx4 "$1" | tr -s ' \n' '\n\n' | grep -cE '^13[89]'; }
# The `ror r32, imm8` of an x86-64 object (`c1 /1 ib` with no REX.W before it).
x64_rors() { hex "$1" | tr '\n' ' ' | grep -oE '[0-9a-f]{2} c1 c[89a-f] [0-9a-f]{2}' | grep -vcE '^4[89a-f]'; }

begin the_rotations_of_32_bits_are_one_ror_each_on_aarch64
# shellcheck disable=SC2086
if "$cancho" build --std $files --backend native --host linux-aarch64 --emit obj -o "$work/a64.o" > "$work/a64.txt" 2>&1; then
    same "$(a64_rors "$work/a64.o")" 51 "the rotations"
    # shellcheck disable=SC2086
    "$cancho" build --std $files --backend native --host linux-aarch64 --emit obj --without rotate -o "$work/a64-kept.o" > /dev/null 2>&1
    same "$(a64_rors "$work/a64-kept.o")" 0 "the rotations without the pass"
else
    fail "building for linux-aarch64 said: $(head -c 300 "$work/a64.txt")"
fi
end

begin the_rotations_of_32_bits_are_one_ror_each_on_x86_64
# shellcheck disable=SC2086
if "$cancho" build --std $files --backend native --host linux --emit obj -o "$work/x64.o" > "$work/x64.txt" 2>&1; then
    same "$(x64_rors "$work/x64.o")" 51 "the rotations"
    # shellcheck disable=SC2086
    "$cancho" build --std $files --backend native --host linux --emit obj --without rotate -o "$work/x64-kept.o" > /dev/null 2>&1
    same "$(x64_rors "$work/x64-kept.o")" 0 "the rotations without the pass"
else
    fail "building for linux said: $(head -c 300 "$work/x64.txt")"
fi
end

# RFC 8439 §2.3.2, FIPS 180-4's "abc", SP 800-38A F.5.1 (CTR-AES128, four blocks), FIPS 180-4's "abc" again, and BLAKE3's hash of nothing.
# SHA-256 is the processor's where it has the instructions (`std.crypto.compress_bytes`), so its rotations run only where it does not.
begin the_rotated_code_answers_the_published_vectors
if [ "$(uname -sm)" = "Linux x86_64" ]; then
    # shellcheck disable=SC2086
    if "$cancho" build --std $files --backend native -o "$work/rotations32" > "$work/exe.txt" 2>&1; then
        "$work/rotations32" > "$work/out.txt" 2>&1
        same "$?" 0 "the status"
        same "$(sed -n 1p "$work/out.txt")" "chacha20 10f1e7e4d13b5915500fdd1fa32071c4c7d1f4c733c068030422aa9ac3d46c4ed2826446079faa0914c2d705d98b02a2b5129cd1de164eb9cbd083e8a2503c4e" "ChaCha20's block"
        same "$(sed -n 2p "$work/out.txt")" "sha256 ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" "SHA-256"
        same "$(sed -n 3p "$work/out.txt")" "aes128 874d6191b620e3261bef6864990db6ce9806f66b7970fdff8617187bb9fffdff5ae4df3edbd5d35e5b4f09020db03eab1e031dda2fbe03d1792170a0f3009cee" "AES-128"
        same "$(sed -n 4p "$work/out.txt")" "sha1 a9993e364706816aba3e25717850c26c9cd0d89d" "SHA-1"
        same "$(sed -n 5p "$work/out.txt")" "blake3 af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262" "BLAKE3"
    else
        fail "building natively said: $(head -c 300 "$work/exe.txt")"
    fi
fi
end
