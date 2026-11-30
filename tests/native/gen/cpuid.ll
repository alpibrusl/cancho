; cpuid.ll -- values live across calls of functions that ask cpuid (docs/native-ciphers.md section 13.3): cpuid writes rbx, which a callee keeps, so
; x64gen.cpuid keeps it in r10 around the instruction; @leaf keeps no register of its own, so its caller's rbx is the one cpuid would write. The
; answers are the processor's that do not change from one run or core to another (no ebx of leaf 1, which holds the core's number).
@fmt = private constant [17 x i8] c"%ld %ld %ld %ld\0A\00"
declare i32 @printf(ptr, ...)
define internal i64 @ask(i32 %leaf) noinline {
entry:
  %r = call { i32, i32, i32, i32 } asm sideeffect "cpuid", "={ax},={bx},={cx},={dx},{ax},{cx}"(i32 %leaf, i32 0)
  %a = extractvalue { i32, i32, i32, i32 } %r, 0
  %b = extractvalue { i32, i32, i32, i32 } %r, 1
  %c = extractvalue { i32, i32, i32, i32 } %r, 2
  %d = extractvalue { i32, i32, i32, i32 } %r, 3
  %x = xor i32 %a, 0
  %y = xor i32 %c, %d
  %z = xor i32 %x, %y
  %w = zext i32 %z to i64
  ret i64 %w
}
define internal i64 @leaf(i32 %n) noinline {
entry:
  %r = call { i32, i32, i32, i32 } asm sideeffect "cpuid", "={ax},={bx},={cx},={dx},{ax},{cx}"(i32 %n, i32 0)
  %a = extractvalue { i32, i32, i32, i32 } %r, 0
  %w = zext i32 %a to i64
  ret i64 %w
}
define i32 @main(i32 %argc, ptr %argv) {
entry:
  %n = sext i32 %argc to i64
  %v1 = mul i64 %n, 1000003
  %v2 = add i64 %v1, 77
  %v3 = mul i64 %v2, 31
  %v4 = xor i64 %v3, 12345
  %v5 = add i64 %v4, %v1
  %q0 = call i64 @ask(i32 0)
  %q1 = call i64 @ask(i32 1)
  %q7 = call i64 @ask(i32 7)
  %l1 = call i64 @leaf(i32 1)
  %s1 = add i64 %v1, %v2
  %s2 = add i64 %v3, %v4
  %s3 = add i64 %s2, %v5
  %t = xor i64 %q0, %q1
  %u0 = xor i64 %t, %q7
  %u = xor i64 %u0, %l1
  %p = call i32 (ptr, ...) @printf(ptr @fmt, i64 %s1, i64 %s2, i64 %s3, i64 %u)
  ret i32 0
}
