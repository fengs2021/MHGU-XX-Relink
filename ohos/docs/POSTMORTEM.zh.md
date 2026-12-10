# MHGU XX-OHOS：知识沉淀与踩坑总账

> 这份文档不是"进度汇报"，是**可复用的判定方法**与**我实际走错过的路**。
> 每次回来先读第 0 节（结论表）和第 9 节（误区清单），能省掉几小时。
>
> 关联会话：`session-2e6ae904-75fa-468a-a1d8-b3ca74d7d006`（搜索该 id 可回溯当时的完整对话）

---

## 0. 一页结论（先看这个）

| 问题 | 结论 | 判定命令/证据 |
|---|---|---|
| 构建慢（27 分钟） | `node_modules` 在 `/mnt/d`（9p）。必须放 ext4 | 换 `/root/mhgu-hap-cache/node_modules` → **21 秒** |
| 改了 C 代码不生效 | 构建脚本按"对象存在"跳过编译。已改按 mtime | `[ "$o" -nt "$f" ]` |
| 黑屏 + 什么日志都没有 | `libmhgucore.so` 根本没加载，`g_core == NULL` | `files/stub_dlopen.log` 里 `dlopen ... FAILED` |
| `probe = -1` 到底啥意思 | 旧版：加载失败**和** EPERM 都返回 -1。现已分开 | `-999`=库没加载 `-998`=缺符号 `-N`=fopen errno N |
| dlopen 失败但符号"看起来都有" | 链接了 **Android 版 shaderc**（`std::__ndk1` RTTI/vtable 是数据重定位） | `llvm-readelf --dyn-syms | grep -c St6__ndk1` 必须为 0 |
| `RTLD_LAZY` 能救未定义符号吗 | **不能**，OHOS 是 musl，加载时立即重定位 | 必须 `-Wl,--no-undefined` |
| native 能不能读 `/Download` | **能**（实测）。`Download/2/MHGU/date`：`fopen=ok write=ok` | 探针 App 的「原生直读」按钮 |
| 为什么之前一直以为不能 | picker 的 URI 授权 ≠ POSIX 路径权限，但 Download 恰好是真实路径 | `docs/ohos-pitfalls.md` 坑 1 只对虚拟区成立 |
| 设置界面闪退 | 在 ImGui `Begin/End` 之间改了输入状态和样式栈 | 见第 7 节 |
| 触屏按键卡住 | 遍历 `event.touches` 而非 `changedTouches` | 见第 6 节 |

---

## 1. 血统与两条并行的代码线

```
LAS Recomp
  └─ MHGURecomp (Rokk, MIT)  +  gu-native 0.1.5
       ├─ MHGU-Relink (MEKCCK 上游 + 大量移植特化)   ← "v1"，本机 MHGU-Relink/
       └─ gu-native (xutonghe0-ux, Android 分支)     ← 参考实现
本项目 MHGU-XX-OHOS = MHGU-XX-Relink(上游 base) + 从 MHGU-Relink 回迁的移植层
```

**要点**：`MHGU-Relink` 的触屏/设置栈是**较新且更大**的一支（touch.cpp 3462 行 / 147 个函数），
gu-native 那支是 2149 行 / 85 个函数。所以"参考 gu-native 移植特性"这件事，
正确判断是**先比对函数集**，而不是盲抄：

```bash
# 列出两边函数名，看谁是谁的超集
grep -oE "^[a-zA-Z_][a-zA-Z0-9_<>:*& ]* ?\**([a-z_][a-zA-Z0-9_]*)\(" touch.cpp \
  | grep -oE "[a-z_][a-zA-Z0-9_]*\($" | tr -d '(' | sort -u > /tmp/a.txt
comm -13 /tmp/ours.txt /tmp/theirs.txt     # 只在对方有的
```

实测：gu-native 只多 `next_style` / `ranged_layout` / `save_layout` 三个**命名变体**，
对应我们的 `layout.style` 处理 / `ranged_layout_profile` / `save_layout_file`。

---

## 2. 构建链

### 2.1 三个脚本
```
ohos/scripts/build-ohos-v2.sh   runtime + 游戏码 -> libmhgucore.so / libmhgugame.so
ohos/scripts/build-napi-v2.sh   NAPI 桥对象（core_entry/gamepad/inputmethod/stub/compat）
ohos/scripts/build-hap-v2.sh    libmhgu.so + hvigor assembleHap -> 未签名 HAP
```

