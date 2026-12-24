#!/bin/bash
# Longer paired check on the fetch workload. Keep raw times including outliers.
set -eu
kit=$(cd "$1" && pwd -P)
out=$2
mkdir "$out"
mkdir "$out/air" "$out/mesa"
export NVMTL_ENABLE=1 NVMTL_AIRCACHE="$out/air" MESA_SHADER_CACHE_DIR="$out/mesa" NVMTL_LOG_PATH="$out/metal.log"
for r in 0 1 2 3; do
    order=(Original Candidate)
    if (( r%2 ));then order=(Candidate Original);fi
    for version in "${order[@]}";do
        name=release
        if [[ "$version" == Original ]];then name=control;fi
        prefix="$out/r0$r-1-$name"
        "$kit/frames" "$kit/$version/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver" 500 -1 1 >"$prefix.csv" 2>"$prefix.log"
    done
done
/usr/bin/python3 -I "$kit/compare.py" "$kit" "$out" report
