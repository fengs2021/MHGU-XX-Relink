# OHOS(aarch64) 预编译依赖审计报告

- 生成人：deps-audit（只读审计，未改动任何依赖、未重编、未 commit）
- 生成时间：2026-12-14
- 环境文件：`ohos/scripts/deps.env`（可直接 `source`，内含 `deps_env_check` 自检）
- 全部数字来自本机实跑命令，命令附在每节末尾。

## 0. 工具链

| 项 | 值 | 证据 |
| --- | --- | --- |
| SDK 根 | `/root/ohos-hms/sdk-hms-4052b12129c566db2033/26.0.0/native` → 软链 `/root/sdk/native` | `ls -ld`（是 symlink，两条路径等价） |
| sysroot | `$SDK/sysroot` | `ls -d` |
| clang | `$SDK/llvm/bin/clang` → `clang-15` | `ls -l` |
| clang++ | `$SDK/llvm/bin/clang++` → `clang` | `ls -l` |
| readelf | `$SDK/llvm/bin/llvm-readelf` → `llvm-readobj` | `ls -l` |
| ar / nm | `$SDK/llvm/bin/llvm-ar`（16.7 MB）、`$SDK/llvm/bin/llvm-nm`（17.0 MB） | `ls -l` |

**关键 ABI 事实（比 ndk1 检测更根本）**：本 SDK 的 libc++ 使用内联命名空间 **`std::__n1`（mangled `St4__n1`）**，不是 Android NDK 的 `std::__ndk1`，也不是上游 `std::__1`。
证据：`llvm-nm -D libc++_shared.so | grep -c St4__n1` = **1893**，`grep -c St6__ndk1` = **0**
（例：`_ZNKSt4__n110error_code7messageEv`、`_ZNKSt4__n113basic_ostreamIcNS_11char_traitsIcEEE6sentryC1ERS3_`）。

因此"ndk1 残留 = 0"只是必要条件；真正的判据是 **`St4__n1` 存在**（说明对上了本 SDK 的 libc++）。下表两列都给了。

## 1. 静态库审计

| 依赖 | 路径 | 大小 | mtime | 目标架构 | `St6__ndk1` 残留 | `St4__n1`（本 SDK libc++） | OHOS 符号证据 | 结论 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| SDL3（新，带 OHOS 驱动） | `/root/build/mhgu-ohos/sdl3-ohos/libSDL3.a` | 6,028,758 B (5.75 MiB) | 2026-12-08 17:35:01 | ELF64 / AArch64（238/238 成员） | 0 | 0（纯 C 库） | `SDL_OHOS_FlushRing`、`SDL_OHOS_SetWindow`（2 个）；另有 `OHOS_VideoInit/Quit`、`OHOS_CreateWindow/DestroyWindow/SetWindowSize`、`OHOS_Vulkan_*` 5 个、`OHOS_bootstrap`、`OHOSAUDIO_bootstrap`；未解析 `OH_Audio*` 21 个（→ 需 `-lohaudio`） | **可用** |
| SDL3（旧，无 OHOS 视频驱动） | `/root/build/mhgu-ohos/sdl3-static/libSDL3.a` | 5,375,686 B (5.13 MiB) | 2026-12-07 19:52:25 | ELF64 / AArch64（239/239 成员） | 0 | 0 | `SDL_OHOS` 命中 **0**；`OHOS_VideoInit` **0**；只有 `SDL_DUMMY_*` / `SDL_OFFSCREEN_*` | **不可用（仅作对照）** |
| shaderc | `/root/build/relink/deps/out/arm64-v8a/shaderc/build-ohos/libshaderc/libshaderc_combined.a` | 26,728,440 B (25.5 MiB) | 2026-12-07 21:56:14 | ELF64 / AArch64（260/260 成员） | 0 | **17,913**（含 `_ZNSt4__n1…`，如 `_ZNKSt4__n16locale9use_facetERNS0_2idE`） | `shaderc_*` 导出 45 个（`shaderc_compile_into_spv`、`shaderc_compile_options_*` …）；内含 glslang/SPIRV-Tools 符号 24,865 个 | **可用** |
| zlib | `/root/build/mhgu-ohos/zlib-ohos/libz.a` | 52,904 B (51.7 KiB) | 2026-12-07 19:39:11 | ELF64 / AArch64（8/8 成员） | 0 | 0（纯 C） | 导出 `inflate`/`deflate`/`compress2`/`uncompress`/`zlibVersion`；版本串 `1.3.2.1-motley` | **可用（头文件版本有差异，见 §5）** |
| FFmpeg avutil | `/root/build/mhgu-ohos/ffmpeg-out/lib/libavutil.a` | 1,024,360 B (1000 KiB) | 2026-12-07 17:26:15 | ELF64 / AArch64（102/102） | 0 | 0 | 665 个 `T`；`LIBAVUTIL_VERSION_MAJOR=61`/MINOR=1 | **可用（但含非 PIC NEON 目标，见 §3/§4）** |
| FFmpeg avcodec | `/root/build/mhgu-ohos/ffmpeg-out/lib/libavcodec.a` | 2,382,852 B (2.27 MiB) | 2026-12-07 17:26:15 | ELF64 / AArch64（132/132） | 0 | 0 | 761 个 `T`；pkgconfig `Version: 63.1.102` | **可用** |
| FFmpeg avformat | `/root/build/mhgu-ohos/ffmpeg-out/lib/libavformat.a` | 671,324 B (655 KiB) | 2026-12-07 17:26:15 | ELF64 / AArch64（44/44） | 0 | 0 | 339 个 `T` | **可用** |
| libc++_shared.so | `/root/ohos-hms/.../26.0.0/native/llvm/lib/aarch64-linux-ohos/libc++_shared.so`（与同目录 `c++/libc++_shared.so` 同文件，md5 `2ff981dc…45f7`） | 1,262,248 B (1.20 MiB) | 2026-11-12 23:09:03 | ELF64 / DYN / AArch64 | 0 | 1893 | SONAME `libc++_shared.so`，NEEDED `libc.so`；导出 `T` 921 个 | **可用，必须随包** |
| zstd | — | — | — | — | — | — | — | **缺失**：全机无 aarch64-OHOS `libzstd.a`/`.so`；仅主机 `/usr/lib/x86_64-linux-gnu/libzstd.so.1`（架构不符） |

