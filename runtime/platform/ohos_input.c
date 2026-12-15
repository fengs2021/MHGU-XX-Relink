// Touch, as the ArkTS shell sees it (XComponent onTouch), into the runtime: the port's own touch controls
// (runtime/touch.cpp) and its settings panel are driven by SDL finger events, which SDL's OHOS video driver does not
// produce for an XComponent in SURFACE mode — the shell forwards the fingers here instead.
//
// Coordinates arrive normalized to the component (0..1, y down), which is what SDL_TouchFingerEvent carries, so the
// runtime's own scaling (window size, safe areas) stays the single place that decides where a control is.
#define _GNU_SOURCE
#include <SDL3/SDL.h>
#include <stdio.h>
#include <errno.h>
#include <string.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdio.h>
#include <errno.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>

// phase: 0 down, 1 motion, 2 up, 3 canceled (the shell's TouchType order).
int mhgu_ohos_touch(int phase, int64_t id, float x, float y) {
    SDL_Event e;
    SDL_zero(e);
    switch (phase) {
        case 0: e.type = SDL_EVENT_FINGER_DOWN; break;
        case 1: e.type = SDL_EVENT_FINGER_MOTION; break;
        case 3: e.type = SDL_EVENT_FINGER_CANCELED; break;
        default: e.type = SDL_EVENT_FINGER_UP; break;
    }
    static float last_x[32], last_y[32];
    unsigned slot = (unsigned)id & 31;
    e.tfinger.type = e.type;
    e.tfinger.timestamp = SDL_GetTicksNS();
    e.tfinger.touchID = 1;                        // one touchscreen (SDL's mouse/touch emulation stays on)
    e.tfinger.fingerID = (SDL_FingerID)id;
    e.tfinger.x = x < 0 ? 0 : x > 1 ? 1 : x;
    e.tfinger.y = y < 0 ? 0 : y > 1 ? 1 : y;
    e.tfinger.dx = e.tfinger.x - last_x[slot];
    e.tfinger.dy = e.tfinger.y - last_y[slot];
    e.tfinger.pressure = e.type == SDL_EVENT_FINGER_UP || e.type == SDL_EVENT_FINGER_CANCELED ? 0.0f : 1.0f;
    if (e.type == SDL_EVENT_FINGER_DOWN) { e.tfinger.dx = e.tfinger.dy = 0.0f; }
    last_x[slot] = e.tfinger.x;
    last_y[slot] = e.tfinger.y;
    return SDL_PushEvent(&e) ? 0 : -1;
}

// The system back key (the shell's onBackPress): the game's menus and the settings panel read Escape, as SDL sends it
// on Android. sc/kc are SDL's (SDL_SCANCODE_ESCAPE / SDLK_ESCAPE here).
int mhgu_ohos_key(int scancode, int keycode, int down) {
    SDL_Event e;
    SDL_zero(e);
    e.type = down ? SDL_EVENT_KEY_DOWN : SDL_EVENT_KEY_UP;
    e.key.scancode = (SDL_Scancode)scancode;
    e.key.key = (SDL_Keycode)keycode;
    e.key.down = down != 0;
    return SDL_PushEvent(&e) ? 0 : -1;
}

// App lifecycle as ArkTS sees it: 0 foreground, 1 background. SDL's OHOS backend does not send SDL's application
// events itself, and runtime/host_input.c resets the touch controls and stops haptics on WILL_ENTER_BACKGROUND.
int mhgu_ohos_app(int state) {
    SDL_Event e;
    SDL_zero(e);
    e.type = state ? SDL_EVENT_WILL_ENTER_BACKGROUND : SDL_EVENT_WILL_ENTER_FOREGROUND;
    int rc = SDL_PushEvent(&e) ? 0 : -1;
    e.type = state ? SDL_EVENT_DID_ENTER_BACKGROUND : SDL_EVENT_DID_ENTER_FOREGROUND;
    if (!SDL_PushEvent(&e)) rc = -1;
    return rc;
}

// The settings panel's "MHGU CLOUD" row asks the shell to open its cloud page. Store the save path; ArkTS polls
// mhgu.takeCloudRequest() and navigates. (Android does the same through JNI's openCloud().)
#include <stdatomic.h>
static char g_cloud_path[1024];
static _Atomic int g_cloud_req;
void ohos_cloud_request(const char *save_path) {
    snprintf(g_cloud_path, sizeof g_cloud_path, "%s", save_path ? save_path : "");
    atomic_store(&g_cloud_req, 1);
}
const char *mhgu_take_cloud_request(void) {
    if (!atomic_exchange(&g_cloud_req, 0)) return NULL;
    return g_cloud_path;
}

// Read/write one key in mhgurecomp.ini (section/key). ArkTS's full-screen settings panel edits the same file the
// runtime's config_load() reads. The game must be restarted for boot settings; the panel says so.
#include <ctype.h>
static void ini_path(char *out, size_t n) {
    const char *home = getenv("MHGU_HOME");
    snprintf(out, n, "%s/mhgurecomp.ini", home && *home ? home : ".");
}