### 2.2 铁律一：所有构建输入放 ext4
| 位置 | 文件系统 | hvigor 耗时 |
|---|---|---|
| `/mnt/d/.../node_modules` | 9p | ~27 min（进程卡 `p9_client_rpc`） |
| `/root/mhgu-hap-cache/node_modules` | ext4 | **21 s** |

三个脚本都加了守卫，指回 `/mnt` 会直接报错退出：
```bash
case "${NODE_MODULES:-}" in /mnt/*) echo "refusing node_modules on /mnt (9p)"; exit 1;; esac
```

### 2.3 铁律二：`-Wl,--no-undefined`
OHOS 的 musl 加载器**没有真正的惰性绑定**：任何一个未定义符号都会让 `dlopen` 整体失败。
所以核心库必须严格链接，把这类问题暴露在编译期而不是"装机黑屏"：
```bash
$OHOSXX $TARGET -shared -fPIC -fuse-ld=lld -Wl,--no-undefined -Wl,-soname,libmhgucore.so ...
```

### 2.4 铁律三：对象缓存按 mtime
原脚本是 `[ -f "$o" ] && continue`，改了源码永远不重编。已全部改为：
```bash
if [ -f "$o" ] && [ "$o" -nt "$f" ]; then continue; fi
```

### 2.5 链接所需的库（少一个就 dlopen 失败）
```
-lvulkan -lnative_window -lohaudio -lohgame_controller.z -lohinputmethod
-lhilog_ndk.z -lace_napi.z -lz -ldl -lm -lpthread
```
**不要加 `-fvisibility=hidden`**：hidden + `--export-dynamic` 会把导出全丢掉，
`dlsym("core_start")` 失败 → 直接黑屏。

### 2.6 libc++_shared.so 必须随包
`libmhgu.so` 的 `NEEDED` 里有 `libc++_shared.so`，它不是每台 OHOS 都自带。
少了它 → `dlopen(libmhgu.so)` 失败 → ArkTS `import mhguMod` 得到 `undefined` →
每次调用抛 `Cannot read property ... of undefined` → `probe = -99`。
用 **旧 SDK 那份**（导出 `std::__n1`），不是新 sysroot 那份（导出 0 个 `__n1`）。

### 2.7 SDL 必须是带 OHOS 视频驱动的静态库
```
✔ /root/build/mhgu-ohos/sdl3-ohos/libSDL3.a      (-DSDL_OHOSVIDEO=ON，含 SDL_ohosvideo.c.o)
✘ /root/build/mhgu-ohos/sdl3-static/libSDL3.a   (没有 SDL_OHOS_SetWindow)
```
用错的那个 → `core_entry.cpp` 里的 `SDL_OHOS_SetWindow` 变 UND。

### 2.8 shaderc 必须是 OHOS 版（本项目最隐蔽的一坑）
```
✘ deps/out/arm64-v8a/shaderc/lib/libshaderc_combined.a              (Android/bionic)
✔ deps/out/arm64-v8a/shaderc/build-ohos/libshaderc/libshaderc_combined.a
```
Android 版的内联命名空间是 `std::__ndk1`，它的 **RTTI / vtable 是数据重定位**，
加载器会**强制**绑定；设备上没有任何库导出 `std::__ndk1` → `dlopen` 报
`Error relocating ...: symbol not found`。函数符号 `RTLD_LAZY` 或许能躲，数据符号躲不掉。

判定：
```bash
llvm-readelf --dyn-syms libmhgucore.so | awk '$7=="UND"{print $8}' | grep -c St6__ndk1   # 必须 0
```

### 2.9 HAP 里看到的大小是 strip 后的
197 MB 的 `libmhgucore.so` 打进 HAP 变 ~19 MB 是正常的（hvigor 会 strip），
不要因为大小对不上就以为打错了包。

---

## 3. 运行期加载链（黑屏排查顺序）

```
ArkTS import libmhgu.so            ← 需要 libc++_shared.so 在包里
   └─ j_start / j_probe
        └─ dlopen("libmhgucore.so")   ← 需要所有符号可解析（--no-undefined 保证）
             └─ core_start(...)        ← 同步阻塞 ArkTS 线程，永不返回
```

排查只看三个文件（配置文件夹里）：

| 文件 | 回答什么 |
|---|---|
| `stub-dlopen-log.txt` | `dlopen libmhgucore.so ok; core_start=0x…` 还是 `FAILED: <dlerror>` |
| `probe-err-log.txt` | `core_probe` 的 `fopen` 结果：`OK <path>` 或 `FAIL <path> errno=N` |
| `mhgu-log.txt` | 运行库本身走到哪一步（`[boot]`/`[frame]`…） |