Android 残留二次检测（比 ndk1 更宽的符号面）：`ANativeWindow` / `AInputEvent` / `__android_log_print` / `ANativeActivity` / `ALooper` 在 SDL3 与 FFmpeg 三库里计数全为 **0**；shaderc 同样 0。

使用的命令（逐库）：
```bash
RE=$SDK/llvm/bin/llvm-readelf; NM=$SDK/llvm/bin/llvm-nm
$RE -h  <lib>.a | grep -E '^ +Class:|^ +Machine:' | sort | uniq -c   # 成员级架构统计
$NM <lib>.a | grep -c 'St6__ndk1'    ; $NM <lib>.a | grep -c 'St4__n1'
$NM --defined-only <lib>.a | grep 'SDL_OHOS'                          # SDL3 专项
```
（`llvm-readelf`/`llvm-nm` 直接吃 `.a`，无需解包；输出形如 `File: libz.a(adler32.o)`。）

## 2. OHOS 系统动态库（`ls $SDK/sysroot/usr/lib/aarch64-linux-ohos/` 实测）

全部为 `ELF64 AArch64 DYN`、SONAME 与文件名一致、`St6__ndk1`=0。均为 SDK 内的**链接桩库**（体积 5–23 KB，真机同名库覆盖）：

| -l 名称 | 真实文件名 | 大小 | mtime | 结论 |
| --- | --- | --- | --- | --- |
| `-lace_napi.z` | `libace_napi.z.so` | 15,520 B | 2026-11-12 23:08:51 | 存在 |
| `-lhilog_ndk.z` | `libhilog_ndk.z.so` | 5,288 B | 同上 | 存在 |
| `-lnative_window` | `libnative_window.so` | 7,464 B | 同上 | 存在 |
| `-lohaudio` | `libohaudio.so` | 20,008 B | 同上 | 存在 |
| `-lohgame_controller.z` | `libohgame_controller.z.so` | 10,960 B | 同上 | 存在 |
| `-lohinputmethod` | `libohinputmethod.so` | 10,824 B | 同上 | 存在 |
| `-lvulkan` | `libvulkan.so` | 18,536 B | 同上 | 存在 |
| `-lEGL` | `libEGL.so` | 7,520 B | 同上 | 存在 |
| `-lGLESv3` | `libGLESv3.so` | 22,968 B | 同上 | 存在 |
| `-lnative_image` | `libnative_image.so` | 6,600 B | 同上 | 存在 |
| `-lpixelmap` | `libpixelmap.so` | 10,032 B | 同上 | 存在 |
| `-limage_source` | `libimage_source.so` | 9,520 B | 同上 | 存在 |
| `-lrawfile.z` | `librawfile.z.so` | 6,776 B | 同上 | 存在 |
| `-lz` | `libz.so` | 8,936 B | 同上 | 存在（与静态 `libz.a` 二选一，勿同时链接） |

