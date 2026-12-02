@fmt = private constant [5 x i8] c"%ld\0A\00"
declare i32 @printf(ptr, ...)
define void @show(i64 %v) {
entry:
  %r = call i32 (ptr, ...) @printf(ptr @fmt, i64 %v)
  ret void
}
define i64 @rotr19(i64 %x) {
entry:
  %a = ashr i64 %x, 19
  %m = and i64 %a, 35184372088831
  %l = shl i64 %x, 45
  %r = or i64 %m, %l
  ret i64 %r
}
define i64 @rotr1(i64 %x) {
entry:
  %l = shl i64 %x, 63
  %a = lshr i64 %x, 1
  %r = or i64 %l, %a
  ret i64 %r
}
define i64 @rotr63(i64 %x) {
entry:
  %a = ashr i64 %x, 63
  %m = and i64 1, %a
  %l = shl i64 %x, 1
  %r = or i64 %l, %m
  ret i64 %r
}
define i64 @kept(i64 %x, i64 %y) {
entry:
  %a = ashr i64 %x, 8
  %m = and i64 %a, 72057594037927935
  %l = shl i64 %x, 56
  %o = or i64 %m, %l
  %s = add i64 %o, %x
  %t = xor i64 %s, %l
  %r = mul i64 %t, %y
  ret i64 %r
}
define i64 @inlined(i64 %x) {
entry:
  %slot = alloca i64
  %c = icmp eq i64 45, 63
  br i1 %c, label %top, label %low
top:
  store i64 9223372036854775807, ptr %slot
  br label %join
low:
  store i64 35184372088831, ptr %slot
  br label %join
join:
  %k = load i64, ptr %slot
  %a = ashr i64 %x, 19
  %m = and i64 %a, %k
  %l = shl i64 %x, 45
  %r = or i64 %m, %l
  ret i64 %r
}
define i64 @two(i64 %x, i64 %y) {
entry:
  %a = ashr i64 %y, 19
  %m = and i64 %a, 35184372088831
  %l = shl i64 %x, 45
  %r = or i64 %m, %l
  ret i64 %r
}
define i64 @short(i64 %x) {
entry:
  %a = ashr i64 %x, 19
  %m = and i64 %a, 17592186044415
  %l = shl i64 %x, 45
  %r = or i64 %m, %l
  ret i64 %r
}
define i64 @signed(i64 %x) {
entry:
  %a = ashr i64 %x, 19
  %l = shl i64 %x, 45
  %r = or i64 %a, %l
  ret i64 %r
}
define i64 @rotl7(i64 %x) {
entry:
  %v = and i64 %x, 4294967295
  %l = shl i64 %v, 7
  %a = ashr i64 %v, 25
  %o = or i64 %l, %a
  %r = and i64 %o, 4294967295
  ret i64 %r
}
define i64 @rotr6(i64 %x) {
entry:
  %v = and i64 %x, 4294967295
  %a = lshr i64 %v, 6
  %l = shl i64 %v, 26
  %o = or i64 %a, %l
  %r = and i64 4294967295, %o
  ret i64 %r
}
define i64 @chain(i64 %x, i64 %y) {
entry:
  %p = and i64 %x, 4294967295
  %q = and i64 %y, 4294967295
  %v = xor i64 %p, %q
  %l = shl i64 %v, 16
  %a = ashr i64 %v, 16
  %o = or i64 %l, %a
  %w = and i64 %o, 4294967295
  %l2 = shl i64 %w, 12
  %a2 = lshr i64 %w, 20
  %o2 = or i64 %l2, %a2
  %r = and i64 %o2, 4294967295
  ret i64 %r
}
define i64 @high(i64 %x) {
entry:
  %l = shl i64 %x, 7
  %a = ashr i64 %x, 25
  %o = or i64 %l, %a
  %r = and i64 %o, 4294967295
  ret i64 %r
}
define i64 @uncut(i64 %x) {
entry:
  %v = and i64 %x, 4294967295
  %l = shl i64 %v, 7
  %a = ashr i64 %v, 25
  %r = or i64 %l, %a
  ret i64 %r
}
define i64 @cut(i64 %x, i64 %y) {
entry:
  %w = xor i64 %x, %y
  %v = and i64 %w, 4294967295
  %l = shl i64 %v, 7
  %a = ashr i64 %v, 25
  %o = or i64 %l, %a
  %r = and i64 %o, 4294967295
  ret i64 %r
}
define i64 @fewer(i64 %x) {
entry:
  %v = and i64 %x, 65535
  %l = shl i64 %v, 20
  %a = lshr i64 %v, 12
  %o = or i64 %l, %a
  %r = and i64 %o, 4294967295
  ret i64 %r
}
define i32 @main() {
entry:
  %a = call i64 @rotr19(i64 81985529216486895)
  call void @show(i64 %a)
  %b = call i64 @rotr19(i64 -6148914691236517206)
  call void @show(i64 %b)
  %c = call i64 @rotr1(i64 -3)
  call void @show(i64 %c)
  %d = call i64 @rotr63(i64 -9223372036854775807)
  call void @show(i64 %d)
  %e = call i64 @kept(i64 -81985529216486895, i64 3)
  call void @show(i64 %e)
  %f = call i64 @inlined(i64 -1311768467294899695)
  call void @show(i64 %f)
  %g = call i64 @two(i64 81985529216486895, i64 -1311768467294899695)
  call void @show(i64 %g)
  %h = call i64 @short(i64 -1)
  call void @show(i64 %h)
  %i = call i64 @signed(i64 -6148914691236517206)
  call void @show(i64 %i)
  %j = call i64 @rotl7(i64 -1311768467294899695)
  call void @show(i64 %j)
  %k = call i64 @rotr6(i64 -1311768467294899695)
  call void @show(i64 %k)
  %l = call i64 @chain(i64 -1311768467294899695, i64 81985529216486895)
  call void @show(i64 %l)
  %m = call i64 @high(i64 -1311768467294899695)
  call void @show(i64 %m)
  %n = call i64 @uncut(i64 -1311768467294899695)
  call void @show(i64 %n)
  %o = call i64 @cut(i64 -1311768467294899695, i64 81985529216486895)
  call void @show(i64 %o)
  %p = call i64 @fewer(i64 -1311768467294899695)
  call void @show(i64 %p)
  ret i32 0
}
