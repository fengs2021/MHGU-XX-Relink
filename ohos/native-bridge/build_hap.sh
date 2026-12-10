#!/usr/bin/env bash
set -eo pipefail
WS=/mnt/d/Users/liqih/Documents/deepseek-harness/default-workspace
SRC=$WS/MHGU-Relink/ohos/mhgu-hap
BUILD=/root/mhgu-hap-build
SDK=/root/ohos-hms/sdk-hms-4052b12129c566db2033
LOG=/root/mhgu-hap-build.log
NODE_MODULES=$WS/legado-harmonyos/node_modules
rm -rf $BUILD && mkdir -p $BUILD
rsync -a --exclude 'node_modules' --exclude 'build' --exclude '.git' --exclude 'oh_modules' --exclude '.hvigor' --exclude '.cxx' "$SRC/" "$BUILD/proj/" >/dev/null
ln -sfn "$NODE_MODULES" "$BUILD/proj/node_modules"
# 手工铺 oh_modules（无 ohpm），否则 NAPI import 返回 undefined
bash /root/build/mhgu-ohos/link_ohmodules.sh "$BUILD/proj"
printf 'sdk.dir=%s\n' "$SDK" > "$BUILD/proj/local.properties"
cd "$BUILD/proj"
echo "[mhgu-hap] build"
env -u DEVECO_SDK_HOME HVIGOR_USER_HOME=/root/ohos-sdk-build/hvigor-home OHOS_BASE_SDK_HOME="$SDK" PATH="/mnt/e/tools/ohbuild/jdk/bin:$PATH" \
  node --max-old-space-size=8192 node_modules/@ohos/hvigor/bin/hvigor.js \
  --mode module -p product=default -p module=entry@default assembleHap --no-daemon --no-parallel > "$LOG" 2>&1 || true
HAP_REL=entry/build/default/outputs/default/entry-default-unsigned.hap
if [ -f "$HAP_REL" ]; then
  OUT=$WS/build/mhgu/ohos-port/MHGU-Recomp-OHOS-unsigned.hap
  cp "$HAP_REL" "$OUT"
  echo "[mhgu-hap] OK -> $OUT ($(du -h "$OUT" | cut -f1))"
  md5sum "$OUT"
else
  echo "[mhgu-hap] FAIL"
  grep -iE "ERROR" "$LOG" | head -25
  tail -30 "$LOG"
fi