### 3.1 关键设计：core_start 阻塞 ArkTS 线程
`j_start` 是**同步**调用，进去就出不来了。所以：
- ArkTS 侧所有 `setTimeout`/`setInterval`（日志拷贝、看门狗）**从那一刻起再也不会执行**；
- 因此日志必须在 `start()` **之前**先落盘一次（`--- before start: native probe=…`）；
- 并且由 **native 线程镜像日志**（`core_entry.cpp` 的 `log_mirror_start()`，每 2 秒把
  `mhgu.log / ui.log / stub_*.log / probe_err.log / last-start.txt` 复制到配置文件夹）。

这两条是"黑屏还能拿到证据"的唯一保证。

### 3.2 探针返回值语义（别再用一个 -1 糊）
| 值 | 含义 |
|---|---|
| `0` | native `fopen(<dir>/exefs/main)` 成功 |
| `-N` | `fopen` 失败，errno = N（1=EPERM，2=ENOENT，13=EACCES） |
| `-998` | core 加载了但没有 `core_probe` 符号 |
| `-999` | core 库没加载（`g_core == NULL`） |

---

## 4. 文件访问：URI 授权 vs POSIX 路径

### 4.1 事实
| 路径 | ArkTS（走 file service） | native POSIX |
|---|---|---|
| `file://docs/.../Download/...` | list/open 都行 | 取决于目录 |
| `/storage/Users/currentUser/Download/2/MHGU/date` | ok | **ok（fopen/写都行）** |
| `/storage/Users/currentUser/HO_DATA_EXT_MISC/...` | 需 URI 形式 | **EPERM**（虚拟区） |

结论：**"picker 授权只覆盖 URI"这句话只对虚拟区成立**；Download 是真实路径，native 能读。
之前 `docs/ohos-pitfalls.md` 坑 1 的绝对化表述是错的（那份文档写于虚拟区时代）。

### 4.2 判定方法（不要靠推理，靠探针）
`tools/ohos-fileprobe` + `native/probe_native.cpp`（18 KB NAPI，21 秒出包）：
```
openTest / readTest / listTest / statTest / writeTest / realpathOf
```
界面上「原生直读」按钮，对选定目录跑这些系统调用并打印 errno。
实测输出样例：
```
NATIVE /storage/.../Download/2/MHGU/date
    fopen=ok  stat=dir  opendir=5
NATIVE /storage/.../Download/2/MHGU/date/exefs/main
    fopen=ok  stat=file
NATIVE write /storage/.../Download/2/MHGU/date = ok
```

### 4.3 受限权限（DOWNLOAD/DOCUMENTS）拿不到
自动签名的 profile 没有 ACL，`requestPermissionsFromUser` 恒 `denied(2)`。
**不代表不能读**——见 4.1。加这个权限申请没有坏处但也没用，不要指望它。

### 4.4 存档目录的两个致命细节（来自 Relink）
- **不要设 `MHGU_SAVE_DIR`**：`save_layout_init()` 会因为它存在直接返回，槽位退化成
  `<目录>/save_0`，游戏就报 `There is no data to load`。只设 `MHGU_HOME`。
- **mods 属于配置文件夹**：显式 `MHGU_MODS_DIR=<配置>/mods`，否则被 `<game>/mods` 抢走。

---

## 5. 手柄（GameControllerKit）

```
dlopen("libohgame_controller.z.so") + dlsym 全部符号（NX2Harmony 方案）
轴按 OH_GamePad_AxisEvent_GetAxisSourceType 解码（不是按哪个 monitor 触发）
ZL/ZR -> SDL trigger 轴 4/5；按钮 A0 B1 X2 Y3 BACK4 START6 LB9 RB10 Dpad 11..14
虚拟手柄身份：045E:02FD（Xbox One S）→ 游戏显示 Xbox 提示
```

**不要用 joystick 数量判断"有没有手柄"**：虚拟手柄是我们自己挂的，恒 ≥1。

正确做法是**推送**（现在是这么做的）：
- 运行时每个事件给 `g_pad_last_ms` 打时间戳；
- 第一次事件 → `core_pad_report(1)`；分离的 500 ms 看门狗在空闲 8 秒后报 `(0)` 并自己退出；
- NAPI 侧用 `napi_create_threadsafe_function` 转成 JS 回调 `setPadCallback`；
- ArkTS 只在状态变化时跑一次（一局大概 2~6 次），**没有轮询**。

---

## 6. 触屏（三种方案，按时间顺序，最后选了哪个）

