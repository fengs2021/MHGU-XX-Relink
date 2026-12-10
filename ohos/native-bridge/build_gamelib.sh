#!/usr/bin/env bash
set +e
SDK=/root/ohos-hms/sdk-hms-4052b12129c566db2033/26.0.0/native
CLANG=$SDK/llvm/bin/clang
B=/root/build/relink
OUT=/root/build/mhgu-ohos
GID=4dbb66b724c00bf3
# 1. compile gamelib_entry.c
$CLANG --target=aarch64-linux-ohos --sysroot=$SDK/sysroot -fPIC -O2 -fno-strict-aliasing -ffp-contract=off -fno-math-errno -fvisibility=hidden -w -I$B/runtime -DGAMELIB_ID=\"$GID\" -c $B/tools/gamelib_entry.c -o $OUT/gamelib_entry.o 2>&1 | head -5
echo "gamelib_entry rc=$?"
$SDK/llvm/bin/llvm-nm $OUT/gamelib_entry.o 2>/dev/null | grep mhgugame_tables | head -3
# 2. game objs list (exclude core objs)
grep 'mhgu-ohos/obj/' $OUT/all-objects.txt > $OUT/game-objects.txt
echo "game objs=$(wc -l < $OUT/game-objects.txt)"
# 3. link libmhgugame.so
$CLANG --target=aarch64-linux-ohos --sysroot=$SDK/sysroot -shared -fPIC -fuse-ld=lld \
  -Wl,--build-id=sha1 -Wl,-z,max-page-size=16384 -Wl,--allow-shlib-undefined \
  -Wl,--export-dynamic \
  @$OUT/game-objects.txt $OUT/gamelib_entry.o -L$OUT -lmhgucore -Wl,-rpath,'$ORIGIN' -o $OUT/libmhgugame.so 2>$OUT/gamelib-link.log
echo "gamelib link rc=$?"
grep -iE 'undefined symbol|error' $OUT/gamelib-link.log | head -10
ls -la $OUT/libmhgugame.so 2>/dev/null
$SDK/llvm/bin/llvm-nm -D $OUT/libmhgugame.so 2>/dev/null | grep -i mhgugame_tables | head -3