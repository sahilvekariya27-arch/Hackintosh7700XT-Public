define float @k(ptr addrspace(1) %root) {
entry:
  %loaded_pointer = load ptr addrspace(1), ptr addrspace(1) %root, align 8
  %cond = icmp eq ptr addrspace(1) %loaded_pointer, null
  br i1 %cond, label %left, label %right

left:
  %left_alias = bitcast ptr addrspace(1) %loaded_pointer to ptr addrspace(1)
  %left_pointer = getelementptr inbounds float, ptr addrspace(1) %left_alias, i64 1
  br label %merge

right:
  %right_alias = bitcast ptr addrspace(1) %loaded_pointer to ptr addrspace(1)
  %right_pointer = getelementptr inbounds float, ptr addrspace(1) %right_alias, i64 2
  br label %merge

merge:
  %pointer = phi ptr addrspace(1) [ %left_pointer, %left ], [ %right_pointer, %right ]
  %value = load float, ptr addrspace(1) %pointer, align 4
  ret float %value
}

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"ulong", !"air.arg_name", !"root"}
