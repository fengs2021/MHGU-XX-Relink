/* Touch settings store (see touch_cfg.h). Self-contained on purpose: the new base's config.c has no
   [Touch] section, and keeping the state here means no other subsystem changes. Persisted as plain
   key=value lines in <MHGU_HOME>/touch.cfg, loaded on first use. */
#include "touch_cfg.h"
#include "config.h"

#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <SDL3/SDL.h>

typedef struct {
    int controls;              // TOUCH_AUTO
    int hud;                   // HUD_OFF
    int profile;               // TOUCH_UNIVERSAL_PROFILE
    int auto_r;
    int floating;
    int combo_simultaneous;
    int lock_on;
    int persistent_lock_on;
    int vibration;
    float opacity;             // 0.2 .. 1
    float camera;
    int show[TB_COUNT];
    uint32_t combo[TOUCH_LAYOUT_PROFILES][TOUCH_COMBOS];
    int combo_pad[TOUCH_LAYOUT_PROFILES][TOUCH_COMBOS];
    char combo_name[TOUCH_COMBOS][TOUCH_COMBO_NAME_MAX];
} TouchCfg;

static TouchCfg g_cfg;
static SDL_SpinLock g_lock;
static bool g_loaded;

static const int SHOW_DEFAULT[TB_COUNT] = TOUCH_SHOW_DEFAULT;

/* Per-weapon built-in combos, so a weapon whose main attack is two buttons (Charge Blade X+A) works
   on a phone without a trip through the settings. A slot the player bound wins over the default. */
struct ComboDefault { int weapon; uint32_t mask[TOUCH_COMBOS]; };
static const struct ComboDefault COMBO_DEFAULTS[] = {
    {13, {5, 132, 129, 0, 0, 0}},   // Charge Blade: X+A, R+X (axe morph), R+A (dash morph)
    {8,  {5, 0, 0, 0, 0, 0}},       // Switch Axe: X+A
    {9,  {5, 0, 0, 0, 0, 0}},       // Gunlance: X+A
    {1,  {5, 0, 0, 0, 0, 0}},       // Sword & Shield: X+A
};
static const int PROFILE_WEAPONS[TOUCH_WEAPON_LAYOUTS] = {0, 1, 2, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15};

static uint32_t builtin_combo_default(int profile, int index) {
    if (profile < 0 || profile >= TOUCH_WEAPON_LAYOUTS || index < 0 || index >= TOUCH_COMBOS) return 0;
    const int weapon = PROFILE_WEAPONS[profile];
    for (size_t k = 0; k < sizeof COMBO_DEFAULTS / sizeof COMBO_DEFAULTS[0]; k++)
        if (COMBO_DEFAULTS[k].weapon == weapon) return COMBO_DEFAULTS[k].mask[index];
    return 0;
}

// The names of a combined button's parts, in BTN_* order (hle/input.h)
static const char *const COMBO_NAMES[16] = {"A", "B", "X", "Y", "L3", "R3", "L", "R", "ZL", "ZR", "Plus", "Minus",
                                            "Left", "Up", "Right", "Down"};

uint32_t config_combo_mask(const char *text) {
    uint32_t mask = 0;
    while (text && *text) {
        const char *end = strchr(text, '+');
        size_t n = end ? (size_t)(end - text) : strlen(text);
        bool known = false;
        for (int i = 0; i < 16; i++)
            if (strlen(COMBO_NAMES[i]) == n && !strncmp(text, COMBO_NAMES[i], n)) mask |= 1u << i, known = true;
        if (!known) return 0;
        text += n + (end ? 1 : 0);
    }
    return mask;
}

void config_combo_text(uint32_t mask, char *out, size_t size) {
    if (!out || !size) return;
    size_t n = 0;
    out[0] = 0;
    for (int i = 0; i < 16; i++) {
        if (!(mask >> i & 1)) continue;
        size_t len = strlen(COMBO_NAMES[i]), extra = len + (n != 0);
        if (extra >= size - n) break;
        if (n) out[n++] = '+';
        memcpy(out + n, COMBO_NAMES[i], len + 1);
        n += len;
    }
}

