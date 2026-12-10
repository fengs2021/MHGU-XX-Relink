/* cloud_* stubs — the WebDAV save feature lives in the Rust crate crates/mhgu-cloud.
   The core's entry point references these four symbols (native-bridge/core_entry.cpp), and OHOS's
   loader relocates eagerly: an unresolved function symbol makes dlopen(libmhgucore.so) fail with
   "Error relocating ...: cloud_test: symbol not found", which is exactly what kept the game from
   starting (probe = -999, no logs, black screen). The Rust static library is not part of this link,
   so the symbols are provided here and simply report "not available in this build". */
#include <stddef.h>
#include <string.h>

static void say(char *why, size_t n, const char *msg) {
    if (!why || n == 0) return;
    size_t l = strlen(msg);
    if (l >= n) l = n - 1;
    memcpy(why, msg, l);
    why[l] = 0;
}

int cloud_test(const char *user, const char *password, char *why, size_t why_size) {
    (void)user; (void)password;
    say(why, why_size, "webdav save is not built into this port yet");
    return -1;
}

int cloud_upload(const char *user, const char *password, const char *local, const char *slot) {
    (void)user; (void)password; (void)local; (void)slot;
    return -1;
}

int cloud_download(const char *user, const char *password, const char *remote, const char *local) {
    (void)user; (void)password; (void)remote; (void)local;
    return -1;
}

int cloud_list(const char *user, const char *password, char *out, int out_size) {
    (void)user; (void)password;
    if (out && out_size > 0) out[0] = 0;
    return -1;
}

int save_convert_xx_to_gu(const char *xx_path, const char *template_path, const char *out_path,
                          char *why, unsigned long why_size) {
    (void)xx_path; (void)template_path; (void)out_path;
    if (why && why_size) { const char *m = "save conversion is not built into this port yet"; unsigned long i = 0;
        for (; m[i] && i + 1 < why_size; i++) why[i] = m[i];
        why[i] = 0; }
    return -1;
}
