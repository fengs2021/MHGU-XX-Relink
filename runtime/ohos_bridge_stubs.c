/* Bridges for the handful of accessors the new base's overlay / binding view call and the portable
   build's settings panel does not provide. Each one is either inert (a host UI hint the portable
   layout draws itself) or a config value the portable config has under a different name. */
#include <stdbool.h>
#include <stdint.h>

/* the new base draws a controller picture in the settings; the portable layout draws its own rows */
int settings_panel_controller(void) { return 0; }
int settings_panel_controller_capture(void) { return 0; }

/* the pointer spinners those rows use (hle/menuptr.c in the new base has no spinner of its own) */
int menuptr_spinner_open(void) { return 0; }
int menuptr_spinner_step(int dir) { (void)dir; return 0; }
int menuptr_click_confirms(void) { return 0; }

/* [HDR] UIBrightness and the stick deadzone: kept as write-through no-ops so the new base's overlay can
   call them; the portable settings menu has no row for either yet */
void config_set_live_hdr(float nits) { (void)nits; }
int config_live_stick_deadzone(void) { return 0; }
