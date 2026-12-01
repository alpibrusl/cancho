; pcopy.ll -- a call's arguments as one parallel copy (docs/native-backend.md section 29): cycles, chains, an argument passed twice, a parameter passed on
; in another register, arguments on the stack whose sources are registers the copy writes, floating point of both precisions, narrow integers, a call
; through a pointer, and a call's result passed on. pcopy.run is what clang's build of it prints.
@f1 = private constant [5 x i8] c"%ld\0A\00"
@f2 = private constant [9 x i8] c"%ld %ld\0A\00"
@f3 = private constant [13 x i8] c"%ld %ld %ld\0A\00"
@f4 = private constant [17 x i8] c"%ld %ld %ld %ld\0A\00"
@fd = private constant [11 x i8] c"%.3f %.3f\0A\00"
@fdd = private constant [21 x i8] c"%.3f %.3f %.3f %.3f\0A\00"

declare i32 @printf(ptr, ...)

define void @two(i64 %a, i64 %b) {
entry:
  %r = call i32 (ptr, ...) @printf(ptr @f2, i64 %a, i64 %b)
  ret void
}

define void @three(i64 %a, i64 %b, i64 %c) {
entry:
  %r = call i32 (ptr, ...) @printf(ptr @f3, i64 %a, i64 %b, i64 %c)
  ret void
}

define void @four(i64 %a, i64 %b, i64 %c, i64 %d) {
entry:
  %r = call i32 (ptr, ...) @printf(ptr @f4, i64 %a, i64 %b, i64 %c, i64 %d)
  ret void
}

define void @ten(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h, i64 %i, i64 %j) {
entry:
  %r1 = call i32 (ptr, ...) @printf(ptr @f4, i64 %a, i64 %b, i64 %c, i64 %d)
  %r2 = call i32 (ptr, ...) @printf(ptr @f4, i64 %e, i64 %f, i64 %g, i64 %h)
  %r3 = call i32 (ptr, ...) @printf(ptr @f2, i64 %i, i64 %j)
  ret void
}

define void @dd(double %a, double %b, double %c, double %d) {
entry:
  %r = call i32 (ptr, ...) @printf(ptr @fdd, double %a, double %b, double %c, double %d)
  ret void
}

define void @fdmix(float %f, double %d) {
entry:
  %e = fpext float %f to double
  %r = call i32 (ptr, ...) @printf(ptr @fd, double %e, double %d)
  ret void
}

define void @dten(double %a, double %b, double %c, double %d, double %e, double %f, double %g, double %h, double %i, double %j) {
entry:
  %r1 = call i32 (ptr, ...) @printf(ptr @fdd, double %a, double %b, double %c, double %d)
  %r2 = call i32 (ptr, ...) @printf(ptr @fdd, double %e, double %f, double %g, double %h)
  %r3 = call i32 (ptr, ...) @printf(ptr @fd, double %i, double %j)
  ret void
}

define void @narrow(i1 %b, i64 %c, i8 %a) {
entry:
  %b64 = zext i1 %b to i64
  %a64 = sext i8 %a to i64
  %r = call i32 (ptr, ...) @printf(ptr @f3, i64 %b64, i64 %c, i64 %a64)
  ret void
}

define i64 @id(i64 %a) {
entry:
  %r = add i64 %a, 1000
  ret i64 %r
}

; Two parameters swapped: a cycle of two.
define void @swap(i64 %a, i64 %b) {
entry:
  call void @two(i64 %b, i64 %a)
  ret void
}

; Three rotated: a cycle of three.
define void @rotate(i64 %a, i64 %b, i64 %c) {
entry:
  call void @three(i64 %c, i64 %a, i64 %b)
  ret void
}

; Each down by one: x0 must be written first, then x1, then x2, then the number into x3.
define void @down(i64 %a, i64 %b, i64 %c, i64 %d) {
entry:
  call void @four(i64 %b, i64 %c, i64 %d, i64 99)
  ret void
}

; Each up by one: x2 is written first, then x1, then x0.
define void @up(i64 %a, i64 %b, i64 %c) {
entry:
  call void @three(i64 7, i64 %a, i64 %b)
  ret void
}

; An argument passed twice, one of them on a cycle.
define void @twice(i64 %a, i64 %b) {
entry:
  call void @three(i64 %b, i64 %a, i64 %a)
  ret void
}

; Eight reversed, and two on the stack from registers the copy writes.
define void @many(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h) {
entry:
  call void @ten(i64 %h, i64 %g, i64 %f, i64 %e, i64 %d, i64 %c, i64 %b, i64 %a, i64 %a, i64 %h)
  ret void
}

; Values made in the function, swapped at the call.
define void @made(i64 %a, i64 %b) {
entry:
  %s = add i64 %a, %b
  %t = sub i64 %a, %b
  %u = mul i64 %s, 3
  call void @three(i64 %t, i64 %s, i64 %u)
  ret void
}

; A call's result passed on in another position.
define void @passed(i64 %a, i64 %b) {
entry:
  %r = call i64 @id(i64 %a)
  call void @two(i64 %b, i64 %r)
  ret void
}

; Doubles: the first two swapped (on x86-64 they arrive in registers the generator works in), the last two swapped.
define void @dswap(double %a, double %b, double %c, double %d) {
entry:
  call void @dd(double %b, double %a, double %d, double %c)
  ret void
}

; A float and a double swapped: the cycle's register keeps the whole of one.
define void @fdswap(double %d, float %f) {
entry:
  call void @fdmix(float %f, double %d)
  ret void
}

; Eight doubles reversed, and two on the stack.
define void @dmany(double %a, double %b, double %c, double %d, double %e, double %f, double %g, double %h) {
entry:
  call void @dten(double %h, double %g, double %f, double %e, double %d, double %c, double %b, double %a, double %a, double %h)
  ret void
}

; Narrow integers rotated.
define void @small(i8 %a, i1 %b, i64 %c) {
entry:
  call void @narrow(i1 %b, i64 %c, i8 %a)
  ret void
}

; Through a pointer that arrives in a register an argument goes in.
define void @through(ptr %f, i64 %a, i64 %b) {
entry:
  call void %f(i64 %b, i64 %a)
  ret void
}

define i32 @main() {
entry:
  call void @swap(i64 1, i64 2)
  call void @rotate(i64 1, i64 2, i64 3)
  call void @down(i64 1, i64 2, i64 3, i64 4)
  call void @up(i64 1, i64 2, i64 3)
  call void @twice(i64 1, i64 2)
  call void @many(i64 1, i64 2, i64 3, i64 4, i64 5, i64 6, i64 7, i64 8)
  call void @made(i64 10, i64 4)
  call void @passed(i64 5, i64 6)
  call void @dswap(double 0x3FF8000000000000, double 0x4004000000000000, double 0x400C000000000000, double 0x4012000000000000)
  call void @fdswap(double 0x4019000000000000, float 0x3FE8000000000000)
  call void @dmany(double 0x3FF0000000000000, double 0x4000000000000000, double 0x4008000000000000, double 0x4010000000000000, double 0x4014000000000000, double 0x4018000000000000, double 0x401C000000000000, double 0x4020000000000000)
  call void @small(i8 -5, i1 true, i64 77)
  call void @through(ptr @two, i64 11, i64 12)
  ret i32 3
}
