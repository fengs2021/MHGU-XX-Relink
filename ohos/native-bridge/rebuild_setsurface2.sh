#!/usr/bin/env bash
set +e
SDK=/root/ohos-hms/sdk-hms-4052b12129c566db2033/26.0.0/native
CXX=$SDK/llvm/bin/clang++
B=/root/build/mhgu-ohos
SDLINC=/root/build/relink/deps/out/arm64-v8a/sdl3/include
$CXX --target=aarch64-linux-ohos --sysroot=$SDK/sysroot -std=c++17 -fPIC -O2 -w -I$SDK/sysroot/usr/include -I$SDLINC -c $B/core_entry.cpp -o $B/core_entry.o 2>&1 | head -10
$CXX --target=aarch64-linux-ohos --sysroot=$SDK/sysroot -std=c++17 -fPIC -O2 -w -I$SDK/sysroot/usr/include -c $B/mhgu_stub.cpp -o $B/mhgu_stub.o 2>&1 | head -10
echo "compiled; hint string:"
strings $B/core_entry.o | grep -iE 'SDL_VIDEO_DRIVER|^ohos$' | head -5