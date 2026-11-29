@fmt = private constant [5 x i8] c"%ld\0A\00"
declare i32 @printf(ptr, ...)
define void @show(i64 %v) {
entry:
  %r = call i32 (ptr, ...) @printf(ptr @fmt, i64 %v)
  ret void
}
define i64 @wide(i32 %a, i32 %b, i8 %c, i16 %d) {
entry:
  %q = sdiv i32 %a, %b
  %r = srem i32 %a, %b
  %s = ashr i32 %a, 3
  %t = sdiv i8 %c, 3
  %u = srem i16 %d, 7
  %v = lshr i32 %a, 28
  %w = udiv i32 %a, %b
  %lt = icmp slt i32 %a, %b
  %gt = icmp ugt i32 %a, %b
  %q64 = sext i32 %q to i64
  call void @show(i64 %q64)
  %r64 = sext i32 %r to i64
  call void @show(i64 %r64)
  %s64 = sext i32 %s to i64
  call void @show(i64 %s64)
  %t64 = sext i8 %t to i64
  call void @show(i64 %t64)
  %u64 = sext i16 %u to i64
  call void @show(i64 %u64)
  %v64 = zext i32 %v to i64
  call void @show(i64 %v64)
  %w64 = zext i32 %w to i64
  call void @show(i64 %w64)
  %lt64 = zext i1 %lt to i64
  call void @show(i64 %lt64)
  %gt64 = zext i1 %gt to i64
  call void @show(i64 %gt64)
  %m = mul i32 %a, %b
  %m64 = sext i32 %m to i64
  call void @show(i64 %m64)
  %e = sext i1 %lt to i64
  call void @show(i64 %e)
  ret i64 0
}
define void @copied() {
entry:
  %a = alloca [25 x i64]
  %b = alloca [25 x i64]
  br label %fill
fill:
  %i = phi i64 [ 0, %entry ], [ %j, %fill ]
  %p = getelementptr [25 x i64], ptr %a, i64 0, i64 %i
  %v = mul i64 %i, 1001
  store i64 %v, ptr %p
  %j = add i64 %i, 1
  %d = icmp eq i64 %j, 25
  br i1 %d, label %copy, label %fill
copy:
  %whole = load [25 x i64], ptr %a
  store [25 x i64] %whole, ptr %b
  %first = getelementptr [25 x i64], ptr %b, i64 0, i64 1
  %f = load i64, ptr %first
  call void @show(i64 %f)
  %last = getelementptr [25 x i64], ptr %b, i64 0, i64 24
  %l = load i64, ptr %last
  call void @show(i64 %l)
  %mid = getelementptr [25 x i64], ptr %b, i64 0, i64 16
  %m = load i64, ptr %mid
  call void @show(i64 %m)
  ret void
}
define i32 @main() {
entry:
  call void @copied()
  call i64 @wide(i32 -100, i32 7, i8 -50, i16 -30000)
  call i64 @wide(i32 2147483647, i32 -2, i8 127, i16 32767)
  call i64 @wide(i32 -2147483648, i32 3, i8 -128, i16 -32768)
  ret i32 3
}
