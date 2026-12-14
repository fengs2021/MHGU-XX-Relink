# Android ↔ OHOS 模块逐项对照（持续更新）

「同等」= 玩家看到/用到的行为一致；「差」= 还缺什么。逐项验完把证据（日志/截图/命令）写进来。

| # | 模块 | Android 行为 | OHOS 现状 | 判定 |
|---|---|---|---|---|
| 1 | 启动与全屏 | SDL Activity 全屏、常亮、系统栏隐藏 | EntryAbility：`setWindowLayoutFullScreen` + 系统栏关闭 + keepScreenOn | 同等（截图 2848×1320 满屏） |
| 2 | 游戏文件夹选择 | 设置 [Android] 页「Files folder」走 SAF；也可把 exefs/romfs 放 Android/data/…/files/data | 启动器 `DocumentViewPicker`（FOLDER）→ persist+activate → `FileUri.path` 真路径 → `MHGU_GAME_DIR` | 同等（已选 `/storage/.../Download/roms/data` 并跑起来） |
| 3 | 配置文件夹 | 默认 app files，可在设置里换（`files-folder.txt`） | 启动器「选择配置文件夹」，默认 `filesDir`，记住到 preferences | 同等 |
| 4 | 直读权限 | [All files access] 才能让 native 写所选文件夹 | **这版 OS 已不可授予**：`requestPermissionsFromUser` 返回 `authResults=[2]`，`requestPermissionOnSetting` 报 `12100012`（文档也标 `since 11 - 11`）。读不受影响（游戏从所选文件夹跑起来了）；写走沙箱（见 #5） | 已知限制，README 记录 |
| 5 | 存档/配置 | app 自己的 files 下 `save/save_0`（设置里可改 SaveFolder） | `MHGU_HOME`/`MHGU_SAVE_DIR` 指向沙箱 `files/home`（可写，`mhgurecomp.ini` 已落盘）；玩家所选文件夹里的 `saves/save_0` 启动时导入沙箱（已导入 7 个文件）；`chdir` 放到 OHOS 的 `android_first_start`（原 `plat_standalone` 被 `MHGU_GAME_DIR` 跳过） | 已验（挂载 `files/home/saves/save_0`，标题影片已播） |
| 6 | 触屏虚拟按键 | 运行时自绘（touch.cpp），Auto=无手柄时显示 | 同一条 runtime 代码；ArkTS `onTouch` → `mhgu.touch` → `SDL_EVENT_FINGER_*` | 已渲染（截图可见方向盘/ABXY/LR/齿轮）；**点击待验** |
| 7 | 手柄 | GCK/Android 输入 → SDL 手柄；Xbox 提示 | GameControllerKit（20/20 monitors）→ SDL 虚拟 Xbox 手柄 | 已接；**实机待验** |
| 8 | 设置界面 | runtime 自带 ImGui 设置面板（画面左上齿轮 / 手柄 Start 菜单） | 同一份 `settings_panel.cpp` 已编进 core，齿轮已渲染 | 渲染同等；**触摸/手柄打开待验** |
| 9 | 输入法 | 系统键盘直连（改名、聊天） | `runtime/platform/ohos_ime.c`：轮询 `textinput_active()`/`overlay_wants_text()` → InputMethod C API Attach + 回调 → `SDL_EVENT_TEXT_INPUT`/按键 | 已接，待实机验 |
| 10 | 震动 | Haptics.java（短震 + 游戏震动） | `haptics.c` 的 `__OHOS__` 分支：`OH_Vibrator_PlayVibration`（tap 12ms TOUCH；rumble 按时长脉动 MEDIA）；已声明 `VIBRATE` | 已接，待实机验 |
| 11 | 错误弹窗 | `SDL_ShowMessageBox` → AlertDialog | `plat_error_box` 写 `files/last_error.txt`；launcher 每 1.5s `mhgu.pullError()` → `AlertDialog.show` | 已接，待验 |
| 12 | 崩溃日志分享 | LogActivity「Share log」 | 崩溃退出后 `home/last-run-crashed` 标记；下次启动 launcher 弹「上次运行异常退出」并把日志尾部（mhgu_stderr.log/log.txt 各 3KB）复制到剪贴板（SDK 里的 @kit.ShareKit 是空实现桩，故走剪贴板）；标记随后删除 | 已接，待验 |
| 13 | 云存档（WebDAV） | 设置里填坚果云账号 | Android 的云在 Java 层（CloudActivity/WebDavClient）；OHOS 的 runtime cloud_panel 是 Windows 专用（<windows.h>/Rust），当前未编入；`INTERNET`/`GET_NETWORK_INFO` 权限已声明 | **差**：需在 ArkTS 复刻 WebDAV 客户端（或启 Windows 版 cloud） |
| 14 | 返回键 | 关设置面板；再按退出 | 游戏页 `onBackPress` → `mhgu.key(41,27,1/0)`（SDL ESC）；选择页才退出 | 已接，待验 |
| 15 | 切后台/恢复 | Activity pause/resume，音频焦点处理 | EntryAbility.onBackground/onForeground → `mhgu.appEvent(1/0)` → SDL `WILL/DID_ENTER_BACKGROUND/FOREGROUND`（runtime 在 BACKGROUND 时 `touch_reset()+haptics_stop()`）；不 stop runtime | 已接，待验 |
| 16 | 日志位置 | files/log.txt | `MHGU_HOME/log.txt`（配置目录可写时）+ `files/mhgu_stderr.log` | 同等（双份） |
| 17 | 存档备份 | 设置 [Save Backups] | runtime 自带，同一份代码 | 同等（未验） |
| 18 | 联机（LDN/局域网） | Ryujinx LDN / 局域网房间 | runtime 自带 net/ + zstd；已声明 `INTERNET`/`GET_NETWORK_INFO`；组播/本地网络权限未加 | 未验 |

## 本轮已修的坑（供复验）

- guest 窗口基址：39 位用户态 → `/proc/self/maps` 选空档 + `MAP_FIXED`
- Vulkan：OHOS 直接链 `libvulkan.so`（不用 `VK_NO_PROTOTYPES` 表；那套符号会被其它库抢占）
- `vk_driver_system_gipa`：OHOS 也要 `dlopen("libvulkan.so")`
- 线程栈：`main()` 跑在 256 MB 栈线程（musl 默认 128 KB）
- stderr → `files/mhgu_stderr.log`（所选配置目录未必可写，app 的 stderr 默认丢弃）
- 构建：`rsync --exclude='obj*'` 会误删 `runtime/nvn/objects.c`（已锚定 `/obj*`）
- 上游：`config.c` 宏缺 7 处续行；`GENARCH` 给 arm64 传 x86 的 `-march`
