#include <dlfcn.h>
#include <hilog/log.h>
#include <napi/native_api.h>
#include <stdlib.h>

#include <cstring>
#include <cstdarg>
#include <cstdio>
#include <sys/stat.h>

// 壳的 NAPI 边界：setHome(dir) / start(surfaceId, w, h) / stop()。
// 真正的 Vulkan/SDL 渲染全在 libmhgucore.so 里；壳把文件目录和 XComponent 的 surface id 递过去。
// 核心按需 dlopen：核心没投放时壳照样起得来（start 返回 -1），也不会因 DT_NEEDED 缺失直接加载失败。

#define SHELL_DOMAIN 0x4D4755
#define SHELL_TAG "MHGUShell"
#define LOGI(fmt, ...) OH_LOG_Print(LOG_APP, LOG_INFO, SHELL_DOMAIN, SHELL_TAG, fmt, ##__VA_ARGS__)
#define LOGE(fmt, ...) OH_LOG_Print(LOG_APP, LOG_ERROR, SHELL_DOMAIN, SHELL_TAG, fmt, ##__VA_ARGS__)

namespace {
void *g_core = nullptr;

// File log next to the runtime's own (MHGU_HOME): hilog lines from an app do not always reach `hilog -x`, and a
// crash report is unreadable from the shell; a plain file survives both.
static void flog(const char *fmt, ...) {
  static const char *const dirs[] = {"MHGU_HOME", "HOME", "OHOS_BOOT_LOG"};
  char path[1100];
  FILE *f = NULL;
  const char *home = getenv("MHGU_HOME");
  if (home && *home) { snprintf(path, sizeof(path), "%s/ohos_boot.log", home); f = fopen(path, "a"); }
  if (!f) { f = fopen("/data/storage/el2/base/haps/entry/files/ohos_boot.log", "a"); }
  if (!f) { f = fopen("/data/local/tmp/ohos_boot.log", "a"); }
  if (!f) return;
  va_list ap;
  va_start(ap, fmt);
  vfprintf(f, fmt, ap);
  va_end(ap);
  fclose(f);
}
using StartFn = int (*)(const char *, int, int);
using ResizeFn = void (*)(int, int);
}  // namespace

static bool LoadCore() {
  if (g_core != nullptr) return true;
  g_core = dlopen("libmhgucore.so", RTLD_NOW | RTLD_GLOBAL);
  if (g_core == nullptr) {
    LOGE("dlopen libmhgucore.so failed: %{public}s", dlerror());
    return false;
  }
  LOGI("libmhgucore.so loaded");
  return true;
}

static napi_value SetHome(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = {nullptr};
  char dir[1024] = {0};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc >= 1) {
    size_t len = 0;
    napi_get_value_string_utf8(env, argv[0], dir, sizeof(dir), &len);
  }
  setenv("MHGU_HOME", dir, 1);
  LOGI("setHome %{public}s", dir);
  flog("[shell] setHome=%s\n", dir);
  napi_value undef = nullptr;
  napi_get_undefined(env, &undef);
  return undef;
}

