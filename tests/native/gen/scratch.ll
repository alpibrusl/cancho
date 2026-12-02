; scratch.ll -- the registers x86-64's generator works in (docs/native-backend.md section 32): `rsi`, `r8` and `r9` are given to values now, so each
; path of the generator that once worked in them is taken here while values the allocation put in them (the parameters that arrive there, which meet
; no call) are live across it, and printed after: a long copy of a local's bytes inside a value at an offset, a long zeroing inside a constant with a
; part stored after it, a `mul` of 128 bits, a name's address with an addend of 2^31 or more as the second operand of an instruction, `phi`s that turn
; values round those registers, and the parameters of a function whose result is in memory. scratch.run is what clang's build of it prints.
@f2 = private constant [9 x i8] c"%ld %ld\0A\00"
@f3 = private constant [13 x i8] c"%ld %ld %ld\0A\00"

@table = private global [20 x i64] [i64 1, i64 2, i64 3, i64 4, i64 5, i64 6, i64 7, i64 8, i64 9, i64 10, i64 11, i64 12, i64 13, i64 14, i64 15, i64 16, i64 17, i64 18, i64 19, i64 20]
@dest = private global { i64, [20 x i64], i64 } zeroinitializer
@dest2 = private global { i64, [20 x i64], i64 } zeroinitializer
@far = private global [8 x i8] zeroinitializer
@wx = private global i128 0
@wy = private global i128 0

declare i32 @printf(ptr, ...)

; Six parameters, in `rdi rsi rdx rcx r8 r9`: `a`, `b`, `e` and `f` stay where they arrive across long copies (a load of 160 bytes, a value put
; together of a constant and those bytes at offset 8, a store of 176) and a long zeroing at offset 8 whose last part, at 168, is written after it.
define i64 @copies(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f) {
entry:
  %arr = load [20 x i64], ptr @table
  %s = insertvalue { i64, [20 x i64], i64 } { i64 100, [20 x i64] zeroinitializer, i64 200 }, [20 x i64] %arr, 1
  store { i64, [20 x i64], i64 } %s, ptr @dest
  store { i64, [20 x i64], i64 } { i64 5, [20 x i64] zeroinitializer, i64 7 }, ptr @dest2
  %p1 = getelementptr { i64, [20 x i64], i64 }, ptr @dest, i64 0, i32 1, i64 19
  %x1 = load i64, ptr %p1
  %p2 = getelementptr { i64, [20 x i64], i64 }, ptr @dest, i64 0, i32 2
  %x2 = load i64, ptr %p2
  %p3 = getelementptr { i64, [20 x i64], i64 }, ptr @dest2, i64 0, i32 2
  %x3 = load i64, ptr %p3
  %p4 = getelementptr { i64, [20 x i64], i64 }, ptr @dest2, i64 0, i32 1, i64 3
  %x4 = load i64, ptr %p4
  %t1 = mul i64 %a, 1000003
  %t2 = mul i64 %b, 10007
  %t3 = mul i64 %e, 101
  %t4 = add i64 %t1, %t2
  %t5 = add i64 %t4, %t3
  %t6 = add i64 %t5, %f
  %t7 = mul i64 %x1, 7
  %t8 = add i64 %t7, %x2
  %t9 = mul i64 %x3, 13
  %u1 = add i64 %t6, %t8
  %u2 = add i64 %u1, %t9
  %u3 = add i64 %u2, %x4
  %u4 = add i64 %u3, %c
  %u5 = add i64 %u4, %d
  ret i64 %u5
}

; A `mul` of 128 bits of two numbers made of `a` and `b`, its high and low words taken, while `e` and `f` wait in `r8` and `r9`. The numbers go through
; memory, so that the clean-ups do not see that they were 64 bits and the multiply is `x64gen.wide`'s.
define i64 @wide(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f) {
entry:
  %xa = zext i64 %a to i128
  %ya = zext i64 %b to i128
  store i128 %xa, ptr @wx
  store i128 %ya, ptr @wy
  %x = load i128, ptr @wx
  %y = load i128, ptr @wy
  %p = mul i128 %x, %y
  %h = lshr i128 %p, 64
  %hi = trunc i128 %h to i64
  %lo = trunc i128 %p to i64
  %s1 = mul i64 %e, 31
  %s2 = add i64 %s1, %f
  %s3 = xor i64 %hi, %lo
  %s4 = add i64 %s3, %s2
  %s5 = add i64 %s4, %c
  %s6 = sub i64 %s5, %d
  ret i64 %s6
}