**`libzstd.so`：sysroot 中不存在**（`ls | grep zstd` 空）。清单里要求的 14 个 so 全部命中，无缺项。

## 3. 链接实测（决定性证据）

统一用 `$SDK/llvm/bin/clang --target=aarch64-linux-ohos --sysroot=$SDK/sysroot`。

**A) 可执行文件 + 全量 `--whole-archive`：rc=0，零未解析符号**
```bash
clang --target=aarch64-linux-ohos --sysroot=$SDK/sysroot -o strict_exe m.o \
  -Wl,--start-group -Wl,--whole-archive \
    sdl3-ohos/libSDL3.a ffmpeg-out/lib/libavformat.a ffmpeg-out/lib/libavcodec.a \
    ffmpeg-out/lib/libavutil.a zlib-ohos/libz.a shaderc…/libshaderc_combined.a \
  -Wl,--no-whole-archive -Wl,--end-group \
  -L$SDK/sysroot/usr/lib/aarch64-linux-ohos \
  -lohaudio -lnative_window -lace_napi.z -lnative_image -lpixelmap -limage_source \
  -lrawfile.z -lhilog_ndk.z -lohgame_controller.z -lohinputmethod -lvulkan -lEGL -lGLESv3 -lz -lc++ -lm -ldl
# rc=0，产物 15,990,840 B
```
产物 NEEDED 正好是：`libohaudio.so libnative_window.so libace_napi.z.so libnative_image.so libpixelmap.so libimage_source.so librawfile.z.so libhilog_ndk.z.so libohgame_controller.z.so libohinputmethod.so libvulkan.so libEGL.so libGLESv3.so libz.so **libc++_shared.so** libc.so`。
→ 六个静态库 + 这套 `-l` 组合**自洽**，不需要任何额外依赖（zstd 确实用不上）。

**B) 共享库（`-shared -Wl,--no-undefined`）：失败，原因在 FFmpeg avutil**
```
ld.lld: error: relocation R_AARCH64_ADR_PREL_PG_HI21 cannot be used against symbol
 'ff_tx_tab_32_float'; recompile with -fPIC
 >>> defined in libavutil.a(tx_float.o) / referenced by tx_float_neon.o
```
即 `libavutil.a` 里的 `tx_float.o`/`tx_float_neon.o` 是**非 PIC** 编译的，不能直接进 `.so`。做可执行文件不受影响。

## 4. 给构建脚本的注意事项

1. **`SDL_LIB` 必须 `--whole-archive`**：SDL 的视频/音频驱动在 `SDL_*bootstrap` 表里靠指针引用，普通归档规则会把 `OHOS_bootstrap`/`OHOSAUDIO_bootstrap`/各 `*_RenderDriver` 整片丢弃，表现为运行时"没有可用视频驱动"。同理 `shaderc_combined.a` 内的 glslang 注册表（SPIRV 前端/优化 pass）建议同样全量拉入。
2. **FFmpeg 三库用 `--start-group … --end-group` 包住**，avformat→avcodec→avutil 互相反向引用较多，避免顺序敏感；三库**不要** whole-archive（体积暴涨且会拉进未用的 codec/协议）。
3. **`--exclude-libs,ALL`**：成品 `.so`/可执行文件里不要把 SDL3、FFmpeg、shaderc、zlib 的符号导出（否则和系统 `libz.so`、其它组件重名冲突）。SDL3 的公开 API 若要给 JNI/napi 层用，单独用 version script 或 `--dynamic-list` 放行。
4. **链接顺序建议**：`app objects` → `libSDL3.a(whole)` → `libavformat.a libavcodec.a libavutil.a(group)` → `libshaderc_combined.a(whole)` → `libz.a` → `$OHOS_SYS_LIBS` → `-lc++ -lm -ldl`。
5. **`libc++_shared.so` 必须随 HAP 打包**（`libs/arm64-v8a/libc++_shared.so`）。`-lc++` 能解析是因为 clang 会带上 `$SDK/llvm/lib/aarch64-linux-ohos` 这个默认库搜索路径；设备上并不保证有该库。同时设备上的 `libc++_shared.so` 必须与本包**同一 SDK 版本**（inline namespace 必须是 `std::__n1`），混入 NDK 的 `__ndk1` 版本会直接符号找不到。
6. **做 `.so` 而非可执行文件时**：`libavutil.a` 需要 `-fPIC` 重编（或 `-Wl,-z,notext` 之类的不可靠绕过），当前 avutil 是 non-PIC（见 §3 B）。这条**只影响 shared 产物**。
7. **不要同时链 `libz.a` 和 `-lz`**：重复定义/顺序问题；本清单里 `-lz` 出现在 `OHOS_SYS_LIBS` 中，若已显式链接静态 `ZLIB_LIB`，从 `OHOS_SYS_LIBS` 里去掉 `-lz`。
8. **SDL3 依赖未解析的 `OH_Audio*`（21 个）**，所以 `-lohaudio` 是硬需求，不能省。
9. `TARGET` 必须带 `--sysroot=$SYSROOT`，否则 `-lohaudio` 等会去主机路径找。
10. 该 SDK 全部依赖为 `.a` + 系统桩 `.so`，`-Wl,--no-undefined` 在可执行文件上可放心开启做 CI 卡口。

