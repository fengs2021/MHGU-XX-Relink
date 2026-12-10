#ifndef MHGU_TOUCH_CFG_H
#define MHGU_TOUCH_CFG_H
/* Touch settings for runtime/touch.cpp.
   The new base does not carry the [Touch] section the port's touch.cpp came from, so the settings,
   their live state and the built-in per-weapon combo defaults live here, in one self-contained
   module: nothing else in the runtime has to know about touch. Values are persisted in
   <MHGU_HOME>/touch.cfg and read back through the config_live_touch_* accessors touch.cpp calls. */
#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

enum { TOUCH_AUTO, TOUCH_ON, TOUCH_OFF };   // [Touch] Controls
enum { HUD_OFF, HUD_ON };                  // [Touch] MoveHUD

/* the game's buttons, for showing each on the screen or not */
enum { TB_ATTACKS, TB_DODGE, TB_GUARD, TB_SHEATHE, TB_PLUS, TB_MINUS, TB_DPAD, TB_L, TB_ZL, TB_ZR, TB_L3, TB_R3,
       TB_STICK, TB_RANGED, TB_FIRE, TB_SECOND, TB_AIM, TB_RSPECIAL, TB_AMMO, TB_ITEM_ARROWS, TB_MENU_ZL, TB_MENU_ZR,
       TB_COUNT };
#define TOUCH_SHOW_DEFAULT {1, 1, 1, 1, 1, 0, 1, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0}

#define TOUCH_COMBOS 6
#define SIMPLE_TOUCH_MODES 4
#define TOUCH_COMBO_NAME_MAX 64
#define TOUCH_WEAPON_LAYOUTS 15
#define TOUCH_LEGACY_LAYOUTS 4
#define TOUCH_UNIVERSAL_PROFILE (TOUCH_WEAPON_LAYOUTS + TOUCH_LEGACY_LAYOUTS)
#define TOUCH_LAYOUT_PROFILES (TOUCH_UNIVERSAL_PROFILE + 1)

/* a controller's buttons a combined button can sit on */
enum { PADB_NONE, PADB_L3, PADB_R3, PADB_MINUS, PADB_GUIDE, PADB_MISC, PADB_PADDLE1, PADB_PADDLE2, PADB_PADDLE3,
       PADB_PADDLE4, PADB_TOUCHPAD, PADB_COUNT };

int config_live_touch_controls(void);
int config_live_touch_profile(void);
void config_set_touch_profile(int profile);
int config_live_touch_hud(void);
int config_live_touch_auto_r(void);
int config_live_touch_floating(void);
int config_live_simple_touch_enabled(int mode);
int config_live_simple_touch_delay(int mode);
int config_live_simple_touch_distance(int mode);
int config_live_touch_combo_simultaneous(void);
int config_live_lock_on(void);
int config_live_persistent_lock_on(void);
int config_live_touch_show(int button);
void config_toggle_touch_dpad(void);
uint32_t config_live_touch_combo(int profile, int index);
int config_live_touch_combo_pad(int profile, int index);
void config_live_touch_combo_name(int index, char *out, size_t size);
uint32_t config_combo_mask(const char *text);
void config_combo_text(uint32_t mask, char *out, size_t size);
float config_live_touch_camera(void);
float config_live_touch_opacity(void);
int config_live_touch_vibration(void);

/* the settings UI edits these */
void touch_cfg_set_controls(int mode);
void touch_cfg_set_hud(int on);
void touch_cfg_set_opacity(float v);
void touch_cfg_set_camera(float v);
void touch_cfg_set_vibration(int on);
void touch_cfg_set_floating(int on);
void touch_cfg_set_auto_r(int on);
void touch_cfg_set_combo_simultaneous(int on);
void touch_cfg_set_show(int button, int on);
void touch_cfg_set_combo(int profile, int index, uint32_t mask);
void touch_cfg_set_combo_pad(int profile, int index, int pad);
void touch_cfg_set_profile(int profile);
void touch_cfg_load(void);
void touch_cfg_save(void);
const char *touch_cfg_path(void);

#ifdef __cplusplus
}
#endif
#endif
