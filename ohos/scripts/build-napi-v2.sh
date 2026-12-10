#!/usr/bin/env bash
# NAPI bridge objects for the upstream-base OHOS build
set +e
WS=/mnt/d/Users/liqih/Documents/deepseek-harness/default-workspace
B=$WS/MHGU-XX-OHOS
SDK=/root/ohos-hms/sdk-hms-4052b12129c566db2033/26.0.0/native
OHOS=$SDK/llvm/bin/clang
OHOSXX=$SDK/llvm/bin/clang++
TARGET="--target=aarch64-linux-ohos --sysroot=$SDK/sysroot"
OUT=$WS/build/mhgu-xx-ohos
RLD=/root/build/relink/deps/out/arm64-v8a
SDLINC=$RLD/sdl3/include
COMPAT=/root/build/mhgu-ohos/compat-include
O=$OUT/obj
INC="-I$COMPAT -I$B/runtime -I$SDLINC -Ithird_party/cimgui -Ithird_party/cimgui/imgui"
cd "$B"
NB=ohos/native-bridge
rm -f "$OUT/napi-errors.log"
for f in core_entry.cpp ohos_gamepad.cpp ohos_inputmethod.cpp mhgu_stub.cpp; do
  [ -f "$NB/$f" ] || continue
  o="$O/napi_$(basename "$f" .cpp).o"
  [ -f "$o" ] && continue
  $OHOSXX $TARGET -std=c++17 -fPIC -O2 -w -D__OHOS__ -DSDL_MAIN_HANDLED $INC -c "$NB/$f" -o "$o" 2>>"$OUT/napi-errors.log" || echo "FAILED: napi $f"
done
for f in ohos_compat.c; do
  [ -f "$NB/$f" ] || continue
  o="$O/napi_$(basename "$f" .c).o"
  [ -f "$o" ] && continue
  $OHOS $TARGET -fPIC -O2 -w $INC -c "$NB/$f" -o "$o" 2>>"$OUT/napi-errors.log" || echo "FAILED: napi $f"
done
N=$(grep -c "error:" "$OUT/napi-errors.log" 2>/dev/null)
if [ "${N:-0}" -gt 0 ]; then echo "NAPI errors: $N"; grep "error:" "$OUT/napi-errors.log" | head -30; exit 1; fi
ls "$O"/napi_*.o
echo "NAPI ok"