// 调试/启动参数：ArkTS 侧把 MHGU_* 环境变量在 main 之前设好（runtime 读 getenv）
static napi_value SetEnv(napi_env env, napi_callback_info info) {
  size_t argc = 2;
  napi_value argv[2] = {nullptr, nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  char k[128] = {0}, v[1024] = {0};
  if (argc >= 1) { size_t n = 0; napi_get_value_string_utf8(env, argv[0], k, sizeof(k), &n); }
  if (argc >= 2) { size_t n = 0; napi_get_value_string_utf8(env, argv[1], v, sizeof(v), &n); }
  if (k[0]) setenv(k, v, 1);
  flog("[shell] env %s=%s\n", k, v);
  napi_value undef = nullptr;
  napi_get_undefined(env, &undef);
  return undef;
}

// 触屏：ArkTS 的 XComponent onTouch -> runtime 的 SDL finger 事件（归一化坐标）
using TouchFn = int (*)(int, int64_t, float, float);
static napi_value Touch(napi_env env, napi_callback_info info) {
  size_t argc = 4;
  napi_value argv[4] = {nullptr, nullptr, nullptr, nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  int32_t phase = 0;
  int64_t id = 0;
  double x = 0, y = 0;
  if (argc >= 1) napi_get_value_int32(env, argv[0], &phase);
  if (argc >= 2) napi_get_value_int64(env, argv[1], &id);
  if (argc >= 3) napi_get_value_double(env, argv[2], &x);
  if (argc >= 4) napi_get_value_double(env, argv[3], &y);
  int rc = -2;
  if (g_core != nullptr) {
    auto fn = reinterpret_cast<TouchFn>(dlsym(g_core, "mhgu_ohos_touch"));
    if (fn != nullptr) rc = fn(phase, id, (float)x, (float)y);
  }
  napi_value out = nullptr;
  napi_create_int32(env, rc, &out);
  return out;
}

// 返回键 -> SDL 按键事件（Android 的返回键在 SDL 里也是 Escape）
using KeyFn = int (*)(int, int, int);
static napi_value Key(napi_env env, napi_callback_info info) {
  size_t argc = 3;
  napi_value argv[3] = {nullptr, nullptr, nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  int32_t sc = 0, kc = 0, down = 1;
  if (argc >= 1) napi_get_value_int32(env, argv[0], &sc);
  if (argc >= 2) napi_get_value_int32(env, argv[1], &kc);
  if (argc >= 3) napi_get_value_int32(env, argv[2], &down);
  int rc = -1;
  if (g_core) {
    auto fn = reinterpret_cast<KeyFn>(dlsym(g_core, "mhgu_ohos_key"));
    if (fn) rc = fn(sc, kc, down);
  }
  napi_value out = nullptr;
  napi_create_int32(env, rc, &out);
  return out;
}

// native 报错（plat_error_box）写进 files/last_error.txt：取走并清空，launcher 弹出对话框
static napi_value PullError(napi_env env, napi_callback_info info) {
  (void)info;
  const char *app = getenv("MHGU_APP_HOME");
  char path[1100], buf[2048] = {0};
  snprintf(path, sizeof path, "%s/last_error.txt", app && *app ? app : "/data/storage/el2/base/haps/entry/files");
  FILE *f = fopen(path, "rb");
  if (f) {
    size_t n = fread(buf, 1, sizeof buf - 1, f);
    buf[n] = 0;
    fclose(f);
    remove(path);
  }
  napi_value out = nullptr;
  napi_create_string_utf8(env, buf, NAPI_AUTO_LENGTH, &out);
  return out;
}

// 前后台：ArkTS EntryAbility 的 onBackground/onForeground -> SDL 生命周期事件
using AppFn = int (*)(int);
static napi_value AppEvent(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = {nullptr};
  int32_t state = 0;
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc >= 1) napi_get_value_int32(env, argv[0], &state);
  int rc = -1;
  if (g_core) {
    auto fn = reinterpret_cast<AppFn>(dlsym(g_core, "mhgu_ohos_app"));
    if (fn) rc = fn(state);
  }
  napi_value out = nullptr;
  napi_create_int32(env, rc, &out);
  return out;
}

// 设置面板的 "MHGU CLOUD" 行 -> native 置标志 -> ArkTS 轮询打开独立云面板页
using CloudFn = const char *(*)();
static napi_value TakeCloud(napi_env env, napi_callback_info info) {
  (void)info;
  const char *p = nullptr;
  if (g_core) {
    auto fn = reinterpret_cast<CloudFn>(dlsym(g_core, "mhgu_take_cloud_request"));
    if (fn) p = fn();
  }
  napi_value out = nullptr;
  napi_create_string_utf8(env, p ? p : "", NAPI_AUTO_LENGTH, &out);
  return out;
}

// 全屏触控设置面板读写 mhgurecomp.ini（与 runtime config_load 同一份文件）
using IniGetFn = int (*)(const char *, const char *, char *, size_t);
using IniSetFn = int (*)(const char *, const char *, const char *);
static napi_value IniGet(napi_env env, napi_callback_info info) {
  size_t argc = 2;
  napi_value argv[2] = {nullptr, nullptr};
  char sec[128] = {0}, key[128] = {0}, val[2048] = {0};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc >= 1) { size_t n = 0; napi_get_value_string_utf8(env, argv[0], sec, sizeof(sec), &n); }
  if (argc >= 2) { size_t n = 0; napi_get_value_string_utf8(env, argv[1], key, sizeof(key), &n); }
  int rc = -1;
  if (g_core) {
    auto fn = reinterpret_cast<IniGetFn>(dlsym(g_core, "mhgu_ohos_ini_get"));
    if (fn) rc = fn(sec, key, val, sizeof(val));
  }
  napi_value out = nullptr;
  napi_create_string_utf8(env, rc == 0 ? val : "", NAPI_AUTO_LENGTH, &out);
  return out;
}
static napi_value IniSet(napi_env env, napi_callback_info info) {
  size_t argc = 3;
  napi_value argv[3] = {nullptr, nullptr, nullptr};
  char sec[128] = {0}, key[128] = {0}, val[2048] = {0};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc >= 1) { size_t n = 0; napi_get_value_string_utf8(env, argv[0], sec, sizeof(sec), &n); }
  if (argc >= 2) { size_t n = 0; napi_get_value_string_utf8(env, argv[1], key, sizeof(key), &n); }
  if (argc >= 3) { size_t n = 0; napi_get_value_string_utf8(env, argv[2], val, sizeof(val), &n); }
  int rc = -1;
  if (g_core) {
    auto fn = reinterpret_cast<IniSetFn>(dlsym(g_core, "mhgu_ohos_ini_set"));
    if (fn) rc = fn(sec, key, val);
  }
  napi_value out = nullptr;
  napi_create_int32(env, rc, &out);
  return out;
}

