target triple = "spirv-unknown-vulkan1.2"

define void @k(ptr addrspace(1) %tex, ptr addrspace(1) %out) {
entry:
  %n = tail call i32 @air.get_num_samples_texture_2d_ms(ptr addrspace(1) %tex)
  store i32 %n, ptr addrspace(1) %out, align 4
  ret void
}

declare i32 @air.get_num_samples_texture_2d_ms(ptr addrspace(1))

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_type_name", !"texture2d_ms<float, read>", !"air.arg_name", !"tex"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint", !"air.arg_name", !"out"}