; The address of `@far` plus 3,000,000,000 as an instruction's second operand, which `x64frame.address_of` adds through a register of the generator's
; while the first operand is already in `rax`; `e` and `f` wait in `r8` and `r9`.
define i64 @far_address(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f) {
entry:
  %base = ptrtoint ptr @far to i64
  %k = add i64 %base, %a
  %z = sub i64 %k, ptrtoint (ptr getelementptr (i8, ptr @far, i64 3000000000) to i64)
  %s1 = mul i64 %e, 3
  %s2 = add i64 %s1, %f
  %s3 = add i64 %z, %s2
  %s4 = add i64 %s3, %b
  %s5 = add i64 %s4, %c
  %s6 = add i64 %s5, %d
  ret i64 %s6
}

; Values turned round in a loop with no call, so that the moves of the back edge are cycles of the registers the values were given, and the large address
; given to a `phi` among them.
define i64 @turn(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %i1, %loop ]
  %x = phi i64 [ %a, %entry ], [ %y, %loop ]
  %y = phi i64 [ %b, %entry ], [ %w, %loop ]
  %w = phi i64 [ %e, %entry ], [ %v, %loop ]
  %v = phi i64 [ %f, %entry ], [ %x, %loop ]
  %q = phi i64 [ 0, %entry ], [ ptrtoint (ptr getelementptr (i8, ptr @far, i64 3000000000) to i64), %loop ]
  %i1 = add i64 %i, 1
  %more = icmp slt i64 %i1, 7
  br i1 %more, label %loop, label %done
done:
  %base = ptrtoint ptr @far to i64
  %qd = sub i64 %q, %base
  %r1 = mul i64 %x, 1000
  %r2 = mul i64 %y, 100
  %r3 = mul i64 %w, 10
  %r4 = add i64 %r1, %r2
  %r5 = add i64 %r4, %r3
  %r6 = add i64 %r5, %v
  %r7 = add i64 %r6, %qd
  %r8 = add i64 %r7, %c
  %r9 = add i64 %r8, %d
  ret i64 %r9
}

; A result in memory: the address of it arrives in `rdi` and the six parameters one register later than they are counted (section 32.2).
define { i64, i64, i64 } @three(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f) {
entry:
  %x = mul i64 %a, 100
  %y = add i64 %x, %b
  %z = mul i64 %e, 1000
  %w = add i64 %z, %f
  %s = add i64 %c, %d
  %r0 = insertvalue { i64, i64, i64 } undef, i64 %y, 0
  %r1 = insertvalue { i64, i64, i64 } %r0, i64 %w, 1
  %r2 = insertvalue { i64, i64, i64 } %r1, i64 %s, 2
  ret { i64, i64, i64 } %r2
}

define i32 @main() {
entry:
  %c1 = call i64 @copies(i64 1, i64 2, i64 3, i64 4, i64 5, i64 6)
  %w1 = call i64 @wide(i64 -3, i64 -5, i64 3, i64 4, i64 5, i64 6)
  %a1 = call i64 @far_address(i64 9, i64 2, i64 3, i64 4, i64 5, i64 6)
  %r = call i32 (ptr, ...) @printf(ptr @f3, i64 %c1, i64 %w1, i64 %a1)
  %t1 = call i64 @turn(i64 1, i64 2, i64 3, i64 4, i64 5, i64 6)
  %t = call { i64, i64, i64 } @three(i64 1, i64 2, i64 3, i64 4, i64 5, i64 6)
  %t0 = extractvalue { i64, i64, i64 } %t, 0
  %t2 = extractvalue { i64, i64, i64 } %t, 1
  %t3 = extractvalue { i64, i64, i64 } %t, 2
  %r2 = call i32 (ptr, ...) @printf(ptr @f3, i64 %t0, i64 %t2, i64 %t3)
  %r3 = call i32 (ptr, ...) @printf(ptr @f2, i64 %t1, i64 %c1)
  ret i32 3
}
