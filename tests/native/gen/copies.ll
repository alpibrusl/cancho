; copies.ll -- a value's copy before its first call (docs/native-backend.md section 31): a parameter and a call's result passed on at the next call in the
; register they were made in and used after it, a straight line of blocks between, and the cases that must have no copy: a call between, the value
; passed again at a later call, a parameter passed after another call, a result in memory, a first call in a loop (a back edge) and after a join, a copy's
; register wanted by nine values before the call, an `i32`; and `double`s (on x86-64 only the third, in `xmm2`, can have one). copies.run is what clang's
; build of it prints.
@f1 = private constant [5 x i8] c"%ld\0A\00"
@f3 = private constant [13 x i8] c"%ld %ld %ld\0A\00"
@fd = private constant [6 x i8] c"%.3f\0A\00"

declare i32 @printf(ptr, ...)

; What the callees do: each answer depends on what it was passed, so that an argument read from a register that no longer holds it prints otherwise.
define i64 @id(i64 %x) {
entry:
  %y = add i64 %x, 1000
  ret i64 %y
}

define i64 @clob(i64 %x) {
entry:
  %y = mul i64 %x, 7
  ret i64 %y
}

define i32 @id32(i32 %x) {
entry:
  %y = add i32 %x, 3
  ret i32 %y
}

define double @dsum(double %a, double %b, double %c) {
entry:
  %s = fadd double %a, %b
  %t = fmul double %s, %c
  ret double %t
}

define void @show(i64 %a, i64 %b, i64 %c) {
entry:
  %r = call i32 (ptr, ...) @printf(ptr @f3, i64 %a, i64 %b, i64 %c)
  ret void
}

; A parameter passed in x0 (rdi) at the first call and used after it: its copy.
define i64 @param(i64 %a) {
entry:
  %c = call i64 @id(i64 %a)
  %d = mul i64 %a, %c
  ret i64 %d
}

; A call's result passed in x0 at the next call and used after it: its copy (AArch64; on x86-64 a result is in rax, which no value has).
define i64 @result(i64 %a) {
entry:
  %r = call i64 @id(i64 %a)
  %c = call i64 @id(i64 %r)
  %d = mul i64 %r, %c
  ret i64 %d
}

; A straight line of blocks, each the only way into the next: the copy goes through them.
define i64 @line(i64 %a) {
entry:
  %b = add i64 %a, 5
  br label %next
next:
  %c = call i64 @id(i64 %a)
  %d = mul i64 %a, %c
  %e = add i64 %d, %b
  ret i64 %e
}