int mhgu_ohos_ini_get(const char *section, const char *key, char *out, size_t n) {
    char path[1100];
    ini_path(path, sizeof path);
    FILE *f = fopen(path, "r");
    if (!f) return -1;
    char line[512];
    bool in = false;
    int found = -1;
    while (fgets(line, sizeof line, f)) {
        char *p = line;
        while (*p && isspace((unsigned char)*p)) p++;
        if (*p == '[') {
            char *e = strchr(p, ']');
            if (e) { *e = 0; in = !strcmp(p + 1, section); }
            continue;
        }
        if (!in || *p == ';' || *p == '#') continue;
        char *eq = strchr(p, '=');
        if (!eq) continue;
        *eq = 0;
        char *ke = eq;
        while (ke > p && isspace((unsigned char)ke[-1])) ke--;
        *ke = 0;
        if (strcmp(p, key)) continue;
        char *v = eq + 1;
        while (*v && isspace((unsigned char)*v)) v++;
        char *ve = v + strlen(v);
        while (ve > v && (isspace((unsigned char)ve[-1]) || ve[-1] == '\r')) ve--;
        *ve = 0;
        snprintf(out, n, "%s", v);
        found = 0;
        break;
    }
    fclose(f);
    return found;
}

// Replace (or append) section/key=value in the ini; a full rewrite via a temp file.
int mhgu_ohos_ini_set(const char *section, const char *key, const char *value) {
    char path[1100], tmp[1110];
    ini_path(path, sizeof path);
    snprintf(tmp, sizeof tmp, "%s.tmp", path);
    FILE *f = fopen(path, "r");
    FILE *o = fopen(tmp, "w");
    if (!o) { if (f) fclose(f); return -1; }
    if (f) {
        char line[512];
        bool in = false, done = false;
        char sect[128] = {0};
        while (fgets(line, sizeof line, f)) {
            char *p = line;
            while (*p && isspace((unsigned char)*p)) p++;
            if (*p == '[') {
                char *e = strchr(p, ']');
                if (e) {
                    *e = 0;
                    snprintf(sect, sizeof sect, "%s", p + 1);
                    in = !strcmp(sect, section);
                }
                fputs(line, o);
                continue;
            }
            if (in && !done && *p != ';' && *p != '#') {
                char *eq = strchr(p, '=');
                if (eq) {
                    *eq = 0;
                    char *ke = eq;
                    while (ke > p && isspace((unsigned char)ke[-1])) ke--;
                    *ke = 0;
                    if (!strcmp(p, key)) {
                        fprintf(o, "%s = %s\n", key, value);
                        done = true;
                        continue;
                    }
                }
            }
            fputs(line, o);
        }
        fclose(f);
        if (!done) fprintf(o, "%s = %s\n", key, value);
    } else {
        fprintf(o, "[%s]\n%s = %s\n", section, key, value);
    }
    fclose(o);
    if (rename(tmp, path) != 0) {
        fprintf(stderr, "[PROBE ini] rename %s -> %s failed errno=%d (%s)\n", tmp, path, errno, strerror(errno));
        remove(tmp);
        return -2;
    }
    fprintf(stderr, "[PROBE ini] wrote [%s] %s = %s\n", section, key, value);
    return 0;
}

// Folder/import/export requests from the settings panel (ui.c), forwarded to ArkTS: the shell owns the picker and
// fileIo (native cannot persist-pick a URI). The shell reads these with mhgu.takeUiRequest().
#include <stdbool.h>
typedef struct {
    int what;
    char from[1100];
    char to[1100];
    bool running;
} UiRequest;
static UiRequest g_ui_req;
static _Atomic int g_ui_pending;
void ohos_ui_request(int what, const char *from, const char *to, bool running) {
    g_ui_req.what = what;
    snprintf(g_ui_req.from, sizeof g_ui_req.from, "%s", from ? from : "");
    snprintf(g_ui_req.to, sizeof g_ui_req.to, "%s", to ? to : "");
    g_ui_req.running = running;
    atomic_store(&g_ui_pending, 1);
}

// Serialize into "what|from|to|running" for the NAPI string return (empty when nothing pending).
const char *mhgu_take_ui_request(void) {
    static char buf[2400];
    if (!atomic_exchange(&g_ui_pending, 0)) return NULL;
    snprintf(buf, sizeof buf, "%d|%s|%s|%d", g_ui_req.what, g_ui_req.from, g_ui_req.to, g_ui_req.running ? 1 : 0);
    return buf;
}

// The shell finished an import/export: 1 done, 2 cancelled, 3 failed. The runtime uses this to drop the "window away"
// flag and, after a game-files/save import, to refresh (as Android's java side does).
static _Atomic int g_ui_result;
void mhgu_finish_ui_request(int result) { atomic_store(&g_ui_result, result); }
int mhgu_take_ui_result(void) { return atomic_exchange(&g_ui_result, 0); }
