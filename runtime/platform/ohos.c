// OHOS (HarmonyOS NEXT) host bits beside runtime/platform/linux.c (PLATFORM=ohos, i.e. -DMHGU_OHOS=1).
//
// The same split as Android's runtime/platform/android.c: linux.c is the host layer, and the few things an app
// package changes live here. What differs from Android is only where they come from — the HAP sandbox instead of
// the Java activity:
//   - the files folder (settings, saves, mods, log.txt) is handed over by the ArkTS shell, which owns the picker and
//     its persisted URI grant; it exports it as MHGU_HOME before the runtime starts (a real POSIX path, which is
//     what the picker's virtual path is not: ohos/docs/ohos-pitfalls.md).
//   - env.txt in that folder is still how the debug switches are set (MHGU_QUICKHUNT, MHGU_VK_DRIVER, MHGU_NO_BC...):
//     a HAP has no environment to start with.
//   - the crash box of a PC build is hilog here: a fullscreen HAP has no message box to show.
//   - the assets a PC release has beside the exe (pipelines.list, bonus/system) are HAP rawfile, which only the
//     ArkTS side can read; the bridge unpacks them into MHGU_HOME before starting the runtime (phase 2: for now a
//     missing pipelines.list falls back to the runtime's built-in pipelines).
//
// The names are android_* on purpose: linux.c calls the same six helpers on both mobile platforms, and one name for
// one job keeps that file free of #ifdef pairs.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

#include "../log.h"

#if defined(__has_include)
#if __has_include(<hilog/log.h>)
#include <hilog/log.h>
#define MHGU_HAVE_HILOG 1
#endif
#endif

#define OHOS_LOG_DOMAIN 0x4D4858  // 'MHX'

static char home_dir[1024];

// The guest address window (4 GB, runtime/src cpu.h's GUEST_BASE) is claimed before anything else can map there.
// OHOS gives a process 39-bit addresses on some kernels and REFUSES MAP_FIXED_NOREPLACE over free ranges, so the
// fixed 1 TB base of a PC build fails and main()'s constructor exits EXIT_CRASH_RECOMP before any of its own code
// runs (seen as `Unexpected call: exit(20)` with no runtime log at all). Pick a free candidate from /proc/self/maps
// instead and MAP_FIXED it there; GUEST_BASE reads this at every use (cpu.h).
uint64_t g_guest_base = 0x1000000000ull;

uint64_t ohos_pick_guest_base(uint64_t size) {
    static const uint64_t cands[] = {0x1000000000ull, 0x1400000000ull, 0x1800000000ull, 0x2000000000ull,
                                     0x3000000000ull, 0x4000000000ull, 0x6000000000ull, 0x8000000000ull};
    char *maps = NULL;
    FILE *mf = fopen("/proc/self/maps", "r");
    if (mf) {
        fseek(mf, 0, SEEK_END);
        long mlen = ftell(mf);
        fseek(mf, 0, SEEK_SET);
        maps = (char *)malloc((size_t)mlen + 1);
        if (maps) {
            if (fread(maps, 1, (size_t)mlen, mf) != (size_t)mlen) { free(maps); maps = NULL; }
            else maps[mlen] = 0;
        }
        fclose(mf);
    }
    if (!maps) return 0;  // without a snapshot assume nothing is free: never stomp
    uint64_t chosen = 0;
    for (unsigned i = 0; i < sizeof cands / sizeof *cands && !chosen; i++) {
        const uint64_t lo = cands[i], hi = cands[i] + size;
        bool busy = false;
        for (char *ln = maps; ln && *ln; ) {
            uint64_t a = 0, b = 0;
            if (sscanf(ln, "%lx-%lx", &a, &b) == 2 && a < hi && b > lo) { busy = true; break; }
            char *nl = strchr(ln, '\n');
            ln = nl ? nl + 1 : NULL;
        }
        if (!busy) chosen = cands[i];
    }
    free(maps);
    return chosen;
}

// The app's files folder: what the ArkTS shell chose (MHGU_HOME), else the sandbox's own files dir ($HOME).
const char *android_home(void) {
    if (home_dir[0]) return home_dir;
    const char *from_shell = getenv("MHGU_HOME");
    const char *fallback = getenv("HOME");
    const char *use = (from_shell && *from_shell == '/') ? from_shell
                    : (fallback && *fallback == '/') ? fallback
                    : "/data/storage/el2/base/haps/entry/files";
    snprintf(home_dir, sizeof home_dir, "%s", use);
    return home_dir;
}

void android_load_env(void) {
    char path[1100];
    snprintf(path, sizeof path, "%s/env.txt", android_home());
    FILE *f = fopen(path, "r");
    if (!f) return;
    char line[1024];
    while (fgets(line, sizeof line, f)) {
        line[strcspn(line, "\r\n")] = 0;
        char *eq = strchr(line, '=');
        if (line[0] == '#' || !eq || eq == line) continue;
        *eq = 0;
        setenv(line, eq + 1, 1);
    }
    fclose(f);
    rt_log("[ohos] env.txt read from %s\n", path);
}

// The ArkTS shell hands the files folder over (MHGU_HOME) before the runtime is entered; the working directory has
// to move there: main.c's own chdir sits in plat_standalone, which is skipped when MHGU_GAME_DIR is given (a folder
// picked by the player), so mhgurecomp.ini/mods/log.txt were looked up in "/" and could not be written.
void android_first_start(void) {
    const char *home = android_home();
    if (home && *home) {
        mkdir(home, 0755);
        if (chdir(home) != 0) rt_log("[ohos] chdir(%s) failed: %s\n", home, strerror(errno));
    }
}

// pipelines.list / bonus/system come from the HAP's rawfile, which only ArkTS can read: the bridge writes them into
// the files folder before starting the runtime. Nothing to unpack from inside the sandbox.
void android_unpack_assets(void) {}

// The game stopped on an error: leave a marker so the next start can offer the log (the ArkTS shell reads it).
void android_mark_crash(void) {
    char path[1100];
    snprintf(path, sizeof path, "%s/last-run-crashed", android_home());
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd >= 0) close(fd);
}

void android_error_box(const char *msg) {
    // The launcher polls this file and shows it as a dialog (an app has no OS message box; Android's SDL_ShowMessageBox
    // ends in an AlertDialog).
    {
        char path[1100];
        const char *app = getenv("MHGU_APP_HOME");
        if (!app || !*app) app = android_home();
        snprintf(path, sizeof path, "%s/last_error.txt", app);
        FILE *out = fopen(path, "w");
        if (out) { fputs(msg ? msg : "", out); fclose(out); }
    }
#ifdef MHGU_HAVE_HILOG
    OH_LOG_Print(LOG_APP, LOG_ERROR, OHOS_LOG_DOMAIN, "MHGU", "%{public}s", msg);
#else
    (void)msg;
#endif
    fflush(stderr);
}
