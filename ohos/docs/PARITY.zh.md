# Android ↔ OHOS 模块逐项对照（持续更新）

「同等」= 玩家看到/用到的行为一致；「差」= 还缺什么。逐项验完把证据（日志/截图/命令）写进来。

| # | 模块 | Android 行为 | OHOS 现状 | 判定 |
|---|---|---|---|---|
| 1 | 启动与全屏 | SDL Activity 全屏、常亮、系统栏隐藏 | EntryAbility：`setWindowLayoutFullScreen` + 系统栏关闭 + keepScreenOn | 同等（截图 2848×1320 满屏） |
| 2 | 游戏文件夹选择 | 设置 [Android] 页「Files folder」走 SAF；也可把 exefs/romfs 放 Android/data/…/files/data | 启动器 `DocumentViewPicker`（FOLDER）→ persist+activate → `FileUri.path` 真路径 → `MHGU_GAME_DIR` | 同等（已选 `/storage/.../Download/roms/data` 并跑起来） |
| 3 | 配置文件夹 | 默认 app files，可在设置里换（`files-folder.txt`） | 启动器「选择配置文件夹」，默认 `filesDir`，记住到 preferences | 同等 |
| 4 | **直读权限** | [All files access] 才能让 native 写所选文件夹 | 已声明并请求 `READ_WRITE_DOWNLOAD_DIRECTORY`（user_grant）——**待验**：runtime 之前报 `mhgurecomp.ini ... could not be written`，说明尚未拿到 | **差**：要用户点允许，然后确认 ini/save 可写 |
| 5 | 存档 | `<files>/save/save_0`（设置里可改 SaveFolder） | 启动器自动探测 `<cfg>/saves|Saves|save` 里的 `save_0`，设 `MHGU_SAVE_DIR`；默认 `<cfg>/save` | 待验（依赖 #4 的写权限） |
| 6 | 触屏虚拟按键 | 运行时自绘（touch.cpp），Auto=无手柄时显示 | 同一条 runtime 代码；ArkTS `onTouch` → `mhgu.touch` → `SDL_EVENT_FINGER_*` | 已渲染（截图可见方向盘/ABXY/LR/齿轮）；**点击待验** |
| 7 | 手柄 | GCK/Android 输入 → SDL 手柄；Xbox 提示 | GameControllerKit（20/20 monitors）→ SDL 虚拟 Xbox 手柄 | 已接；**实机待验** |
| 8 | 设置界面 | runtime 自带 ImGui 设置面板（画面左上齿轮 / 手柄 Start 菜单） | 同一份 `settings_panel.cpp` 已编进 core，齿轮已渲染 | 渲染同等；**触摸/手柄打开待验** |
| 9 | 输入法 | `OH_TextEditorProxy`/JNI 直连系统键盘（改名、聊天） | 未接 | **差**：下一步做 |
| 10 | 震动 | Haptics.java（短震） | 未接（OHOS `vibrator` NDK） | **差** |
| 11 | 错误弹窗 | `SDL_ShowMessageBox` → AlertDialog | `plat_error_box` 只写 hilog/日志 | **差**：要 ArkTS 弹窗（或画面提示） |
| 12 | 崩溃日志分享 | LogActivity「Share log」 | `mhgu_stderr.log` 落盘，尚无入口 | **差** |
| 13 | 云存档（WebDAV） | 设置里填坚果云账号，libcurl 直连 | runtime 自带 cloud_panel + curl 已编入；需 `INTERNET` 权限 + 实网验证 | 待验 |
| 14 | 返回键 | 关设置面板；再按退出 | `onBackPress` 直接 stop | **差**：应先交给 runtime（关面板） |
| 15 | 切后台/恢复 | Activity pause/resume，音频焦点处理 | 现在不 stop；音频/暂停未显式处理 | 待验 |
| 16 | 日志位置 | files/log.txt | `MHGU_HOME/log.txt`（配置目录可写时）+ `files/mhgu_stderr.log` | 同等（双份） |
| 17 | 存档备份 | 设置 [Save Backups] | runtime 自带，同一份代码 | 同等（未验） |
| 18 | 联机（LDN/局域网） | Ryujinx LDN / 局域网房间 | runtime 自带 net/，需 `INTERNET` + 组播权限 | 未验 |

## 本轮已修的坑（供复验）

- guest 窗口基址：39 位用户态 → `/proc/self/maps` 选空档 + `MAP_FIXED`
- Vulkan：OHOS 直接链 `libvulkan.so`（不用 `VK_NO_PROTOTYPES` 表；那套符号会被其它库抢占）
- `vk_driver_system_gipa`：OHOS 也要 `dlopen("libvulkan.so")`
- 线程栈：`main()` 跑在 256 MB 栈线程（musl 默认 128 KB）
- stderr → `files/mhgu_stderr.log`（所选配置目录未必可写，app 的 stderr 默认丢弃）
- 构建：`rsync --exclude='obj*'` 会误删 `runtime/nvn/objects.c`（已锚定 `/obj*`）
- 上游：`config.c` 宏缺 7 处续行；`GENARCH` 给 arm64 传 x86 的 `-march`
