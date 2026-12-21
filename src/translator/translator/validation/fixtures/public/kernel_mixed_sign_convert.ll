target triple = "spirv-unknown-vulkan1.2"
define void @k(ptr addrspace(1) %dst, ptr addrspace(1) %src) {
entry:
  %value = load i16, ptr addrspace(1) %src, align 2
  %as_unsigned = tail call i16 @air.convert.u.i16.s.i16(i16 %value)
  %as_signed = tail call i16 @air.convert.s.i16.u.i16(i16 %as_unsigned)
  store i16 %as_signed, ptr addrspace(1) %dst, align 2
  ret void
}

declare i16 @air.convert.u.i16.s.i16(i16)
declare i16 @air.convert.s.i16.u.i16(i16)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_name", !"ushort*", !"air.arg_name", !"dst"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_name", !"short*", !"air.arg_name", !"src"}