const char *touch_cfg_path(void) {
    static char path[1200];
    const char *home = getenv("MHGU_HOME");
    if (!home || !*home) home = ".";
    snprintf(path, sizeof path, "%s/touch.cfg", home);
    return path;
}

void touch_cfg_load(void) {
    if (g_loaded) return;
    g_loaded = true;
    g_cfg.controls = TOUCH_AUTO;
    g_cfg.hud = HUD_OFF;
    g_cfg.profile = TOUCH_UNIVERSAL_PROFILE;
    g_cfg.auto_r = 0;
    g_cfg.floating = 0;
    g_cfg.combo_simultaneous = 0;
    g_cfg.lock_on = 0;
    g_cfg.persistent_lock_on = 0;
    g_cfg.vibration = 1;
    g_cfg.opacity = 0.6f;
    g_cfg.camera = 1.0f;
    memcpy(g_cfg.show, SHOW_DEFAULT, sizeof g_cfg.show);
    FILE *f = fopen(touch_cfg_path(), "r");
    if (!f) return;
    char line[512];
    while (fgets(line, sizeof line, f)) {
        char *eq = strchr(line, '=');
        if (!eq) continue;
        *eq = 0;
        char *k = line; char *v = eq + 1;
        v[strcspn(v, "\r\n")] = 0;
        if (!strcmp(k, "controls")) g_cfg.controls = atoi(v);
        else if (!strcmp(k, "hud")) g_cfg.hud = atoi(v);
        else if (!strcmp(k, "profile")) g_cfg.profile = atoi(v);
        else if (!strcmp(k, "auto_r")) g_cfg.auto_r = atoi(v);
        else if (!strcmp(k, "floating")) g_cfg.floating = atoi(v);
        else if (!strcmp(k, "combo_simultaneous")) g_cfg.combo_simultaneous = atoi(v);
        else if (!strcmp(k, "lock_on")) g_cfg.lock_on = atoi(v);
        else if (!strcmp(k, "persistent_lock_on")) g_cfg.persistent_lock_on = atoi(v);
        else if (!strcmp(k, "vibration")) g_cfg.vibration = atoi(v);
        else if (!strcmp(k, "opacity")) g_cfg.opacity = (float)atof(v);
        else if (!strcmp(k, "camera")) g_cfg.camera = (float)atof(v);
        else if (!strncmp(k, "show", 4)) {
            int i = atoi(k + 4);
            if (i >= 0 && i < TB_COUNT) g_cfg.show[i] = atoi(v);
        } else if (!strncmp(k, "combo", 5)) {
            // combo<profile>_<slot>=mask   combo_pad<profile>_<slot>=pad   combo_name<slot>=text
            if (!strncmp(k, "combo_name", 10)) {
                int s = atoi(k + 10);
                if (s >= 0 && s < TOUCH_COMBOS) { strncpy(g_cfg.combo_name[s], v, TOUCH_COMBO_NAME_MAX - 1); }
            } else if (!strncmp(k, "combo_pad", 9)) {
                int p = 0, s = 0;
                if (sscanf(k + 9, "%d_%d", &p, &s) == 2 && p >= 0 && p < TOUCH_LAYOUT_PROFILES && s >= 0 && s < TOUCH_COMBOS)
                    g_cfg.combo_pad[p][s] = atoi(v);
            } else {
                int p = 0, s = 0;
                if (sscanf(k + 5, "%d_%d", &p, &s) == 2 && p >= 0 && p < TOUCH_LAYOUT_PROFILES && s >= 0 && s < TOUCH_COMBOS)
                    g_cfg.combo[p][s] = (uint32_t)strtoul(v, NULL, 10);
            }
        }
    }
    fclose(f);
}

