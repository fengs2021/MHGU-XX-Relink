# 上游基座重构（ohos-port-v2）构建指南

基于 morerokk/MHGURecomp 0.21.8（上游活跃基座）的鸿蒙 aarch64 移植。分支 ohos-port-v2。

## 与旧方案（MHGU-Relink 基座）的关系

- 旧基座（MHGU-Relink fork）整体停更；上游 MHGURecomp 活跃（周更修复）。
- 本分支 = 上游 0.21.8 tag + ohos/ 目录（平台桥 + ArkTS 壳 + 构建脚本），**不带 relink 的 touch.cpp 触屏系统**（上游触屏走 ArkTS 注入，见下）。

## 构建产物

- libmhgu.so（24KB）：NAPI 入口壳，dlopen libmhgucore.so 转发调用。
- libmhgucore.so（~200MB）：上游 runtime 全量 + platform/ohos.c + NAPI 桥 + 手柄桥，静态链 SDL3(OHOS 后端)/shaderc/ffmpeg/zstd。
- libmhgugame.so（~120MB）：上游工具链 make gen 从游戏 dump 生成的重编译游戏码。
- 装机目标：独立包名 com.mhgu.recomp.v2（与 relink 基座的 com.mhgu.relink.ohos **并存**，互不覆盖）。

## 脚本清单（ohos/ 下，按顺序）

1. build-ohos-v2.sh —— 全量编译：上游 runtime + generated/ 游戏码 → 两个 so。增量缓存（obj/ 按 .o 跳过），**改 cpu.h 等头文件必须 rm -rf obj 全量重编**（无头依赖追踪）。
2. build-napi-v2.sh —— 独立编译 NAPI 桥对象（core_entry/ohos_gamepad/ohos_inputmethod/mhgu_stub/ohos_compat）。**build-ohos-v2.sh 只链接不编译它们**；清 obj 后必须先跑它再跑 1。
3. build-hap-v2.sh —— mhgu_stub → libmhgu.so，so 铺进 mhgu-hap/entry/libs/，hvigor assembleHap → unsigned HAP。
4. 签名：scripts（workspace）hapsign-sign-v2.ps1 —— HapSign CLI 按 bundleName 自动申请 profile，签 com.mhgu.recomp.v2。
5. hapsign-auth.ps1 —— HapSign 登录（token 过期后跑一次）。

## 编译依赖（已就位，勿动）

- OHOS SDK：/root/ohos-hms/sdk-hms-4052b12129c566db2033/26.0.0/native（clang/sysroot）
- relink 时代的静态库：/root/build/relink/deps/out/arm64-v8a/{sdl3,shaderc,ffmpeg}（SDL3 静态库**含 OHOS video 后端**，来自 ohos/sdl3-ohos-overlay 补丁树）
- /root/build/mhgu-ohos/{ffmpeg-out,compat-include,zlib-ohos,sdl3-static}
- WSL（PC 冒烟构建用）：clang-21 + lld-21（/usr/local/bin 软链）+ SDL3 Linux dev 包全家

## 踩坑记录（2026-12-10 首轮全量构建）

