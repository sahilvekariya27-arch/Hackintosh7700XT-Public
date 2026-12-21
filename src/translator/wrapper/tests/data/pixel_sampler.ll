target triple = "spirv-unknown-vulkan1.2"
@gamma.MTL_FC_INIT_0_j = internal addrspace(2) externally_initialized constant i32 undef, section "air.fc_initializer", align 4

define <4 x float> @composite(ptr addrspace(1) %image, ptr addrspace(2) %sampler) {
entry:
  %sample = call { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1) %image, ptr addrspace(2) %sampler, <2 x float> <float 2.500000e+00, float 1.500000e+00>, i1 false, <2 x i32> zeroinitializer, i1 true, float 0.000000e+00, float 0.000000e+00, i32 0)
  %pixel = extractvalue { <4 x float>, i8 } %sample, 0
  %gamma = load i32, ptr addrspace(2) @gamma.MTL_FC_INIT_0_j, align 4
  %adjust = icmp ne i32 %gamma, 0
  %squared = fmul <4 x float> %pixel, %pixel
  %color = select i1 %adjust, <4 x float> %squared, <4 x float> %pixel
  ret <4 x float> %color
}

declare { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1), ptr addrspace(2), <2 x float>, i1, <2 x i32>, i1, float, float, i32)

!air.fragment = !{!0}
!0 = !{ptr @composite, !1, !3}
!1 = !{!2}
!2 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"float4"}
!3 = !{!4, !5}
!4 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"image"}
!5 = !{i32 1, !"air.sampler", !"air.location_index", i32 0, i32 1, !"air.arg_type_name", !"sampler", !"air.arg_name", !"sampler"}
