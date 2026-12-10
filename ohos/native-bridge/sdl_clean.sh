#!/usr/bin/env bash
set +e
S=/root/build/relink/deps/src/SDL3-3.4.18
SDK=/root/ohos-hms/sdk-hms-4052b12129c566db2033/26.0.0/native
B=/root/build/mhgu-ohos/sdl3-ohos
export PATH=$SDK/llvm/bin:$PATH
rm -rf $B && mkdir -p $B
cmake -S $S -B $B -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE=$SDK/build/cmake/ohos.toolchain.cmake -DOHOS_ARCH=arm64-v8a \
  -DSDL_UNIX_CONSOLE_BUILD=ON -DSDL_OHOSVIDEO=ON -DSDL_DUMMYVIDEO=OFF -DSDL_VULKAN=ON \
  -DSDL_VIDEO=ON -DSDL_AUDIO=ON -DSDL_OHOSAUDIO=ON -DSDL_DUMMYAUDIO=OFF -DSDL_SHARED=OFF -DSDL_STATIC=ON \
  -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DCMAKE_CXX_FLAGS='-Wno-error' -DCMAKE_C_FLAGS='-Wno-error' \
  -DCMAKE_BUILD_TYPE=Release > $B/cfg.log 2>&1
echo "cfg rc=$?"
cmake --build $B --parallel 12 > $B/build.log 2>&1
echo "build rc=$?"
find $B -name libSDL3.a -exec ls -la {} \;
# save build evidence into workspace
LOGDIR=/mnt/d/Users/liqih/Documents/deepseek-harness/default-workspace/build/mhgu
mkdir -p $LOGDIR
cp $B/build.log $LOGDIR/ohos-audio-build.log 2>/dev/null || true
cp $B/cfg.log $LOGDIR/ohos-audio-cfg.log 2>/dev/null || true
echo "logs -> $LOGDIR"