void touch_cfg_save(void) {
    touch_cfg_load();
    FILE *f = fopen(touch_cfg_path(), "w");
    if (!f) return;
    fprintf(f, "controls=%d\nhud=%d\nprofile=%d\nauto_r=%d\nfloating=%d\ncombo_simultaneous=%d\n",
            g_cfg.controls, g_cfg.hud, g_cfg.profile, g_cfg.auto_r, g_cfg.floating, g_cfg.combo_simultaneous);
    fprintf(f, "lock_on=%d\npersistent_lock_on=%d\nvibration=%d\nopacity=%.3f\ncamera=%.3f\n",
            g_cfg.lock_on, g_cfg.persistent_lock_on, g_cfg.vibration, g_cfg.opacity, g_cfg.camera);
    for (int i = 0; i < TB_COUNT; i++) fprintf(f, "show%d=%d\n", i, g_cfg.show[i]);
    for (int p = 0; p < TOUCH_LAYOUT_PROFILES; p++)
        for (int s = 0; s < TOUCH_COMBOS; s++) {
            if (g_cfg.combo[p][s]) fprintf(f, "combo%d_%d=%u\n", p, s, g_cfg.combo[p][s]);
            if (g_cfg.combo_pad[p][s]) fprintf(f, "combo_pad%d_%d=%d\n", p, s, g_cfg.combo_pad[p][s]);
        }
    for (int s = 0; s < TOUCH_COMBOS; s++)
        if (g_cfg.combo_name[s][0]) fprintf(f, "combo_name%d=%s\n", s, g_cfg.combo_name[s]);
    fclose(f);
}

int config_live_touch_controls(void) { touch_cfg_load(); return g_cfg.controls; }
int config_live_touch_profile(void) { touch_cfg_load(); return g_cfg.profile; }
void config_set_touch_profile(int p) { touch_cfg_load(); if (p >= 0 && p < TOUCH_LAYOUT_PROFILES) g_cfg.profile = p; }
int config_live_touch_hud(void) { touch_cfg_load(); return g_cfg.hud; }
int config_live_touch_auto_r(void) { touch_cfg_load(); return g_cfg.auto_r; }
int config_live_touch_floating(void) { touch_cfg_load(); return g_cfg.floating; }
int config_live_touch_combo_simultaneous(void) { touch_cfg_load(); return g_cfg.combo_simultaneous; }
int config_live_lock_on(void) { touch_cfg_load(); return g_cfg.lock_on; }
int config_live_persistent_lock_on(void) { touch_cfg_load(); return g_cfg.persistent_lock_on; }
int config_live_touch_vibration(void) { touch_cfg_load(); return g_cfg.vibration; }
float config_live_touch_camera(void) { touch_cfg_load(); return g_cfg.camera; }
float config_live_touch_opacity(void) { touch_cfg_load(); return g_cfg.opacity; }
int config_live_simple_touch_enabled(int m) { (void)m; return 0; }
int config_live_simple_touch_delay(int m) { return m >= 0 && m < SIMPLE_TOUCH_MODES ? 30 : 30; }
int config_live_simple_touch_distance(int m) { return m >= 0 && m < SIMPLE_TOUCH_MODES ? 2 : 2; }

int config_live_touch_show(int button) {
    touch_cfg_load();
    return (button >= 0 && button < TB_COUNT) ? g_cfg.show[button] : 0;
}

void config_toggle_touch_dpad(void) {
    touch_cfg_load();
    g_cfg.show[TB_DPAD] = !g_cfg.show[TB_DPAD];
    touch_cfg_save();
}

uint32_t config_live_touch_combo(int profile, int index) {
    touch_cfg_load();
    if (profile < 0 || profile >= TOUCH_LAYOUT_PROFILES || index < 0 || index >= TOUCH_COMBOS) return 0;
    const uint32_t configured = g_cfg.combo[profile][index];
    return configured ? configured : builtin_combo_default(profile, index);
}

int config_live_touch_combo_pad(int profile, int index) {
    touch_cfg_load();
    if (profile < 0 || profile >= TOUCH_LAYOUT_PROFILES || index < 0 || index >= TOUCH_COMBOS) return PADB_NONE;
    return g_cfg.combo_pad[profile][index];
}