// 设置面板的导入/导出/文件夹选择请求：native 排队 -> ArkTS 取走执行
static napi_value TakeUiRequest(napi_env env, napi_callback_info info) {
  (void)info;
  const char *p = nullptr;
  if (g_core) {
    using Fn = const char *(*)();
    auto fn = reinterpret_cast<Fn>(dlsym(g_core, "mhgu_take_ui_request"));
    if (fn) p = fn();
  }
  napi_value out = nullptr;
  napi_create_string_utf8(env, p ? p : "", NAPI_AUTO_LENGTH, &out);
  return out;
}

using FinishFn = void (*)(int);
static napi_value FinishUi(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = {nullptr};
  int32_t rc = 3;
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc >= 1) napi_get_value_int32(env, argv[0], &rc);
  if (g_core) {
    auto fn = reinterpret_cast<FinishFn>(dlsym(g_core, "mhgu_finish_ui_request"));
    if (fn) fn((int)rc);
  }
  napi_value undef = nullptr;
  napi_get_undefined(env, &undef);
  return undef;
}

// 读取 native 的启动环境（MHGU_SAVE_DIR / MHGU_HOME），让全屏面板/云面板跟随直读模式选的目录
static napi_value GetEnv(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = {nullptr};
  char key[64] = {0};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc >= 1) { size_t n = 0; napi_get_value_string_utf8(env, argv[0], key, sizeof(key), &n); }
  const char *v = key[0] ? getenv(key) : nullptr;
  napi_value out = nullptr;
  napi_create_string_utf8(env, v ? v : "", NAPI_AUTO_LENGTH, &out);
  return out;
}

static napi_value Start(napi_env env, napi_callback_info info) {
  size_t argc = 3;
  napi_value argv[3] = {nullptr, nullptr, nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  char sid[64] = {0};
  int32_t w = 0, h = 0;
  if (argc >= 1) {
    size_t len = 0;
    napi_get_value_string_utf8(env, argv[0], sid, sizeof(sid), &len);
  }
  if (argc >= 2) napi_get_value_int32(env, argv[1], &w);
  if (argc >= 3) napi_get_value_int32(env, argv[2], &h);
  LOGI("start surfaceId=%{public}s %{public}dx%{public}d", sid, w, h);
  int rc = -1;
  flog("[shell] start sid=%s %dx%d -> dlopen\n", sid, w, h);
  if (LoadCore()) {
    flog("[shell] core loaded\n");
    auto fn = reinterpret_cast<StartFn>(dlsym(g_core, "mhgu_ohos_start"));
    if (fn == nullptr) {
      LOGE("mhgu_ohos_start missing: %{public}s", dlerror());
      rc = -2;
    } else {
      flog("[shell] calling mhgu_ohos_start\n");
      rc = fn(sid, w, h);
      flog("[shell] mhgu_ohos_start rc=%d\n", rc);
    }
  }
  napi_value out = nullptr;
  napi_create_int32(env, rc, &out);
  return out;
}

static napi_value Stop(napi_env env, napi_callback_info info) {
  (void)info;
  LOGI("stop");
  napi_value undef = nullptr;
  napi_get_undefined(env, &undef);
  return undef;
}

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
  napi_property_descriptor desc[] = {
    {"setHome", nullptr, SetHome, nullptr, nullptr, nullptr, napi_default, nullptr},
    {"setEnv", nullptr, SetEnv, nullptr, nullptr, nullptr, napi_default, nullptr},
    {"touch", nullptr, Touch, nullptr, nullptr, nullptr, napi_default, nullptr},
    {"key", nullptr, Key, nullptr, nullptr, nullptr, napi_default, nullptr},
    {"appEvent", nullptr, AppEvent, nullptr, nullptr, nullptr, napi_default, nullptr},
    {"takeCloudRequest", nullptr, TakeCloud, nullptr, nullptr, nullptr, napi_default, nullptr},
    {"iniGet", nullptr, IniGet, nullptr, nullptr, nullptr, napi_default, nullptr},
    {"iniSet", nullptr, IniSet, nullptr, nullptr, nullptr, napi_default, nullptr},
    {"takeUiRequest", nullptr, TakeUiRequest, nullptr, nullptr, nullptr, napi_default, nullptr},
    {"finishUiRequest", nullptr, FinishUi, nullptr, nullptr, nullptr, napi_default, nullptr},
    {"getEnv", nullptr, GetEnv, nullptr, nullptr, nullptr, napi_default, nullptr},
    {"pullError", nullptr, PullError, nullptr, nullptr, nullptr, napi_default, nullptr},
    {"start", nullptr, Start, nullptr, nullptr, nullptr, napi_default, nullptr},
    {"stop", nullptr, Stop, nullptr, nullptr, nullptr, napi_default, nullptr},
  };
  napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
  return exports;
}
EXTERN_C_END

static napi_module mhguModule = {
  .nm_version = 1,
  .nm_flags = 0,
  .nm_filename = nullptr,
  .nm_register_func = Init,
  .nm_modname = "mhgu",
  .nm_priv = nullptr,
  .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterMhguModule(void) {
  napi_module_register(&mhguModule);
}
