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
