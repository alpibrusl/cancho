@fmt = private constant [5 x i8] c"%ld\0A\00"
@trapped = private constant [6 x i8] c"trap\0A\00"
@tab = global { ptr, i64 } zeroinitializer
@data = global [6 x i64] [i64 1, i64 2, i64 3, i64 4, i64 5, i64 6]
declare i32 @printf(ptr, ...)
declare void @exit(i32)
declare {i64, i1} @llvm.sadd.with.overflow.i64(i64, i64)
define void @cancho_trap() {
entry:
  %r = call i32 (ptr, ...) @printf(ptr @trapped)
  call void @exit(i32 3)
  unreachable
}
define void @show(i64 %v) {
entry:
  %r = call i32 (ptr, ...) @printf(ptr @fmt, i64 %v)
  ret void
}
define i64 @window(ptr %p, i64 %n, i64 %k) {
entry:
  br label %head
head:
  %i = phi i64 [ 0, %entry ], [ %i1, %step ]
  %t = phi i64 [ 0, %entry ], [ %t3, %step ]
  %go = icmp slt i64 %i, %k
  br i1 %go, label %body, label %done
body:
  call void @show(i64 %i)
  %c0 = icmp uge i64 %i, %n
  br i1 %c0, label %trap0, label %ok0
trap0:
  call void @cancho_trap()
  unreachable
ok0:
  %a0 = getelementptr i64, ptr %p, i64 %i
  %v0 = load i64, ptr %a0
  %s1 = call {i64, i1} @llvm.sadd.with.overflow.i64(i64 %i, i64 1)
  %x1 = extractvalue {i64, i1} %s1, 0
  %o1 = extractvalue {i64, i1} %s1, 1
  br i1 %o1, label %trap1, label %ok1
trap1:
  call void @cancho_trap()
  unreachable
ok1:
  %c1 = icmp uge i64 %x1, %n
  br i1 %c1, label %trap2, label %ok2
trap2:
  call void @cancho_trap()
  unreachable
ok2:
  %a1 = getelementptr i64, ptr %p, i64 %x1
  %v1 = load i64, ptr %a1
  %s2 = call {i64, i1} @llvm.sadd.with.overflow.i64(i64 %i, i64 2)
  %x2 = extractvalue {i64, i1} %s2, 0
  %o2 = extractvalue {i64, i1} %s2, 1
  br i1 %o2, label %trap3, label %ok3
trap3:
  call void @cancho_trap()
  unreachable
ok3:
  %c2 = icmp uge i64 %x2, %n
  br i1 %c2, label %trap4, label %ok4
trap4:
  call void @cancho_trap()
  unreachable
ok4:
  %a2 = getelementptr i64, ptr %p, i64 %x2
  %v2 = load i64, ptr %a2
  %t1 = add i64 %t, %v0
  %t2 = add i64 %t1, %v1
  %t3 = add i64 %t2, %v2
  br label %step
step:
  %i1 = add i64 %i, 1
  br label %head
done:
  ret i64 %t
}
define i64 @pairs(i64 %k) {
entry:
  br label %head
head:
  %i = phi i64 [ 0, %entry ], [ %i1, %ok4 ]
  %t = phi i64 [ 0, %entry ], [ %t2, %ok4 ]
  %go = icmp slt i64 %i, %k
  br i1 %go, label %body, label %done
body:
  %g0 = load { ptr, i64 }, ptr @tab
  %p0 = extractvalue { ptr, i64 } %g0, 0
  %n0 = extractvalue { ptr, i64 } %g0, 1
  %c0 = icmp uge i64 %i, %n0
  br i1 %c0, label %trap0, label %ok0
trap0:
  call void @cancho_trap()
  unreachable
ok0:
  %a0 = getelementptr i64, ptr %p0, i64 %i
  %v0 = load i64, ptr %a0
  %g1 = load { ptr, i64 }, ptr @tab
  %p1 = extractvalue { ptr, i64 } %g1, 0
  %n1 = extractvalue { ptr, i64 } %g1, 1
  %s1 = call {i64, i1} @llvm.sadd.with.overflow.i64(i64 %i, i64 1)
  %x1 = extractvalue {i64, i1} %s1, 0
  %o1 = extractvalue {i64, i1} %s1, 1
  br i1 %o1, label %trap1, label %ok1
trap1:
  call void @cancho_trap()
  unreachable
ok1:
  %c1 = icmp uge i64 %x1, %n1
  br i1 %c1, label %trap2, label %ok2
trap2:
  call void @cancho_trap()
  unreachable
ok2:
  %a1 = getelementptr i64, ptr %p1, i64 %x1
  %v1 = load i64, ptr %a1
  %t1 = add i64 %t, %v0
  %t2 = add i64 %t1, %v1
  %s3 = call {i64, i1} @llvm.sadd.with.overflow.i64(i64 %i, i64 2)
  %i1 = extractvalue {i64, i1} %s3, 0
  %o3 = extractvalue {i64, i1} %s3, 1
  br i1 %o3, label %trap3, label %ok4
trap3:
  call void @cancho_trap()
  unreachable
ok4:
  br label %head
done:
  ret i64 %t
}
define i64 @stored(ptr %p, i64 %n, ptr %q) {
entry:
  %c0 = icmp uge i64 1, %n
  br i1 %c0, label %trap0, label %ok0
trap0:
  call void @cancho_trap()
  unreachable
ok0:
  %a0 = getelementptr i64, ptr %p, i64 1
  %v0 = load i64, ptr %a0
  store i64 %v0, ptr %q
  %c1 = icmp uge i64 2, %n
  br i1 %c1, label %trap1, label %ok1
trap1:
  call void @cancho_trap()
  unreachable
ok1:
  %a1 = getelementptr i64, ptr %p, i64 2
  %v1 = load i64, ptr %a1
  %r = add i64 %v0, %v1
  ret i64 %r
}
define i32 @main() {
entry:
  %slot = alloca i64
  store ptr @data, ptr @tab
  %len = getelementptr { ptr, i64 }, ptr @tab, i64 0, i32 1
  store i64 6, ptr %len
  %a = call i64 @window(ptr @data, i64 6, i64 4)
  call void @show(i64 %a)
  %b = call i64 @pairs(i64 6)
  call void @show(i64 %b)
  %c = call i64 @stored(ptr @data, i64 6, ptr %slot)
  call void @show(i64 %c)
  %d = call i64 @window(ptr @data, i64 6, i64 5)
  call void @show(i64 %d)
  ret i32 0
}