void config_live_touch_combo_name(int index, char *out, size_t size) {
    touch_cfg_load();
    if (!out || !size) return;
    out[0] = 0;
    if (index < 0 || index >= TOUCH_COMBOS) return;
    SDL_utf8strlcpy(out, g_cfg.combo_name[index], size);
}

/* touch.cpp saves through this after the settings pages (the companion file is only a marker for the
   launcher's mirror sync, which the new base does not use). */
bool config_save_with_companion(const Config *config, const char *staged, const char *path, char *error, size_t error_size) {
    touch_cfg_load();
    if (!staged || !path) {
        if (error && error_size) snprintf(error, error_size, "no staged layout path");
        return false;
    }
    if (rename(staged, path) != 0) {   /* different filesystems: copy, then remove */
        FILE *in = fopen(staged, "rb");
        FILE *out = in ? fopen(path, "wb") : NULL;
        if (!in || !out) { if (in) fclose(in); if (out) fclose(out);
            if (error && error_size) snprintf(error, error_size, "cannot write %s", path); return false; }
        char buf[8192]; size_t n;
        while ((n = fread(buf, 1, sizeof buf, in)) > 0) fwrite(buf, 1, n, out);
        fclose(in); fclose(out); remove(staged);
    }
    if (config) {
        for (int p = 0; p < TOUCH_LAYOUT_PROFILES; p++)
            for (int c = 0; c < TOUCH_COMBOS; c++) {
                if (config->touch_weapon_combo[p][c][0]) g_cfg.combo[p][c] = config_combo_mask(config->touch_weapon_combo[p][c]);
                g_cfg.combo_pad[p][c] = config->touch_weapon_combo_pad[p][c];
            }
        for (int c = 0; c < TOUCH_COMBOS; c++) {
            strncpy(g_cfg.combo_name[c], config->touch_combo_name[c], TOUCH_COMBO_NAME_MAX - 1);
            g_cfg.combo_name[c][TOUCH_COMBO_NAME_MAX - 1] = 0;
        }
    }
    touch_cfg_save();
    return true;
}

void touch_cfg_set_controls(int mode) { touch_cfg_load(); g_cfg.controls = mode; touch_cfg_save(); }
void touch_cfg_set_hud(int on) { touch_cfg_load(); g_cfg.hud = on; touch_cfg_save(); }
void touch_cfg_set_opacity(float v) { touch_cfg_load(); g_cfg.opacity = v < 0.2f ? 0.2f : (v > 1.f ? 1.f : v); touch_cfg_save(); }
void touch_cfg_set_camera(float v) { touch_cfg_load(); g_cfg.camera = v < 0.2f ? 0.2f : (v > 4.f ? 4.f : v); touch_cfg_save(); }
void touch_cfg_set_vibration(int on) { touch_cfg_load(); g_cfg.vibration = on; touch_cfg_save(); }
void touch_cfg_set_floating(int on) { touch_cfg_load(); g_cfg.floating = on; touch_cfg_save(); }
void touch_cfg_set_auto_r(int on) { touch_cfg_load(); g_cfg.auto_r = on; touch_cfg_save(); }
void touch_cfg_set_combo_simultaneous(int on) { touch_cfg_load(); g_cfg.combo_simultaneous = on; touch_cfg_save(); }
void touch_cfg_set_show(int b, int on) { touch_cfg_load(); if (b >= 0 && b < TB_COUNT) g_cfg.show[b] = on; touch_cfg_save(); }
void touch_cfg_set_combo(int p, int i, uint32_t m) {
    touch_cfg_load();
    if (p >= 0 && p < TOUCH_LAYOUT_PROFILES && i >= 0 && i < TOUCH_COMBOS) g_cfg.combo[p][i] = m;
    touch_cfg_save();
}
void touch_cfg_set_combo_pad(int p, int i, int pad) {
    touch_cfg_load();
    if (p >= 0 && p < TOUCH_LAYOUT_PROFILES && i >= 0 && i < TOUCH_COMBOS) g_cfg.combo_pad[p][i] = pad;
    touch_cfg_save();
}
void touch_cfg_set_profile(int p) { config_set_touch_profile(p); touch_cfg_save(); }