### 6.1 ArkUI 自绘层（已移除）
`components/TouchKey|TouchStick|PhoneControls|TouchLayout`，NX2Harmony 模式：
- 每个控件记自己的 pointer id，按 `changedTouches` 处理（用 `event.touches` 会把第一根手指误判抬起 → 按键卡住）；
- 摇杆按半径归一化并限幅，Y 取反；
- 滑动组合：按住一键滑到另一键 → 两个 codes 一起按下（**首个目标 latch**，快划没 Move 事件也不丢），抬手反序释放；
- 编辑模式：拖动改位置、点选后缩放/显隐、导出/导入剪贴板。

**为什么最后移除**：运行时内已经有 Relink 的 `touch.cpp`（更强：各武器布局、六个组合键、模板、图标、
HUD 重排、锁定制）。两套同时开等于两套输入打架，而且 ArkUI 那层无法知道"任务中/菜单中"。
现在 ArkUI 侧不再画任何游戏内 UI；唯一保留的是 `PhoneControls` 的代码作为兜底（默认关）。

### 6.2 运行时 Relink 触屏（现在用的）
入口：`[Touch] Controls = Auto/On/Off`；编辑：**设置 → Touch**。
关键点（来自 `runtime/touch.cpp` 头注释，很值得读）：
- 固定摇杆不跟手指；滑出边缘 = 跑（`AutoR`，仅收刀时，避免出刀变防御）；
- **空白处拖动即可转镜头**；双击镜头区 = 回中（L）；
- 目标图标：点按开关锁定，再点切下一个怪；锁定时长按 500 ms 切换 `LockOn`；
- 弓/弩有专用布局（大发射键、装填、瞄准/速瞄、蹲射、弹药箭头），按 `Bow Controls` 自动切；
- 道具条在底部中间：点=使用，滑=切换（快滑不会误用）；
- 猎技面板点按即发；
- 三种攻击布局（斜切药丸 / 分开按键 / U 形带）；
- 锁定状态下射击朝怪物躯干中部（`touch_lock_shot`）。

### 6.3 判定"某个 xth/gu-native 特性我们有没有"
先比函数集（第 1 节），再比关键字：
```bash
for k in lock_on ranged aim item_swipe PILL BAND crouch reload; do
  printf "%-12s %s\n" "$k" "$(grep -c -i "$k" runtime/touch.cpp)"
done
```
我们是超集。别重复移植。

---

## 7. 设置界面：整套搬 Relink + 一次闪退教训

### 7.1 搬过来的清单
`settings_panel.cpp(5515 行)`、`settings_locale*.h`、`config.c/h`、`config_store.c/h`、
`touch.cpp/h`、`host_input.c`、`actions.c/h`、`textinput/ui/mods/modorder`、
`hle/{itembar,menuptr,mousecam,weapon,bow_reticle,input_view,prompts,presence,quickhunt}`、
`cloud_ui.cpp`、`app_actions.h/app_links.h`、`extras/icon/*.png`（`ui.c` 用 `incbin` 嵌图标）。

### 7.2 为衔接新基座补的桩（`runtime/ohos_bridge_stubs.c` 等）
| 符号 | 为什么 | 处理 |
|---|---|---|
| `cloud_test/upload/download/list`、`save_convert_xx_to_gu` | 在 Rust crate `mhgu-cloud`，本链接没带 Rust 库 | 桩返回 -1 + 说明 |
| `settings_panel_controller*`、`menuptr_spinner_*`、`config_set_live_hdr`、`config_live_stick_deadzone` | 新基座 overlay 会调，Relink 没有 | 惰性桩 |
| `config_live_forge_key` | 新基座用它开 Forge 菜单，Relink 无此绑定 | 返回 0（菜单仍走 F1 / Minus+Plus） |
| `g_shot_notify` | 新基座 `device.c` 提示"截图已保存" | 恒 false |
| `settings_panel_language()` | 新基座 overlay 要合并菜单语言字体 | 在 Relink 面板上补访问器 |

### 7.3 闪退根因（务必记住）
在 ImGui `Begin()` 与 `End()` 之间做了两件事，任何一件都会崩：
1. **改输入状态**：`io.MouseDown[0] = false` / 直接写 `window->Scroll.y`。
   ImGui 的输入在 `NewFrame` 前就处理完了，帧内改会和它的按事件记录不同步。
2. **窗口内 `PushStyleVar`/`PopStyleVar`**：夹着动态 `Begin`（`AlwaysAutoResize`、中间还有
   `PushClipRect`），一旦某帧走不同收缩路径就样式栈错位 → assert 崩溃。

