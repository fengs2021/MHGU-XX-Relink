#!/usr/bin/env bash
set +e
SDK=/root/ohos-hms/sdk-hms-4052b12129c566db2033/26.0.0/native
CLANG=$SDK/llvm/bin/clang
B=/root/build/relink
D=$B/deps/out/arm64-v8a
SDLINC=$D/sdl3/include
OUT=/root/build/mhgu-ohos/rt-all-obj
mkdir -p $OUT
rm -f /root/build/mhgu-ohos/rt-all-errors2.log
FFX=$B/third_party/fsr-vulkan/upstream/ffx-1.1.4/sdk
OK=0
FAIL=0
while IFS= read -r f; do
  rel=${f#$B/}
  out=$OUT/$(echo $rel | tr '/' '_' | sed 's/\.c$/.o/')
  $CLANG --target=aarch64-linux-ohos --sysroot=$SDK/sysroot \
    -DANDROID -fPIC -O2 -fno-strict-aliasing -w \
    -I/root/build/mhgu-ohos/compat-include \
    -I$B/runtime -I$SDLINC -I$B/third_party/volk -I$B/third_party/vk_mem_alloc \
    -I$B/third_party -I$B -I$D/shaderc/include -I$D/ffmpeg/include \
    -I$B/crates/mhgu-link-ffi/include -I$B/third_party/cimgui \
    -I$B/third_party/cimgui/imgui -I$FFX/include -I$B/third_party/fsr-vulkan/include \
    '-DGAMELIB_ID="4dbb66b724c00bf3"' '-DSHADER_ID="0000000000000000"' '-DMHGU_VERSION="0.4.0"' \
    -c "$f" -o "$out" 2>>/root/build/mhgu-ohos/rt-all-errors2.log
  if [ $? -eq 0 ]; then OK=$((OK+1)); else FAIL=$((FAIL+1)); echo "FAIL: $rel"; fi
done < /root/build/mhgu-ohos/rt-srclist.txt
echo "=== RUNTIME COMPILE (full includes): OK=$OK FAIL=$FAIL ==="
grep "error:" /root/build/mhgu-ohos/rt-all-errors2.log 2>/dev/null | sed 's/.*error:/error:/' | sort | uniq -c | sort -rn | head -20
