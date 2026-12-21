define internal void @increment_leaf(ptr addrspace(1) %counters, i32 %index) {
entry:
  %slot = getelementptr inbounds i32, ptr addrspace(1) %counters, i32 %index
  %old = call i32 @air.atomic.global.add.s.i32(ptr addrspace(1) %slot, i32 1, i32 0, i32 2, i1 true)
  ret void
}

define internal void @increment(ptr addrspace(1) %counters, i32 %index) {
entry:
  br label %body

body:
  call void @increment_leaf(ptr addrspace(1) %counters, i32 %index)
  ret void
}

define void @k(ptr addrspace(1) %counters) {
entry:
  call void @increment(ptr addrspace(1) %counters, i32 3)
  ret void
}

declare i32 @air.atomic.global.add.s.i32(ptr addrspace(1), i32, i32, i32, i1)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"counters"}
