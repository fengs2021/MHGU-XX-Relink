#include <dlfcn.h>
#include <hilog/log.h>
#include <napi/native_api.h>

#include <cstring>

// 壳的 NAPI 边界：只有 start(xcomponentId) / stop()。
// 真正的 Vulkan/SDL 渲染全在 libmhgucore.so 里，壳只把组件 id 递过去 + 记日志。

#define SHELL_DOMAIN 0x4D4755
#define SHELL_TAG "MHGUShell"
#define LOGI(fmt, ...) OH_LOG_Print(LOG_APP, LOG_INFO, SHELL_DOMAIN, SHELL_TAG, fmt, ##__VA_ARGS__)
#define LOGE(fmt, ...) OH_LOG_Print(LOG_APP, LOG_ERROR, SHELL_DOMAIN, SHELL_TAG, fmt, ##__VA_ARGS__)

namespace {
char g_componentId[128] = {0};
void *g_core = nullptr;
}  // namespace

// 按需 dlopen 核心：核心没投放时壳照样起得来（返回 -1），也不会因 DT_NEEDED 缺失直接加载失败。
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

static napi_value Start(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  size_t len = 0;
  if (argc >= 1 && napi_get_value_string_utf8(env, argv[0], g_componentId, sizeof(g_componentId), &len) != napi_ok) {
    g_componentId[0] = '\0';
  }
  LOGI("start xcomponentId=%{public}s", g_componentId);
  napi_value rc = nullptr;
  napi_create_int32(env, LoadCore() ? 0 : -1, &rc);
  return rc;
}

static napi_value Stop(napi_env env, napi_callback_info info) {
  (void)info;
  LOGI("stop xcomponentId=%{public}s", g_componentId);
  memset(g_componentId, 0, sizeof(g_componentId));
  napi_value undef = nullptr;
  napi_get_undefined(env, &undef);
  return undef;
}

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
  napi_property_descriptor desc[] = {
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
