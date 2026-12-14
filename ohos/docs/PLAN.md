# MHGU XX — OHOS 移植（新基座 7a69d6f 从零重做）

目标：在 MHRelink/MHGU-XX-Relink@7a69d6f 纯净树上重新迁移到 HarmonyOS NEXT，
同时检验 docs/ohos-migration-playbook.zh.md 的方法是否正确。

## 写域（互不重叠）
- `runtime/platform/ohos.c` + `runtime/platform/linux.c` 内 `#ifdef __OHOS__` 分支 —— lead
- `ohos/mhgu-hap/**`（ArkTS 壳、NAPI scaffold、hvigor 配置） —— agent hap
- `ohos/scripts/**`（构建链、验证、签名装机） —— agent build

## 依赖产物（已存在，复用）
- SDK：/root/ohos-hms/sdk-hms-4052b12129c566db2033/26.0.0/native
- SDL3(OHOS, -DSDL_OHOSVIDEO=ON)：/root/build/mhgu-ohos/sdl3-ohos/libSDL3.a
- shaderc(OHOS build)：/root/build/relink/deps/out/arm64-v8a/shaderc/build-ohos/libshaderc/libshaderc_combined.a
- zlib：/root/build/mhgu-ohos/zlib-ohos/libz.a
- ffmpeg(OHOS)：/root/build/mhgu-ohos/ffmpeg-out/{lib,include}
- 构建树必须在 ext4（/root/build/xx-ohos），放 /mnt/d 会慢 70 倍

## 铁律
1. 改动只在平台层；`runtime/` 其余文件一律不动
2. 链接 `-Wl,--no-undefined`；产出后校验 `llvm-readelf --dyn-syms` 无 UND、无 `St6__ndk1`
3. 对象缓存按 mtime，不按存在性
4. 任一步失败立即停，不产出旧包