**正确做法**：
- 尺寸/间距这类全局量 → 挪到 `frame_setup()` 构造 style 时一次设好（含 `FramePadding.y`、
  `ItemSpacing.y`、`ScrollbarSize` 的手指导向下限）；
- 手指拖动滚动 → 在 `overlay_event()` 里把纵向拖动**转成 `Ev::WHEEL`** 交给 ImGui，
  这是它唯一接受的滚动入口。

---

## 8. 交付与发布

### 8.1 分享链接（`scripts/cf-share.sh`）
- 每条链接都要**同时给隧道 + IPv6 直连**（用户明确要求，已写入脚本）；
- 脚本有快路径：服务在跑 + ingress 已指向本端口 → 只拷文件（原来每次重启服务 + 调 CF API，慢 10 秒）；
- IPv6 地址取 `curl -6 api64.ipify.org`，失败退回网卡 `/128` 全局地址。

### 8.2 本线路的网络事实
- WAN 是 **CGNAT**（pppoe `100.64/10`）→ **入站 IPv4 无法转发**，IPv4 只能走隧道/域名；
- IPv6 直连可用：服务 `python3 -m http.server 18741 --bind ::` 服务 `/tmp/dl-share`，
  路由器 `uci firewall rule mhgu_dl_ipv6_18741` 放行 tcp 18741 / family ipv6。

### 8.3 签名与装机（HapSign，离线可用）
```powershell
hapsign-cli.exe sign --hap <unsigned> --serial <ip:port> --json
# 产物：C:\Users\<user>\AppData\Local\HapSign\signed_haps\<name>_signed.hap
hdc.exe -t <ip>:port install -r <signed.hap>
```
- HapSign 签名时**需要设备在线**（要读 UDID 校 profile）；设备掉线就报"未检测到设备"；
- hdc 连接抖动：`tconn` 失败多试几次即可，别急着重启 server。

---

## 9. 我踩过的判断错误（按时间）

1. **"权限没给"** —— 其实 `FILE_ACCESS_PERSIST` 是 normal 级，装完即授予，永远不会出现在设置里。
   我按"设置页没有权限项"去推断，白改了两版（加 `READ_WRITE_DOWNLOAD_DIRECTORY` 也拿不到）。
2. **"v1 已经实现直读"** —— v1 文档自相矛盾：`direct-read.md` 说 Download 可直读，
   `ohos-pitfalls.md` 坑 1 说 native 永远 EPERM。真相是**取决于目录是真实路径还是虚拟区**，
   必须用探针实测，不能看文档。
3. **"probe = -1 就是 EPERM"** —— 早期 `-1` 同时表示"库没加载"，掩盖了真正的 shaderc 问题。
   现在拆成 `-999/-998/-errno`。
4. **"ArkUI 层能做完整触屏"** —— 能画能发键，但拿不到游戏状态（任务中/菜单中/出刀），
   做不出 xth 那套作用域。最终回落给运行时 `touch.cpp`。
5. **"改一行就编译验证"** —— 构建脚本缓存按"文件存在"，改了几次都没进包。
   现在所有构建脚本按 mtime，并且严格链接。
6. **"加个权限就能 native 直读"** —— 见 1。
7. **"在面板里手动改 ImGui 状态"** —— 见 7.3。

---

## 10. 下次回来从哪开始

1. 读第 0 节表格确认环境没变（ext4 缓存、严格链接、shaderc 路径）。
2. 设备在线：`tools/hdc-oh/hdc.exe tconn <ip>:45957`；
   离线就走 `scripts/cf-share.sh` 出双链接。
3. 任何"读不到/黑屏"问题：先看配置文件夹的
   `stub-dlopen-log.txt` → `probe-err-log.txt` → `mhgu-log.txt` 三件套，再猜。
4. 任何"这个特性有没有"的问题：先比函数集/关键字（第 1、6.3 节），别重写。
5. 文件权限类问题：用 `tools/ohos-fileprobe`（含 `libprobe.so`）21 秒验证，
   不要动 137 MB 的主包。

### 仍待办
- 存档导入/导出（`save_convert_xx_to_gu` 目前是桩，需要 Rust crate `mhgu-cloud` 或纯 C 重写）；
- WebDAV 云存档（同上）；
- `MHGU_LANGUAGE=8` 强制中文已下发，但存档内语言需要进游戏 Options 改一次才写入；
- livejoin（中途加入/掉线重连）的实体放置与 HP 快照仍依赖未验证的偏移；
- 弓/弩自动布局、锁定射击在鸿蒙上的实际手感未验证。