## 5. 需要留意 / 未能确认项（不猜）

1. **zlib 头文件与库版本不一致**：库内版本串 `1.3.2.1-motley`，而唯一可用头文件是 sysroot 的 `zlib.h`（`ZLIB_VERSION "1.3.1"`）。所有公开 API/ABI（`inflate`/`deflate`/`compress2`/`z_stream` 布局）在该区间稳定，实链通过（§3 A），故判可用；但**没有找到与 `libz.a` 配套的 zlib 源码/头文件目录**（`/root/build/mhgu-ohos/zlib-ohos` 只有 `.o` 和 `libz.a`，`find -name zlib.h` 全盘只命中 sysroot）。
2. **`ZSTD_LIB` 缺失**：`find /root -maxdepth 7 -name 'libzstd*.a'` 空、sysroot 无 `libzstd.so`、`$D | grep zstd` 空。已实测三个 FFmpeg 库 `ZSTD_` 未定义符号数 = 0，因此当前链接链**不依赖** zstd；若后续要开 zstd 解码，必须新编 OHOS 目标 libzstd。
3. **SDL3 `build.log` 里没有 `--target=` 字样**（`grep -oE -- '--target=[^ ]+'` 空），只有 `--gcc-toolchain=<OHOS SDK>` 的 warning。架构结论来自 ELF 头（238/238 成员 AArch64）与 CMakeCache 的 OHOS 工具链路径，不来自日志。
4. **`SDL_INC` 指向的是构建源码树** `/root/build/relink/deps/src/SDL3-3.4.18/include`（`SDL3/SDL.h` 存在、实测可编译通过），该目录里**没有** `SDL_build_config.h` 一类生成头（生成头在 `sdl3-ohos/include-config-release/build_config/`）。消费方如果只用公开 API 够用；若要 include SDL 内部头或跑 SDL 自带测试，需要额外 `-I sdl3-ohos/include-config-release`。SDK 里没有安装版 SDL3 头（`find /root -name 'SDL.h' -path '*SDL3*'` 只命中源码树）。
5. **系统 so 为链接桩**：体积 5–23 KB，明显不是真实实现（真机由系统同名库提供）。它们的 dynsym 与 SONAME 已核对正常，但**没有任何真机/模拟器上的运行验证**，运行期符号是否齐全未测。
6. **旧 SDL3（`sdl3-static`）无法判定其历史构建配置**：其 CMakeCache **完全没有** `SDL_OHOSVIDEO`/`SDL_OHOSAUDIO` 键（`grep -i ohos` 命中的 22 行全是工具链路径），且 `sdl3.pc` 的 `Libs:` 为 `-lSDL3 -lpthread -lm`（新库是 `-lSDL3 -lpthread -lm -lohaudio`）。结论仅限"该包内不含 OHOS 视频/音频驱动"；为什么不含（旧源码还是选项关闭）无法从现有证据区分。
7. **FFmpeg 精确版本号**：pkgconfig 给 `avcodec 63.1.102` / `avutil 61.1.102`（对应 n8.x 线），但 `ffmpeg-out` 下无 `config.log`/`config.h` 可供核对 configure 开关（是否 `--enable-mediacodec`、网络协议裁剪等），故**启用特性集合未确认**，只确认了导出符号量与无 Android 残留。
8. **shaderc 无 SPIRV-Tools/glslang 独立头**：只有 `include/shaderc/shaderc.h`，若要用 glslang 直接 API 需另供头文件（当前清单只需要 `shaderc_*`，不受影响）。
