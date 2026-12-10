#!/usr/bin/env bash
set +e
SDK=/root/ohos-hms/sdk-hms-4052b12129c566db2033/26.0.0/native
CXX=$SDK/llvm/bin/clang++
CLANG=$SDK/llvm/bin/clang
B=/root/build/relink
OUT=/root/build/mhgu-ohos
SYS=$SDK/sysroot/usr/lib/aarch64-linux-ohos
FF=$OUT/ffmpeg-out/lib
RUST=$B/target/aarch64-unknown-linux-ohos/release
$CXX --target=aarch64-linux-ohos --sysroot=$SDK/sysroot -std=c++17 -fPIC -O2 -w -I$SDK/sysroot/usr/include -I$B/deps/out/arm64-v8a/sdl3/include -c $OUT/core_entry.cpp -o $OUT/core_entry.o || exit 1
echo "core_entry.o ok"
$CLANG --target=aarch64-linux-ohos --sysroot=$SDK/sysroot -shared -fPIC -fuse-ld=lld -Wl,--build-id=sha1 -Wl,--no-rosegment -Wl,-z,max-page-size=16384 -Wl,--allow-shlib-undefined -Wl,--export-dynamic -Wl,--exclude-libs,ALL \
  -Wl,--whole-archive $FF/libavformat.a $FF/libavcodec.a $FF/libavutil.a -Wl,--no-whole-archive \
  @$OUT/core-objects.txt $OUT/core_entry.o $OUT/ohos_gamepad.o $OUT/ohos_inputmethod.o \
  $OUT/opus-build/libopus.a $RUST/libmhgu_link_ffi.a $RUST/libmhgu_crossplay.a $RUST/libmhgu_cloud.a \
  $B/deps/out/arm64-v8a/shaderc/build-ohos/libshaderc/libshaderc_combined.a \
  $OUT/zlib-ohos/libz.a $OUT/sdl3-ohos/libSDL3.a \
  -L$SYS -lvulkan -lnative_window -lohaudio -lace_napi.z -lhilog_ndk.z -lc++_shared -lm -ldl -lpthread -lohgame_controller.z -lohinputmethod \
  -o $OUT/libmhgucore.so 2>$OUT/core-link-errors.log
echo "relink rc=$? undef=$(grep -ci "undefined symbol" $OUT/core-link-errors.log)"
ls -la $OUT/libmhgucore.so