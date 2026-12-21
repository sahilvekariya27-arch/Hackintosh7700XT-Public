; The clip path needs an extra fetch, then both paths read the render task.
; Each edge loads the same texture from the second slot in a local environment.
target triple = "spirv-unknown-vulkan1.2"
%Texture = type { ptr addrspace(1) }
%Slot = type { ptr, ptr }
%Env = type { %Slot, %Slot }

define <4 x float> @v(ptr addrspace(1) %src, <2 x i32> %tid, ptr addrspace(1) %other) {
entry:
  %texture = alloca %Texture, align 8
  %env = alloca %Env, align 8
  %member = getelementptr inbounds %Texture, ptr %texture, i64 0, i32 0
  store ptr addrspace(1) %src, ptr %member, align 8
  %slot = getelementptr inbounds %Env, ptr %env, i64 0, i32 1, i32 0
  store ptr %texture, ptr %slot, align 8
  %color = call fastcc <4 x float> @lookup(ptr %env, <2 x i32> %tid)
  ret <4 x float> %color
}

define internal fastcc <4 x float> @lookup(ptr %env, <2 x i32> %tid) {
entry:
  %x = extractelement <2 x i32> %tid, i64 0
  %clipped = icmp eq i32 %x, 0
  br i1 %clipped, label %clip, label %skip
clip:
  %a = getelementptr inbounds %Env, ptr %env, i64 0, i32 1, i32 0
  %objA = load ptr, ptr %a, align 8
  %pa = getelementptr inbounds %Texture, ptr %objA, i64 0, i32 0
  %ha = load ptr addrspace(1), ptr %pa, align 8
  %clipRead = call { <4 x float>, i8 } @air.read_texture_2d.v4f32(ptr addrspace(1) %ha, <2 x i32> zeroinitializer, i32 0, i32 3)
  %mask = extractvalue { <4 x float>, i8 } %clipRead, 0
  br label %merge
skip:
  %b = getelementptr inbounds %Env, ptr %env, i64 0, i32 1, i32 0
  %objB = load ptr, ptr %b, align 8
  %pb = getelementptr inbounds %Texture, ptr %objB, i64 0, i32 0
  %hb = load ptr addrspace(1), ptr %pb, align 8
  br label %merge
merge:
  %task = phi ptr addrspace(1) [ %ha, %clip ], [ %hb, %skip ]
  %offset = phi <4 x float> [ %mask, %clip ], [ zeroinitializer, %skip ]
  %read = call { <4 x float>, i8 } @air.read_texture_2d.v4f32(ptr addrspace(1) %task, <2 x i32> %tid, i32 0, i32 3)
  %color = extractvalue { <4 x float>, i8 } %read, 0
  %result = fadd <4 x float> %offset, %color
  ret <4 x float> %result
}

declare { <4 x float>, i8 } @air.read_texture_2d.v4f32(ptr addrspace(1), <2 x i32>, i32, i32)

!air.vertex = !{!0}
!0 = !{ptr @v, !1, !2}
!1 = !{!5}
!2 = !{!3, !4, !6}
!6 = !{i32 2, !"air.texture", !"air.location_index", i32 1, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"other"}
!3 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"src"}
!4 = !{i32 1, !"air.vertex_input", !"air.location_index", i32 0, i32 1, !"air.arg_type_name", !"int2", !"air.arg_name", !"tid"}
!5 = !{!"air.position", !"air.arg_type_name", !"float4", !"air.arg_name", !"gl_Position"}
