#!/usr/bin/env bash
set +e
WS=/mnt/d/Users/liqih/Documents/deepseek-harness/default-workspace
B=$WS/MHGU-XX-OHOS
SDK=/root/ohos-hms/sdk-hms-4052b12129c566db2033/26.0.0/native
OHOS=$SDK/llvm/bin/clang
OHOSXX=$SDK/llvm/bin/clang++
TARGET="--target=aarch64-linux-ohos --sysroot=$SDK/sysroot"
OUT=$WS/build/mhgu-xx-ohos
RLD=/root/build/relink/deps/out/arm64-v8a
FF=/root/build/mhgu-ohos/ffmpeg-out/lib
FFINC=/root/build/mhgu-ohos/ffmpeg-out/include
SHC=/root/build/relink/deps/out/arm64-v8a/shaderc/build-ohos/libshaderc/libshaderc_combined.a   # OHOS build (the Android one needs std::__ndk1 which no OHOS lib exports -> dlopen fails)
ZLIB=/root/build/mhgu-ohos/zlib-ohos/libz.a
# OHOS video driver MUST come from the SDL built with -DSDL_OHOSVIDEO=ON: core_entry.cpp calls
# SDL_OHOS_SetWindow, which sdl3-static/libSDL3.a does not define. With the wrong archive the symbol
# stays UND, dlopen(libmhgucore.so, RTLD_NOW) fails, every mhgu.* call returns undefined/ -1 and
# the game never starts (probe = -1, direct_probe.log never appears).
SDLA=/root/build/mhgu-ohos/sdl3-ohos/libSDL3.a
SDLINC=$RLD/sdl3/include
COMPAT=/root/build/mhgu-ohos/compat-include
ZSTDS=/tmp/zstd-1.5.7
O=$OUT/obj
mkdir -p "$OUT"
cd "$B"
fail() { echo "FAILED: $1"; grep "error:" "$OUT/errors.log" 2>/dev/null | head -15; exit 1; }
INC="-I$COMPAT -Iruntime -I$SDLINC -Ithird_party/volk -Ithird_party/vk_mem_alloc -Ithird_party -I. -I$RLD/shaderc/include -I$FFINC -Ithird_party/cimgui -Ithird_party/cimgui/imgui -Ithird_party/fsr-vulkan/upstream/ffx-1.1.4/sdk/include -Ithird_party/fsr-vulkan/include -I$ZSTDS/lib -Ithird_party/enet/include -Ithird_party/sgsr2/src"
RTFLAGS="-O2 -g -fno-strict-aliasing -Wall -Wno-unused-function -w -D__OHOS__ -DSDL_MAIN_HANDLED -DMHGU_VERSION=\"0.21.8-ohos\" -fPIC $INC"
GENFLAGS="-O2 -fno-strict-aliasing -ffp-contract=off -fno-math-errno -Wno-return-type -Wno-unused-label -Wno-parentheses-equality -Wno-unused-value -Iruntime -fPIC"
RT_SRC=$(ls runtime/*.c runtime/hle/*.c runtime/services/*.c runtime/net/*.c runtime/nvn/objects.c runtime/nvn/cmdbuf.c runtime/nvn/nvn_args.c runtime/nvn/tegra.c runtime/nvn/formats.c runtime/nvn/backend_null.c runtime/nvn/astc.c runtime/nvn/bcn.c runtime/nvn/maxwell/translate.c runtime/nvn/vulkan/*.c | grep -v "platform/linux\|platform/windows\|platform/android\|platform/ohos")
RT_SRC="$RT_SRC updater/sha256.c runtime/cloud_stub.c"
RT_SRC="$RT_SRC runtime/platform/ohos.c"
GEN_SRC=$(ls generated/main/*.c generated/sdk/*.c)
rm -f "$OUT/errors.log"
if [ ! -f "$OUT/libzstd.a" ]; then
  echo "[zstd] building..."
  ZO=$OUT/zstd-obj; mkdir -p $ZO
  ZFLAGS="-O2 -fPIC -DZSTD_DISABLE_ASM -DZSTD_LEGACY_SUPPORT=0 -DZSTD_NO_TRACE -DXXH_NAMESPACE=ZSTD_"
  for f in $ZSTDS/lib/common/entropy_common.c $ZSTDS/lib/common/fse_decompress.c $ZSTDS/lib/common/zstd_common.c $ZSTDS/lib/common/xxhash.c $ZSTDS/lib/common/error_private.c $ZSTDS/lib/common/pool.c $ZSTDS/lib/common/threading.c $ZSTDS/lib/common/debug.c $ZSTDS/lib/compress/fse_compress.c $ZSTDS/lib/compress/hist.c $ZSTDS/lib/compress/huf_compress.c $ZSTDS/lib/compress/zstd_compress.c $ZSTDS/lib/compress/zstd_compress_literals.c $ZSTDS/lib/compress/zstd_compress_sequences.c $ZSTDS/lib/compress/zstd_compress_superblock.c $ZSTDS/lib/compress/zstd_double_fast.c $ZSTDS/lib/compress/zstd_fast.c $ZSTDS/lib/compress/zstd_lazy.c $ZSTDS/lib/compress/zstd_ldm.c $ZSTDS/lib/compress/zstd_opt.c $ZSTDS/lib/compress/zstdmt_compress.c $ZSTDS/lib/compress/zstd_preSplit.c $ZSTDS/lib/compress/zstd_preSplit.c $ZSTDS/lib/decompress/huf_decompress.c $ZSTDS/lib/decompress/zstd_ddict.c $ZSTDS/lib/decompress/zstd_decompress.c $ZSTDS/lib/decompress/zstd_decompress_block.c; do
    $OHOS $TARGET $ZFLAGS -I$ZSTDS/lib -I$ZSTDS/lib/common -I$ZSTDS/lib/compress -I$ZSTDS/lib/decompress -c "$f" -o "$ZO/$(basename $f .c).o" 2>>"$OUT/errors.log" || fail "zstd $f"
  done
  $SDK/llvm/bin/llvm-ar rcs "$OUT/libzstd.a" $ZO/*.o && echo "[zstd] ok"
fi
echo "[1/6] runtime C..."
for f in $RT_SRC; do
  o="$O/rt_$(echo "$f" | sed "s|/|_|g;s|.c$|.o|")"
  mkdir -p "$(dirname "$o")"
  if [ -f "$o" ] && [ "$o" -nt "$f" ]; then continue; fi
  $OHOS $TARGET $RTFLAGS -c "$f" -o "$o" 2>>"$OUT/errors.log" &
  while [ "$(jobs -r | wc -l)" -ge 8 ]; do wait -n; done
done
wait
N=$(grep -c "error:" "$OUT/errors.log" 2>/dev/null)
if [ "${N:-0}" -gt 0 ]; then echo "runtime C errors ($N):"; grep "error:" "$OUT/errors.log" | head -25; exit 1; fi
echo "runtime C ok"
echo "[2/6] runtime C++..."
for f in runtime/touch.cpp runtime/cloud_ui.cpp runtime/overlay.cpp runtime/settings_panel.cpp runtime/binding_view.cpp runtime/forge_imgui.cpp runtime/perfstats.cpp runtime/nvn/vulkan/vma.cpp; do
  [ -f "$f" ] || continue
  o="$O/cxx_$(echo "$f" | sed "s|/|_|g;s|.cpp$|.o|")"
  if [ -f "$o" ] && [ "$o" -nt "$f" ]; then continue; fi
  $OHOSXX $TARGET -std=c++20 $RTFLAGS -c "$f" -o "$o" 2>>"$OUT/errors.log" || fail "$f"
done
for f in runtime/net/ryusrv/*.cpp; do
  o="$O/ryu_$(basename "$f" .cpp).o"
  if [ -f "$o" ] && [ "$o" -nt "$f" ]; then continue; fi
  $OHOSXX $TARGET -std=c++20 -O2 -w -Iruntime/net/ryusrv/shim -Iruntime/net/ryusrv -fPIC -c "$f" -o "$o" 2>>"$OUT/errors.log" || fail "$f"
done
IMGUI=third_party/cimgui
for f in $IMGUI/cimgui.cpp $IMGUI/imgui/imgui.cpp $IMGUI/imgui/imgui_draw.cpp $IMGUI/imgui/imgui_tables.cpp $IMGUI/imgui/imgui_widgets.cpp $IMGUI/imgui/imgui_demo.cpp $IMGUI/imgui/backends/imgui_impl_vulkan.cpp; do
  o="$O/imgui_$(basename "$f" .cpp).o"
  if [ -f "$o" ] && [ "$o" -nt "$f" ]; then continue; fi
  $OHOSXX $TARGET -std=c++20 -O2 -g -DCIMGUI_NO_EXPORT -w -fPIC -I$IMGUI -I$IMGUI/imgui -c "$f" -o "$o" 2>>"$OUT/errors.log" || fail "$f"
done
for f in third_party/enet/callbacks.c third_party/enet/compress.c third_party/enet/host.c third_party/enet/list.c third_party/enet/packet.c third_party/enet/peer.c third_party/enet/protocol.c third_party/enet/unix.c; do
  o="$O/enet_$(basename "$f" .c).o"
  if [ -f "$o" ] && [ "$o" -nt "$f" ]; then continue; fi
  $OHOS $TARGET -O2 -w -Ithird_party/enet/include -DHAS_FCNTL -DHAS_POLL -DHAS_GETADDRINFO -DHAS_GETNAMEINFO -DHAS_INET_PTON -DHAS_INET_NTOP -DHAS_MSGHDR_FLAGS -DHAS_SOCKLEN_T -fPIC -c "$f" -o "$o" 2>>"$OUT/errors.log" || fail "$f"
done
FSR=third_party/fsr-vulkan
FFX=$FSR/upstream/ffx-1.1.4/sdk
FFXINC="-I$FSR/include -I$FFX/include -I$FFX/src/shared -I$FFX/src/components -I$FFX/src/backends/shared -I$FFX/src/backends/shared/blob_accessors"
$OHOS $TARGET -std=c11 -O2 -w -DFFX_VK_PORTABLE_HAS_FSR3_UPSCALER=1 -DFFX_FSR3UPSCALER=1 -DDISABLE_FFX_DEBUG_BREAK=1 -fPIC $INC $FFXINC -c $FSR/src/ffx_vk_portable.c -o "$O/fsr_portable.o" 2>>"$OUT/errors.log" || fail fsr_portable
$OHOS $TARGET -std=c11 -O2 -w -DFFX_VK_PORTABLE_HAS_FSR3_UPSCALER=1 -DFFX_FSR3UPSCALER=1 -DFFX_GPU_DIR=\"$FFX/include/FidelityFX/gpu\" -DFFX_PASS_DIR=\"$FFX/src/backends/vk/shaders/fsr3upscaler\" -fPIC $INC $FFXINC -c $FSR/src/ffx_fsr3_glsl.c -o "$O/fsr_glsl.o" 2>>"$OUT/errors.log" || fail fsr_glsl
$OHOSXX $TARGET -std=c++17 -O2 -w -DFFX_VK_PORTABLE_HAS_FSR3_UPSCALER=1 -DFFX_FSR3UPSCALER=1 -DDISABLE_FFX_DEBUG_BREAK=1 -fPIC $INC $FFXINC -include $FSR/src/ffx_1_1_4_portability.hpp -c $FSR/src/ffx_vk_fsr3_portable.cpp -o "$O/fsr_fsr3p.o" 2>>"$OUT/errors.log" || fail fsr_fsr3p
echo 'extern "C" void ffxVkPortableLogf(const char* format, ...);' > "$OUT/fsr_log_decl.h"
$OHOSXX $TARGET -std=c++17 -O2 -w -DFFX_VK_PORTABLE_HAS_FSR3_UPSCALER=1 -DFFX_FSR3UPSCALER=1 -fPIC $INC $FFXINC -include "$OUT/fsr_log_decl.h" -c $FSR/src/ffx_fsr3_shaderblobs.cpp -o "$O/fsr_blobs.o" 2>>"$OUT/errors.log" || fail fsr_blobs
for f in shared/ffx_assert shared/ffx_message shared/ffx_object_management shared/ffx_breadcrumbs_list components/fsr3upscaler/ffx_fsr3upscaler backends/vk/ffx_vk backends/shared/ffx_shader_blobs; do
  o="$O/fsr_$(basename "$f").o"
  if [ -f "$o" ] && [ "$o" -nt "$f" ]; then continue; fi
  $OHOSXX $TARGET -std=c++17 -O2 -w -DFFX_VK_PORTABLE_HAS_FSR3_UPSCALER=1 -DFFX_FSR3UPSCALER=1 -fPIC $INC $FFXINC -include $FSR/src/ffx_1_1_4_portability.hpp -c "$FFX/src/$f.cpp" -o "$o" 2>>"$OUT/errors.log" || fail "$f"
done
$OHOS $TARGET -std=c11 -O2 -w -DSGSR2_GLSL_DIR="\"$B/third_party/sgsr2/glsl\"" -fPIC -Ithird_party/sgsr2/src -c third_party/sgsr2/src/sgsr2_glsl.c -o "$O/sgsr2_glsl.o" 2>>"$OUT/errors.log" || fail sgsr2
N=$(grep -c "error:" "$OUT/errors.log" 2>/dev/null)
if [ "${N:-0}" -gt 0 ]; then echo "C++ errors ($N):"; grep "error:" "$OUT/errors.log" | head -25; exit 1; fi
echo "runtime C++ ok"
echo "[3/6] game code..."
for f in $GEN_SRC; do
  o="$O/gen_$(echo "$f" | sed "s|generated/||;s|/|_|g;s|.c$|.o|")"
  if [ -f "$o" ] && [ "$o" -nt "$f" ]; then continue; fi
  $OHOS $TARGET $GENFLAGS -c "$f" -o "$o" 2>>"$OUT/errors.log" &
  while [ "$(jobs -r | wc -l)" -ge 8 ]; do wait -n; done
done
wait
$OHOS $TARGET $GENFLAGS -c tools/gamelib_entry.c -o "$O/gen_gamelib_entry.o" 2>>"$OUT/errors.log" || fail gamelib_entry
N=$(grep -c "error:" "$OUT/errors.log" 2>/dev/null)
if [ "${N:-0}" -gt 0 ]; then echo "gen errors ($N):"; grep "error:" "$OUT/errors.log" | head -15; exit 1; fi
echo "game code ok"
echo "[4/6] link libmhgucore.so..."
RTOBJS=$(find "$O" -maxdepth 1 \( -name "rt_*.o" -o -name "cxx_*.o" -o -name "ryu_*.o" -o -name "imgui_*.o" -o -name "enet_*.o" -o -name "fsr_*.o" -o -name "sgsr2_glsl.o" -o -name "napi_*.o" -o -name "napi_*.o" \) | tr "\n" " ")
SYS=$SDK/sysroot/usr/lib/aarch64-linux-ohos
$OHOSXX $TARGET -shared -fPIC -fuse-ld=lld -Wl,--no-undefined -Wl,-soname,libmhgucore.so -Wl,-z,max-page-size=16384 -Wl,--export-dynamic -Wl,--exclude-libs,ALL -w $RTOBJS -Wl,--whole-archive $FF/libavformat.a $FF/libavcodec.a $FF/libavutil.a -Wl,--no-whole-archive $SHC $ZLIB $SDLA "$OUT/libzstd.a" -L$SYS -lvulkan -lnative_window -lohaudio -lohgame_controller.z -lohinputmethod -lhilog_ndk.z -lace_napi.z -lz -ldl -lm -lpthread -o "$OUT/libmhgucore.so" 2>"$OUT/core-link.log"
echo "core link rc=$?"
grep "undefined" "$OUT/core-link.log" 2>/dev/null | head -25
ls -la "$OUT/libmhgucore.so" 2>/dev/null
echo "[5/6] link libmhgugame.so..."
GENOBJS=$(find "$O" -maxdepth 1 -name "gen_*.o" | tr "\n" " ")
$OHOSXX $TARGET -shared -fPIC -fuse-ld=lld -Wl,-soname,libmhgugame.so -Wl,-z,max-page-size=16384 -w -L"$OUT" -lmhgucore $GENOBJS -o "$OUT/libmhgugame.so" 2>"$OUT/game-link.log"
echo "game link rc=$?"
grep "undefined" "$OUT/game-link.log" 2>/dev/null | head -20
ls -la "$OUT/libmhgugame.so" 2>/dev/null
echo "[6/6] done"
