target triple = "spirv-unknown-vulkan1.2"
define void @k(ptr addrspace(1) %dst, i16 %x) {
entry:
  %v0 = insertelement <4 x float> undef, float 2.500000e-01, i64 0
  %v1 = insertelement <4 x float> %v0, float 5.000000e-01, i64 1
  %v2 = insertelement <4 x float> %v1, float 7.500000e-01, i64 2
  %v3 = insertelement <4 x float> %v2, float 1.000000e+00, i64 3
  tail call void @air.write_texture_1d.i16.v4f32(ptr addrspace(1) %dst, i16 %x, <4 x float> %v3, i16 0, i32 2)
  ret void
}

declare void @air.write_texture_1d.i16.v4f32(ptr addrspace(1), i16, <4 x float>, i16, i32)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.write", !"air.arg_type_name", !"texture1d<float, write>", !"air.arg_name", !"dst"}
!4 = !{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"ushort", !"air.arg_name", !"x"}
