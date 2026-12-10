#!/usr/bin/env bash
set +e
SDK=/root/ohos-hms/sdk-hms-4052b12129c566db2033/26.0.0/native
B=/root/build/relink
OUT=/root/build/mhgu-ohos
D=$B/deps/out/arm64-v8a
SDLINC=$D/sdl3/include
FFX=$B/third_party/fsr-vulkan/upstream/ffx-1.1.4/sdk
for f in runtime/ui.c runtime/haptics.c runtime/nvn/vulkan/device.c runtime/net/ldn.c runtime/nvn/vulkan/second_display_android.c; do
  out=$OUT/rt-all-obj/$(echo ${f%.c} | tr '/' '_').o
  $SDK/llvm/bin/clang --target=aarch64-linux-ohos --sysroot=$SDK/sysroot -DANDROID -fPIC -O2 -fno-strict-aliasing -w \
    -I$B/runtime -I$SDLINC -I$B/third_party/volk -I$B/third_party/vk_mem_alloc -I$B/third_party -I$B -I$D/shaderc/include -I$D/ffmpeg/include -I$B/crates/mhgu-link-ffi/include -I$B/third_party/cimgui -I$B/third_party/cimgui/imgui -I$FFX/include -I$B/third_party/fsr-vulkan/include \
    -DGAMELIB_ID="4dbb66b724c00bf3" -DSHADER_ID="0000000000000000" -DMHGU_VERSION="0.4.0" \
    -c $B/$f -o $out 2>&1 | head -3
  echo "$f rc=$?"
done