1. **符号导出全丢**：上游 RTFLAGS/GENFLAGS 带 `-fvisibility=hidden`，配 `--export-dynamic` 链接 = hidden 符号不被导出 → libmhgu.so 的 dlsym("main")/dlsym("core_start") 全失败 → 黑屏/NAPI 全瘫。**修复：构建脚本去掉 -fvisibility=hidden**（relink 同理，它的 core 导出了 main）。
2. **NAPI 对象不在链接清单**：NAPI 编译是独立脚本，主脚本链接时 find 不到 napi_*.o → core_start/core_probe 缺失。**两脚本都要跑**。
3. **guest 窗口探测**：MAP_FIXED_NOREPLACE 在 OHOS 内核即使地址空闲也可能失败（复现：constructor 里失败 → rt_exit → 黑屏秒退）。**修复：读 /proc/self/maps 验证空闲后 MAP_FIXED**（对空闲段两者等价，前者不可靠）。候选 8 个地址，全忙才失败。
4. **GUEST_BASE 运行时化**：0x1000000000 可能被自己的 197MB libmhgucore.so 占用（加载器布局漂移，relink 时代的 SIGILL 教训）。cpu.h 的 __OHOS__ 分支改 `extern uint64_t g_guest_base; #define GUEST_BASE (g_guest_base)`；JIT 的块入口是动态生成（运行时值编进 mov 序列），自动兼容。Cpu 结构未动，_Static_assert(offsetof pc==64) 保留。
5. **MHGU_VERSION 宏引号**：bash 双引号里嵌套单引号会把字面引号传进宏 → C 层 int 报错。**正确写法（脚本文件字节）**：`-DMHGU_VERSION=\"0.21.8-ohos\"`。
6. **FSR SDK 的 MSVC 宏**：_countof/wcscpy_s 缺失 → 所有 FFX SDK C++ 文件要 `-include third_party/fsr-vulkan/src/ffx_1_1_4_portability.hpp`；ffx_fsr3_shaderblobs.cpp 还缺 ffxVkPortableLogf 声明 → 用 `-include` 一个声明头。
7. **ffx_fsr3_glsl.c**：需要 `-DFFX_GPU_DIR=…/include/FidelityFX/gpu -DFFX_PASS_DIR=…/src/backends/vk/shaders/fsr3upscaler`。
8. **上游 third_party/fsr-vulkan/src 缺失**：从 relink 的 third_party/fsr-vulkan 拷 src/ 进来。
9. **SDL_OHOS 后端**：上游 device.c 走纯 SDL_Vulkan_CreateSurface → SDL ohos 后端（SDL_ohosvulkan.c）实现 VK_OHOS_surface，**runtime 图形层零改动**。SDL3 用静态库 /root/build/mhgu-ohos/sdl3-static/libSDL3.a（3.4.18 + OHOS 后端补丁）。

## 运行时行为（对上游 0.21.8）

- main(argc,argv)：argv[1] = 游戏目录；env 同 PC（MHGU_GAME_DIR/MHGU_HOME/MHGU_CONFIG/MHGU_CONTROL/...）。
- core_entry.cpp（NAPI 层）保留 relink 的直读体系：MHGU_DIRECT=1 时 HOME/XDG 重定位到玩家配置文件夹，Saves/存档直读；**不要设 MHGU_SAVE_DIR**。
- 触屏：上游 runtime 无触屏 UI；本分支方案 = ArkTS 画虚拟按键 → NAPI → `input_set()`（hle/input.c 的官方注入点）/ `host_input_press()`。**v1 待实现**。
- 手柄：ohos_gamepad.cpp（NX2Harmony 方案：dlopen GameControllerKit、GetAxisSourceType 分派、扳机取最大值、ZL/ZR 走扳机轴）→ SDL 虚拟垫 → host_input 正常采样。已含 ZL/ZR menu/home 误映射修复。

## 上游 0.21.8 对旧基座的增量（选基座的理由）

- 高帧率招式修复族：#442（Akantor/Seltas Queen）、Spirit Reckoning 最后一斩（太刀狩技）、Plesioth 跳水弧线、FixWalkCycle 村庄走路
- NVN 命令内存余量（#537）、interpreter/动作层多项修复
- R+X+A 组合动作（ChordRXA）

## 待办

- [ ] ArkTS 虚拟按键层（触屏注入 v1：固定布局）
- [ ] 首次真机启动验证（guest 窗口/SDL/Vulkan/游戏码 ID 校验）
- [ ] 上游 0.21.8 PC 版（WSL）验证绝对回避行为，对照 relink 基座
- [ ] dist/release 流程（换包名 com.mhgu.recomp.v2 已生效）
