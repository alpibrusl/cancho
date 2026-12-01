@fmt = private constant [5 x i8] c"%ld\0A\00"
declare i32 @printf(ptr, ...)
declare {i64, i1} @llvm.usub.with.overflow.i64(i64, i64)
declare {i64, i1} @llvm.sadd.with.overflow.i64(i64, i64)
define void @show(i64 %v) {
entry:
  %r = call i32 (ptr, ...) @printf(ptr @fmt, i64 %v)
  ret void
}
define i64 @either(i64 %p, i64 %q) {
entry:
  %b = call {i64, i1} @llvm.usub.with.overflow.i64(i64 %p, i64 %q)
  %y = extractvalue {i64, i1} %b, 0
  %o = extractvalue {i64, i1} %b, 1
  %t = or i1 true, %o
  %z = zext i1 %t to i64
  %r = add i64 %y, %z
  ret i64 %r
}
define i64 @both(i64 %p, i64 %q) {
entry:
  %b = call {i64, i1} @llvm.sadd.with.overflow.i64(i64 %p, i64 %q)
  %y = extractvalue {i64, i1} %b, 0
  %o = extractvalue {i64, i1} %b, 1
  %t = and i1 false, %o
  %z = zext i1 %t to i64
  %r = add i64 %y, %z
  ret i64 %r
}
define i64 @chained(i64 %p) {
entry:
  %a = call {i64, i1} @llvm.usub.with.overflow.i64(i64 0, i64 100)
  %x = extractvalue {i64, i1} %a, 0
  %f = extractvalue {i64, i1} %a, 1
  %b = call {i64, i1} @llvm.usub.with.overflow.i64(i64 %x, i64 %p)
  %y = extractvalue {i64, i1} %b, 0
  %o = extractvalue {i64, i1} %b, 1
  %t = or i1 %f, %o
  %z = zext i1 %t to i64
  %r = add i64 %y, %z
  ret i64 %r
}
define i32 @main() {
entry:
  %a = call i64 @either(i64 5, i64 7)
  call void @show(i64 %a)
  %b = call i64 @either(i64 9223372036854775807, i64 -1)
  call void @show(i64 %b)
  %c = call i64 @both(i64 9223372036854775807, i64 1)
  call void @show(i64 %c)
  %d = call i64 @both(i64 -3, i64 10)
  call void @show(i64 %d)
  %e = call i64 @chained(i64 3)
  call void @show(i64 %e)
  %f = call i64 @chained(i64 -200)
  call void @show(i64 %f)
  ret i32 0
}
