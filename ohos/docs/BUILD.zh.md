# MHGU-XX-OHOS 鸿蒙移植（新基座）构建说明

## 基座
- Fork: fengs2021/MHGU-XX-Relink（上游 MHRelink/MHGU-XX-Relink master = v3.2.0）
- 本地: MHGU-XX-OHOS，分支 ohos-port
- 这个上游 = morerokk/MHGURecomp 上游 + federation hub；**无触屏代码**（触屏是后续自己加）

## 从 v2（MHGURecomp ohos-port-v2）复用的积累
- runtime/platform/ohos.c：guest 窗口探测（/proc/self/maps + MAP_FIXED 候选，NOREPLACE 在 OHOS 不可靠）
- runtime/cpu.h：__OHOS__ 分支 GUEST_BASE = 运行时 g_guest_base（JIT 入口动态编码基址，自动兼容）
- ohos/native-bridge/：NAPI 桥（core_entry / ohos_gamepad / ohos_inputmethod / mhgu_stub / ohos_compat）
- ohos/mhgu-hap/：ArkTS 壳（两步文件夹向导 + 直读 + 分块同步 + 日志落盘 + 30s 定时保存）
- ohos/sdl3-ohos-overlay/：SDL3 3.4.18 的 OHOS video 后端补丁
- ohos/scripts/{build-ohos-v2,build-napi-v2,build-hap-v2}.sh：构建三件套
- generated/：v2 已生成的游戏码（gen.py / hle_symbols.txt 与新上游完全一致，可复用，省掉 make gen）

## 构建（先跑起来）
1. `bash ohos/scripts/build-ohos-v2.sh` —— runtime + 游戏码 → build/mhgu-xx-ohos/lib{mhgucore,mhgugame}.so
2. `bash ohos/scripts/build-napi-v2.sh` —— NAPI 桥对象（清 obj 后必须跑）
3. `bash ohos/scripts/build-hap-v2.sh` —— libmhgu.so + hvigor assembleHap → unsigned HAP
4. 签名：HapSign CLI（需设备在线读 UDID）或离线用缓存的 .cer/.p12/.p7b + hap-sign-tool.jar

## 重要：构建速度
- hvigor 的 node_modules 必须从 ext4 缓存（/root/mhgu-hap-cache/node_modules，17855 文件），
  走 /mnt/d 的 9p（51MB/s）会让构建从 24 秒劣化到 27 分钟（进程卡 p9_client_rpc）。
- 用 /root/build/mhgu-ohos/build_hap_fast.sh 的经验：构建目录全放 ext4，最终 HAP 拷回 D 盘。

## 已知坑
- **core 链接必须带齐 OH 系统库**：-lnative_window -lohaudio -lohgame_controller.z -lohinputmethod
  （外加 -lvulkan -lhilog_ndk.z -lace_napi.z -lz -lc++_shared -lm -ldl -lpthread）。
  漏掉时 dlopen(libmhgucore.so) 因 OH_NativeWindow_CreateNativeWindowFromSurfaceId /
  OH_InputMethodController_Attach / OH_GamePad_* 未解析而失败 → ArkTS 调 native probe 抛异常
  → 返回 -99（不是 EPERM）→ 界面显示「游戏文件夹里没有 exefs/main（probe=-99）」。
  排查：llvm-readelf -d libmhgucore.so | grep NEEDED 与能跑的版本逐条对比。
- **NAPI 对象要先编再链**：build-napi-v2.sh 必须先跑（主脚本只链接 napi_*.o，全量重编清 obj 后会丢）。
- 新上游 v3.2.0 的 runtime 与 v2（0.21.8）可能有差异；首次构建若报缺符号，对照 Makefile 的 RT_SRC/RT_CXX 清单。
- core so 必须导出 main/core_start/core_touch/core_probe：不要加 -fvisibility=hidden（hidden+export-dynamic=导出全丢，dlsym 失败黑屏）。
- SyscapTransform 偶发 Get outputpath failed：清 entry/build/default/intermediates/syscap 重试。
- 签名材料 caches: C:\Users\liqih\AppData\Local\HapSign\signing_files\com.mhgu.recomp.v2（或新包名重新申请）。

## 状态
- [ ] 第一轮全量构建（进行中）
- [ ] HAP 打包成功
- [ ] 真机跑起来（进游戏出画面）
- [ ] 触屏 UI（v1 的 touch.cpp 成果迁移）—— 画面跑通后再做

---

**先读这份**：`ohos/docs/POSTMORTEM.zh.md` —— 构建/加载/文件访问/输入/设置界面移植的知识沉淀与全部踩坑记录（含判定命令）。
