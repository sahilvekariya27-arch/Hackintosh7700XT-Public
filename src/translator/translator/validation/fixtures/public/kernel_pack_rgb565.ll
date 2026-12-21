target triple = "spirv-unknown-vulkan1.2"
define void @main(ptr addrspace(1) %out) {
entry:
  %packed = call i16 @air.pack.unorm.rgb565.v3f16(<3 x half> <half 0xH3C00, half 0xH3800, half 0xH0000>)
  store i16 %packed, ptr addrspace(1) %out, align 2
  ret void
}

declare i16 @air.pack.unorm.rgb565.v3f16(<3 x half>)

!air.kernel = !{!0}
!0 = !{ptr @main, !1, !2}
!1 = !{}
!2 = !{!3}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 2, !"air.arg_type_align_size", i32 2, !"air.arg_type_name", !"ushort*", !"air.arg_name", !"out"}