; A call between the result and the call it is passed to: no copy (x0 is the second call's result there).
define i64 @between(i64 %a) {
entry:
  %r = call i64 @id(i64 %a)
  %x = call i64 @clob(i64 11)
  %c = call i64 @id(i64 %r)
  %d = mul i64 %r, %c
  %e = add i64 %d, %x
  ret i64 %e
}

; A parameter passed at the second call of its block, the first having written x0 (rdi): no copy.
define i64 @late(i64 %a) {
entry:
  %x = call i64 @clob(i64 3)
  %c = call i64 @id(i64 %a)
  %d = mul i64 %a, %c
  %e = add i64 %d, %x
  ret i64 %e
}

; A result in memory: on x86-64 its address arrives in rdi and the parameter in rsi, so the parameter has no copy there.
define { i64, i64, i64 } @inmem(i64 %a) {
entry:
  %c = call i64 @id(i64 %a)
  %d = mul i64 %a, %c
  %r1 = insertvalue { i64, i64, i64 } undef, i64 %a, 0
  %r2 = insertvalue { i64, i64, i64 } %r1, i64 %c, 1
  %r3 = insertvalue { i64, i64, i64 } %r2, i64 %d, 2
  ret { i64, i64, i64 } %r3
}

; Passed at two calls: the copy is read at the first only.
define i64 @twice(i64 %a) {
entry:
  %c = call i64 @id(i64 %a)
  %e = call i64 @id(i64 %a)
  call void @show(i64 %a, i64 %c, i64 %e)
  ret i64 %a
}

; The first call in a loop the entry jumps to: no copy (the edge back comes from after the call).
define i64 @looped(i64 %a, i64 %n) {
entry:
  br label %head
head:
  %i = phi i64 [ 0, %entry ], [ %i2, %body ]
  %s = phi i64 [ 0, %entry ], [ %s2, %body ]
  %t = icmp slt i64 %i, %n
  br i1 %t, label %body, label %done
body:
  %c = call i64 @id(i64 %a)
  %s2 = add i64 %s, %c
  %i2 = add i64 %i, 1
  br label %head
done:
  %r = mul i64 %s, %a
  ret i64 %r
}

; The first call after a join, one way into which has a call: no copy.
define i64 @joined(i64 %a, i1 %p) {
entry:
  br i1 %p, label %then, label %join
then:
  %x = call i64 @clob(i64 13)
  br label %join
join:
  %c = call i64 @id(i64 %a)
  %d = mul i64 %a, %c
  ret i64 %d
}

; Nine values live at once before the call, none after it: one of them takes the copy's register (on x86-64 the first does, `rdi` being the only one a
; caller keeps that a value may have), and the argument is read from the parameter's own register.
define i64 @crowded(i64 %a) {
entry:
  %v1 = mul i64 %a, 3
  %v2 = mul i64 %a, 5
  %v3 = mul i64 %a, 7
  %v4 = mul i64 %a, 11
  %v5 = mul i64 %a, 13
  %v6 = mul i64 %a, 17
  %v7 = mul i64 %a, 19
  %v8 = mul i64 %a, 23
  %v9 = mul i64 %a, 29
  %w1 = add i64 %v1, %v2
  %w2 = add i64 %w1, %v3
  %w3 = add i64 %w2, %v4
  %w4 = add i64 %w3, %v5
  %w5 = add i64 %w4, %v6
  %w6 = add i64 %w5, %v7
  %w7 = add i64 %w6, %v8
  %w8 = add i64 %w7, %v9
  %c = call i64 @id(i64 %a)
  %d = mul i64 %a, %c
  %e = add i64 %d, %w8
  ret i64 %e
}

; An `i32`: no copy (its register's bits above it are the caller's).
define i32 @narrow(i32 %a) {
entry:
  %c = call i32 @id32(i32 %a)
  %d = mul i32 %a, %c
  ret i32 %d
}

; Three `double`s passed on in their own registers and used after the call.
define double @doubles(double %a, double %b, double %c) {
entry:
  %r = call double @dsum(double %a, double %b, double %c)
  %s = fmul double %a, %b
  %t = fadd double %s, %c
  %u = fadd double %t, %r
  ret double %u
}

define i32 @main() {
entry:
  %p = call i64 @param(i64 7)
  %r = call i64 @result(i64 7)
  %l = call i64 @line(i64 7)
  call void @show(i64 %p, i64 %r, i64 %l)
  %b = call i64 @between(i64 7)
  %t = call i64 @twice(i64 9)
  %o = call i64 @looped(i64 4, i64 3)
  call void @show(i64 %b, i64 %t, i64 %o)
  %j1 = call i64 @joined(i64 6, i1 true)
  %j2 = call i64 @joined(i64 6, i1 false)
  %c = call i64 @crowded(i64 2)
  call void @show(i64 %j1, i64 %j2, i64 %c)
  %z = call i64 @late(i64 5)
  %m = call { i64, i64, i64 } @inmem(i64 8)
  %m0 = extractvalue { i64, i64, i64 } %m, 0
  %m1 = extractvalue { i64, i64, i64 } %m, 1
  %m2 = extractvalue { i64, i64, i64 } %m, 2
  call void @show(i64 %z, i64 %m0, i64 %m1)
  %q0 = call i32 (ptr, ...) @printf(ptr @f1, i64 %m2)
  %n = call i32 @narrow(i32 -9)
  %n64 = sext i32 %n to i64
  %q = call i32 (ptr, ...) @printf(ptr @f1, i64 %n64)
  %d = call double @doubles(double 0x3FF8000000000000, double 0x4000000000000000, double 0x4008000000000000)
  %q2 = call i32 (ptr, ...) @printf(ptr @fd, double %d)
  ret i32 3
}
