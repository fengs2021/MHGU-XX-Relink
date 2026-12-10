#!/usr/bin/env bash
set +e
SDK=/root/ohos-hms/sdk-hms-4052b12129c566db2033/26.0.0/native
$SDK/llvm/bin/clang --target=aarch64-linux-ohos --sysroot=$SDK/sysroot -DANDROID -D__ANDROID__ -fPIC -O2 -w \
  -I/root/build/mhgu-ohos/compat-include \
  -I/root/build/relink/deps/out/arm64-v8a/sdl3/include \
  -c /root/build/mhgu-ohos/ohos_compat.c -o /root/build/mhgu-ohos/ohos_compat.o 2>&1 | head -10
echo "compat rc=$?"