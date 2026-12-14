// Touch, as the ArkTS shell sees it (XComponent onTouch), into the runtime: the port's own touch controls
// (runtime/touch.cpp) and its settings panel are driven by SDL finger events, which SDL's OHOS video driver does not
// produce for an XComponent in SURFACE mode — the shell forwards the fingers here instead.
//
// Coordinates arrive normalized to the component (0..1, y down), which is what SDL_TouchFingerEvent carries, so the
// runtime's own scaling (window size, safe areas) stays the single place that decides where a control is.
#define _GNU_SOURCE
#include <SDL3/SDL.h>
#include <stdint.h>
#include <stdio.h>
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
