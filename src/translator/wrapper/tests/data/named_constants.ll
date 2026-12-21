target triple = "spirv-unknown-vulkan1.2"
@mode.MTL_FC_INIT_0_j = internal addrspace(2) externally_initialized constant i32 undef, section "air.fc_initializer", align 4
@channels.MTL_FC_INIT_1_Dv4_j = internal addrspace(2) externally_initialized constant <4 x i32> undef, section "air.fc_initializer", align 16

define <4 x float> @fixed() {
entry:
  %channels = load <4 x i32>, ptr addrspace(2) @channels.MTL_FC_INIT_1_Dv4_j, align 16
  %mode = load i32, ptr addrspace(2) @mode.MTL_FC_INIT_0_j, align 4
  %values = insertelement <4 x i32> %channels, i32 %mode, i32 0
  %color = uitofp <4 x i32> %values to <4 x float>
  ret <4 x float> %color
}

!air.vertex = !{!0}
!0 = !{ptr @fixed, !1, !3}
!1 = !{!2}
!2 = !{!"air.position", !"air.arg_type_name", !"float4"}
!3 = !{}
