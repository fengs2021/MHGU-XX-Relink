# 迁移方法论复验记录（MHGU-XX-Relink @7a69d6f → OHOS，2026-12-14）

从纯净上游 7a69d6f 起，按 `MHGU-Relink/docs/ohos-migration-playbook.zh.md` 重做一遍，记录 playbook 没覆盖
或与实测不符的每一步。阶段：核心库链接成功、HAP 装机、runtime 启动到「游戏文件未找到」(exit 30)。

## 已跑通的链路（证据）

- `make PLATFORM=ohos` → `libmhgucore.so` 44 MB；`--no-undefined` 通过，`St6__ndk1`=0，dynsym 无 UND 缺口，
  `main` / `mhgu_ohos_start` 导出（`llvm-readelf --dyn-syms`）。
- HAP（`ohos/mhgu-hap`）`assembleHap` 成功：libs 里 libc++_shared.so + libmhgucore.so（strip 后 19 MB）+ libmhgu.so。
- 装机启动后 `MHGU_HOME` 有 log.txt：
  `[23:32:48.540] The game files were not found ...` `[exit] code 30` —— 说明 dlopen、SDL_OHOS_SetWindow、
  main() 都成功进入了，卡在游戏文件（待提供 dump）。

## playbook 没覆盖 / 要改的

1. **上游自己编不过**：7a69d6f `runtime/config.c` 的 DEFAULTS 宏丢了 7 行续行（`.touch_*` 那几行），
   任何平台都编不过。修：补 ` \`。**playbook 要加第 0 步：先验证上游原平台可编译。**
2. **C++ 标准**：runtime 的 ImGui 相关 .cpp 规则不带 `-std`，OHOS 的 libc++15 下 `std::clamp` 缺失、
   `std::atomic<int>[]` 初始化报错。修：`CXX` 后缀 `-std=c++17`（规则自带的 -std=c++20 会覆盖）。
3. **Makefile 会联网下载 FFmpeg**：`movie.o` 依赖 `$(FFMPEG_DIR)/.built`，走预编译库时会把 11MB tar 从
   ffmpeg.org 拉下来（这里 8KB/s）。修：`FFMPEG_DIR` 指向已有 `.built` 的目录 + `FFMPEG_TAR` 指向哑文件 +
   `AV_DEPS`/`FFMPEG_LIBS` 置空；**`rsync --delete` 会把哑目录清掉**，哑文件要放构建树外。
4. **zstd 是硬依赖**：`runtime/net/room.c` 要 `zstd.h`；审计单说 FFmpeg 不用 zstd，但 runtime 用。需为 OHOS 编
   `libzstd.a`（源码 /tmp/zstd-1.5.7，6 秒编完）并加 `-I`/`-l`。
5. **39 位用户空间**：`GUEST_BASE`=1TB 在 OHOS 上 `MAP_FIXED_NOREPLACE` 失败 → `main.c` 的构造函数直接
   `exit(20)`（`EXIT_CRASH_RECOMP`），`dlopen` 阶段就挂，**看不到任何 runtime 日志**（表现为 HAP 加载即闪退）。
   修：`ohos.c` 扫 `/proc/self/maps` 选空档（64GB 起 4GB 步进）→ `MAP_FIXED`，`cpu.h` 的 `GUEST_BASE` 改成读
   运行时 `g_guest_base`；`linux.c` 里 `MHGU_OHOS` 分支替换 mmap 调用。
   备份：`MHGU-XX-OHOS/runtime/platform/ohos.c:694` 有同款做法。
6. **平台层接法**：上游已有 `runtime/platform/{windows,linux,android}.c` + `platform.h`；OHOS 照 android 的叠层：
   `linux.c` 里 bionic 分支改成 `MHGU_MOBILE`（含 OHOS），`ohos.c` 实现同名的 6 个 `android_*` 助手（
   home/load_env/first_start/unpack_assets/error_box/mark_crash）。**不要把旧 port 的 bridge 整段搬来**（新基座
   runtime 文件集差 67 改/46 增删）。
7. **XComponent**：`XComponentType.NODE` 拿不到 surfaceId（`getXComponentSurfaceId` 仅 SURFACE/TEXTURE）；
   要用 `XComponentController` + `SURFACE`，`OH_NativeWindow_CreateNativeWindowFromSurfaceId(sid)` →
   `SDL_OHOS_SetWindow(nw,w,h)`（SDL 要用带 `SDL_OHOSVIDEO=ON` 的静态库，audit 有证据），再起线程跑 `main()`。
8. **API 26 的 ArkTS**：`XComponent({id, type, controller})` 单参对象式；`@Entry` build 根必须是容器；
   `import { common } from '@kit.AbilityKit'`（`@ohos.app.ability.common` 在这个 SDK 编不过）。
9. **签名/装包**：HapSigner 的 profile 绑定 bundle `com.mhgu.relink.ohos`，新包名签不了；用这个 bundle 时
   versionCode 1000000 < 手机上的 1000030 → `install -r -d`；重装把旧 port 的 `files/`（含 game/）清空了，
   dump 需要重新放。
10. **hdc 的 cwd 坑**：`hdc.exe` 是 Windows 程序，从 ext4 目录（`\\wsl$…`）调它时 `shell` 类命令报
    `Invalid argument`；先 `cd` 回 `/mnt/d/...` 再调。`hilog -r` 在设备上也是 `Invalid argument`（不是合法参数）。
11. **探针落盘**：app 的 hilog 行经常在 `hilog -x` 里看不到；用 `filesDir/ark_probe.log`（ArkTS fileIo）+
    `MHGU_HOME/ohos_boot.log`（native fopen）双探针最可靠；读文件走 `/data/app/el2/100/base/<bundle>/...`，
    `/data/storage/el2/...` 对 shell 是 Permission denied。
12. **SDK 里的 libc++ 内联命名空间是 `std::__n1`（St4__n1）不是 `__ndk1`**：检查只 grep ndk1 会漏。
13. **CMake IMPORTED 冲突**：hvigor 把 `entry/libs` 和 CMake 产物目录同名 .so 都收时 `Duplicated files`；
   清 `entry/build` 再编。

## 待做

- 游戏 dump 放回设备（12GB romfs，需走直读/授权路径，或先 hdc 推 exefs+小 romfs 试）
- `libmhgugame.so`（新基座 generated/ 需要重新 `make gen` 或复用旧产物的 ABI 检查）
- 直读模式/文件选择器、触屏、手柄、设置界面（旧 port 的知识可参考但代码要按新 runtime 重接）
