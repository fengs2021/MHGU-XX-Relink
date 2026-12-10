#!/usr/bin/env bash
# v2 HAP: upstream-base runtime so's + ArkTS shell -> unsigned HAP
set -eo pipefail
WS=/mnt/d/Users/liqih/Documents/deepseek-harness/default-workspace
B=$WS/MHGU-XX-OHOS
OUT=$WS/build/mhgu-xx-ohos
SDK=/root/ohos-hms/sdk-hms-4052b12129c566db2033
SDKROOT26=$SDK/26.0.0
OHOS=$SDKROOT26/native/llvm/bin/clang
OHOSXX=$SDKROOT26/native/llvm/bin/clang++
TARGET="--target=aarch64-linux-ohos --sysroot=$SDKROOT26/native/sysroot"
SYS=$SDKROOT26/native/sysroot/usr/lib/aarch64-linux-ohos
LIB=$B/ohos/mhgu-hap/entry/libs/arm64-v8a
BUILD=/root/mhgu-hap-build-v2
NODE_MODULES=/root/mhgu-hap-cache/node_modules   # ext4 cache; /mnt/d 9p makes hvigor 27 min instead of 24 s
# 9p (/mnt/*) makes hvigor take ~27 min instead of ~21 s (p9_client_rpc stalls).
case "${NODE_MODULES:-}" in /mnt/*) echo "[build] refusing node_modules on /mnt (9p): $NODE_MODULES" >&2; exit 1;; esac
mkdir -p "$LIB"
# 1) NAPI stub -> libmhgu.so
mkdir -p $OUT
$OHOSXX $TARGET -std=c++17 -fPIC -O2 -w -I$SDKROOT26/native/sysroot/usr/include -c "$B/ohos/native-bridge/mhgu_stub.cpp" -o "$OUT/mhgu_stub.o"
$OHOS $TARGET -shared -fPIC -fuse-ld=lld "$OUT/mhgu_stub.o" -L$SYS -lace_napi.z -lhilog_ndk.z -ldl -lc++_shared -o "$OUT/libmhgu.so"
echo "libmhgu.so: $(stat -c%s "$OUT/libmhgu.so") bytes, modname: $(strings "$OUT/libmhgu.so" | grep -x mhgu | head -1)"
# 2) stage so's into the HAP
cp -f "$OUT/libmhgu.so" "$OUT/libmhgucore.so" "$OUT/libmhgugame.so" "$LIB/"
# libc++_shared.so is NOT part of every OHOS image, and dlopen of libmhgu.so fails without it --
# the ArkTS import then yields undefined and every mhgu.* call throws "Cannot read property ... of
# undefined" (probe = -99). Keep a copy next to the other libs so the HAP always carries it.
if [ ! -f "$LIB/libc++_shared.so" ]; then
  cp -f "$WS/MHGU-Relink/ohos/mhgu-hap/entry/libs/arm64-v8a/libc++_shared.so" "$LIB/" 2>/dev/null \
    || cp -f "$SYS/libc++_shared.so" "$LIB/"
fi
ls -la "$LIB"
# 3) hvigor build (relink flow)
rm -rf $BUILD && mkdir -p $BUILD
rsync -a --exclude node_modules --exclude build --exclude .git --exclude oh_modules --exclude .hvigor --exclude .cxx "$B/ohos/mhgu-hap/" "$BUILD/proj/" >/dev/null
ln -sfn "$NODE_MODULES" "$BUILD/proj/node_modules"
bash /root/build/mhgu-ohos/link_ohmodules.sh "$BUILD/proj"
printf "sdk.dir=%s\n" "$SDK" > "$BUILD/proj/local.properties"
cd "$BUILD/proj"
echo "[hap] build"
env -u DEVECO_SDK_HOME HVIGOR_USER_HOME=/root/ohos-sdk-build/hvigor-home OHOS_BASE_SDK_HOME="$SDK" PATH="/mnt/e/tools/ohbuild/jdk/bin:$PATH" \
  node --max-old-space-size=8192 node_modules/@ohos/hvigor/bin/hvigor.js --mode module -p product=default -p module=entry@default assembleHap --no-daemon --no-parallel > "$OUT/hap-build.log" 2>&1 || true
HAP_REL=entry/build/default/outputs/default/entry-default-unsigned.hap
if [ -f "$HAP_REL" ]; then
  DEST=$WS/build/mhgu-xx-ohos/MHGU-Recomp-v2-unsigned.hap
  cp "$HAP_REL" "$DEST"
  echo "[hap] OK -> $DEST ($(du -h "$DEST" | cut -f1))"
  md5sum "$DEST"
else
  echo "[hap] FAIL"; grep -iE "ERROR" "$OUT/hap-build.log" | head -20; tail -25 "$OUT/hap-build.log"
fi
