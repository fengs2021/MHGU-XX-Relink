// The ArkTS shell hands the XComponent's surface over by id (XComponentController.getXComponentSurfaceId); this
// turns it into the OHNativeWindow the SDL3 OHOS video driver needs (the same call NX2Harmony makes: SDL_OHOS_SetWindow
// is the driver's window entry point, added by ohos/sdl3-ohos-overlay).
//
// The runtime is one process: main() runs once, on a thread of its own (it blocks until the game exits), so start()
// can be called as often as the surface is re-created: a later call only hands the new window to SDL.
#define _GNU_SOURCE
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <time.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <dlfcn.h>
#include <stdarg.h>

static void flog(const char *fmt, ...) {
    char path[1100];
    FILE *f = NULL;
    const char *home = getenv("MHGU_HOME");
    if (home && *home) { snprintf(path, sizeof(path), "%s/ohos_boot.log", home); f = fopen(path, "a"); }
    if (!f) f = fopen("/data/storage/el2/base/haps/entry/files/ohos_boot.log", "a");
    if (!f) f = fopen("/data/local/tmp/ohos_boot.log", "a");
    if (!f) return;
    va_list ap;
    va_start(ap, fmt);
    vfprintf(f, fmt, ap);
    va_end(ap);
    fclose(f);
}

#include <SDL3/SDL.h>
#include <native_window/external_window.h>

extern void SDL_OHOS_SetWindow(void *nw, int w, int h);  // (runtime/sdl3-ohos-overlay video driver)
extern int main(int argc, char **argv);

static OHNativeWindow *g_nw;
static pthread_t g_thread;
static volatile int g_started;

static void *run_main(void *arg) {
    (void)arg;
    flog("[window] run_main entered\n");
    char name[] = "mhgu";
    char *argv[] = {name, NULL};
    flog("[window] main() entering\n");
    main(1, argv);
    flog("[window] main() returned\n");
    return NULL;
}

// 0 = started (or already running), <0 = no usable surface.
// gamelib.c loads the game code from MHGU_GAME_LIB when set; on OHOS the library ships in the HAP's libs beside
// this core, and the loader's search path for names is the framework's, not ours, so hand it the absolute path.
static void set_gamelib_path(void) {
    if (getenv("MHGU_GAME_LIB")) return;
    Dl_info info;
    if (!dladdr((void *)(uintptr_t)&set_gamelib_path, &info) || !info.dli_fname) return;
    char path[1024];
    snprintf(path, sizeof path, "%s", info.dli_fname);
    char *slash = strrchr(path, '/');
    if (!slash) return;
    snprintf(slash + 1, sizeof(path) - (size_t)(slash + 1 - path), "libmhgugame.so");
    setenv("MHGU_GAME_LIB", path, 1);
    flog("[window] MHGU_GAME_LIB=%s\n", path);
}

void core_gamepad_register_monitors(void);  // (runtime/platform/ohos_gamepad.c)
void ohos_ime_start(void);                  // (runtime/platform/ohos_ime.c)

// The runtime logs to stderr (log.txt when the folder is writable, which a player-chosen folder need not be); an
// app's stderr is dropped, so redirect it to a file the app always owns before main() starts: every FATAL, every
// SDL error and any crash note is then on disk.
static void redirect_stderr(void) {
    if (getenv("MHGU_STDERR_LOG")) return;
    // 日志放玩家选的配置文件夹（MHGU_HOME），跟存档/配置在一起；没选时才退到沙箱。
    const char *home = getenv("MHGU_HOME");
    const char *app = (home && *home) ? home : getenv("MHGU_APP_HOME");
    char path[1100];
    snprintf(path, sizeof path, "%s/mhgu_stderr.log", app && *app ? app : "/data/storage/el2/base/haps/entry/files");
    // 追加模式：崩溃后下次启动不能把上一次的现场覆盖掉。每次启动打一条分隔线。
    if (freopen(path, "a", stderr)) {
        setvbuf(stderr, NULL, _IONBF, 0);
        fprintf(stderr, "\n===== session %llu =====\n", (unsigned long long)time(NULL));
    }
    flog("[window] stderr -> %s\n", path);
    {   // 一次性的 /proc/self/maps 摘要：核对 core 被装到哪、guest 窗口选中哪（调试完删）
        FILE *m = fopen("/proc/self/maps", "r");
        if (m) {
            char line[256];
            flog("[window] maps snapshot\n");
            while (fgets(line, sizeof line, m)) {
                if (strstr(line, "libmhgu") || strstr(line, "libvulkan") || strstr(line, "SDL")) flog("  %s", line);
            }
            fclose(m);
        }
    }
}

int mhgu_ohos_start(const char *surface_id, int w, int h) {
    redirect_stderr();
    set_gamelib_path();
    ohos_ime_start();  // system keyboard while the game asks for text (ohos_ime.c)
    core_gamepad_register_monitors();  // GameControllerKit -> the SDL virtual pad (ohos_pad.c)
    uint64_t sid = surface_id ? strtoull(surface_id, NULL, 10) : 0;
    if (!sid) return -1;
    // One wrapper per surface: the driver keeps the pointer, so don't make a new one on a repeat call that returns
    // the identical surface.
    static uint64_t known_sid;
    static OHNativeWindow *known_nw;
    if (sid != known_sid) {
        OHNativeWindow *nw = NULL;
        if (OH_NativeWindow_CreateNativeWindowFromSurfaceId(sid, &nw) != 0 || !nw) return -2;
        known_sid = sid;
        known_nw = nw;
    }
    g_nw = known_nw;
    flog("[window] SetWindow %p %dx%d\n", (void*)g_nw, w, h);
    SDL_OHOS_SetWindow(g_nw, w, h);
    if (!g_started) {
        g_started = 1;
        // musl's default thread stack is 128 KiB: the runtime's own stack use (ImGui, the Vulkan driver's
        // resolution, the game's boot) overruns it and the first deep call faults. The PC build asks for 256 MB
        // (Makefile --stack); the same here, lazily backed.
        pthread_attr_t a;
        pthread_attr_init(&a);
        pthread_attr_setstacksize(&a, 256u * 1024 * 1024);
        int rc = pthread_create(&g_thread, &a, run_main, NULL);
        pthread_attr_destroy(&a);
        if (rc != 0) { g_started = 0; return -3; }
        pthread_detach(g_thread);
    }
    return 0;
}

// A new size from the shell (rotation): the swapchain follows the window.
void mhgu_ohos_resize(int w, int h) {
    if (g_nw && w > 0 && h > 0) SDL_OHOS_SetWindow(g_nw, w, h);
}
