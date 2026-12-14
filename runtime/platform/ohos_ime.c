// System keyboard for the game's text entries (names, chat): the runtime's textinput.c holds what is typed and reads
// SDL_EVENT_TEXT_INPUT / key events; on a phone it expects the platform keyboard to appear while textinput_active()
// or overlay_wants_text() is true. Here that is the OHOS Input Method C API (the same call the old port used):
// attach a text editor proxy while a field is up, detach when it goes, and forward the callbacks as SDL events.
#define _GNU_SOURCE
typedef __CHAR16_TYPE__ char16_t;  // the C API headers are C++-flavoured: they use char16_t before any C header defines it
#include <SDL3/SDL.h>
#include <inputmethod/inputmethod_attach_options_capi.h>
#include <inputmethod/inputmethod_controller_capi.h>
#include <inputmethod/inputmethod_text_editor_proxy_capi.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "../overlay.h"
#include "../textinput.h"

static InputMethod_TextEditorProxy *g_proxy;
static InputMethod_InputMethodProxy *g_im;
static InputMethod_AttachOptions *g_opts;
static volatile bool g_attached;
static volatile bool g_enabled = true;

static void push_text(const char *s) {
    // SDL3's SDL_TextInputEvent.text is a pointer: the event queue copies the struct, not the string, so the text has
    // to stay alive past the push — a ring of static buffers does that without an allocator per keystroke.
    static char ring[8][64];
    static int next;
    char *buf = ring[next++ & 7];
    snprintf(buf, 64, "%.63s", s);
    SDL_Event e;
    SDL_zero(e);
    e.type = SDL_EVENT_TEXT_INPUT;
    e.text.text = buf;
    SDL_PushEvent(&e);
}

static void push_key(SDL_Scancode sc, SDL_Keycode key) {
    SDL_Event e;
    SDL_zero(e);
    e.type = SDL_EVENT_KEY_DOWN;
    e.key.scancode = sc;
    e.key.key = key;
    e.key.down = true;
    SDL_PushEvent(&e);
    e.type = SDL_EVENT_KEY_UP;
    e.key.down = false;
    SDL_PushEvent(&e);
}

static void utf16_to_utf8(const char16_t *src, size_t len, char *dst, size_t dstsz) {
    size_t o = 0;
    for (size_t i = 0; i < len && o + 4 < dstsz; i++) {
        unsigned int c = (unsigned int)src[i];
        if (c >= 0xD800 && c <= 0xDBFF && i + 1 < len) {
            unsigned int lo = (unsigned int)src[i + 1];
            if (lo >= 0xDC00 && lo <= 0xDFFF) { c = 0x10000 + ((c - 0xD800) << 10) + (lo - 0xDC00); i++; }
        }
        if (c < 0x80) dst[o++] = (char)c;
        else if (c < 0x800) { dst[o++] = (char)(0xC0 | (c >> 6)); dst[o++] = (char)(0x80 | (c & 0x3F)); }
        else if (c < 0x10000) { dst[o++] = (char)(0xE0 | (c >> 12)); dst[o++] = (char)(0x80 | ((c >> 6) & 0x3F)); dst[o++] = (char)(0x80 | (c & 0x3F)); }
        else { dst[o++] = (char)(0xF0 | (c >> 18)); dst[o++] = (char)(0x80 | ((c >> 12) & 0x3F)); dst[o++] = (char)(0x80 | ((c >> 6) & 0x3F)); dst[o++] = (char)(0x80 | (c & 0x3F)); }
    }
    dst[o] = 0;
}

static void cb_insert(InputMethod_TextEditorProxy *p, const char16_t *text, size_t len) {
    (void)p;
    char buf[512];
    utf16_to_utf8(text, len, buf, sizeof buf);
    push_text(buf);
}
static void cb_del_back(InputMethod_TextEditorProxy *p, int32_t len) {
    (void)p; (void)len;
    push_key(SDL_SCANCODE_BACKSPACE, SDLK_BACKSPACE);
}
static void cb_del_fwd(InputMethod_TextEditorProxy *p, int32_t len) {
    (void)p; (void)len;
    push_key(SDL_SCANCODE_DELETE, SDLK_DELETE);
}
static void cb_enter(InputMethod_TextEditorProxy *p, InputMethod_EnterKeyType type) {
    (void)p; (void)type;
    push_key(SDL_SCANCODE_RETURN, SDLK_RETURN);
}

static void ime_attach(void) {
    if (g_attached || !g_enabled) return;
    g_proxy = OH_TextEditorProxy_Create();
    if (!g_proxy) return;
    OH_TextEditorProxy_SetInsertTextFunc(g_proxy, cb_insert);
    OH_TextEditorProxy_SetDeleteBackwardFunc(g_proxy, cb_del_back);
    OH_TextEditorProxy_SetDeleteForwardFunc(g_proxy, cb_del_fwd);
    OH_TextEditorProxy_SetSendEnterKeyFunc(g_proxy, cb_enter);
    g_opts = OH_AttachOptions_Create(true);  // show the keyboard
    if (!g_opts) { OH_TextEditorProxy_Destroy(g_proxy); g_proxy = NULL; return; }
    if (OH_InputMethodController_Attach(g_proxy, g_opts, &g_im) != IME_ERR_OK) {
        OH_AttachOptions_Destroy(g_opts); g_opts = NULL;
        OH_TextEditorProxy_Destroy(g_proxy); g_proxy = NULL;
        fprintf(stderr, "[ime] attach failed\n");
        return;
    }
    g_attached = true;
    fprintf(stderr, "[ime] attached (system keyboard shown)\n");
}

static void ime_detach(void) {
    if (!g_attached) return;
    if (g_im) OH_InputMethodController_Detach(g_im);
    g_im = NULL;
    if (g_opts) { OH_AttachOptions_Destroy(g_opts); g_opts = NULL; }
    if (g_proxy) { OH_TextEditorProxy_Destroy(g_proxy); g_proxy = NULL; }
    g_attached = false;
    fprintf(stderr, "[ime] detached\n");
}

// The game does not call us when its text box opens: textinput_active() / overlay_wants_text() are the state the
// runtime itself polls for SDL_StartTextInput, so watch them.
static void *ime_watch(void *arg) {
    (void)arg;
    bool was = false;
    for (;;) {
        bool want = g_enabled && (textinput_active() || overlay_wants_text());
        if (want && !was) ime_attach();
        else if (!want && was) ime_detach();
        was = want;
        usleep(100 * 1000);
    }
    return NULL;
}

void ohos_ime_start(void) {
    static bool started;
    if (started) return;
    started = true;
    pthread_t t;
    if (pthread_create(&t, NULL, ime_watch, NULL) == 0) pthread_detach(t);
}

// ArkTS: 0 = off (the launcher's page is not the game's), 1 = on.
void ohos_ime_set_enabled(int on) {
    g_enabled = on != 0;
    if (!g_enabled) ime_detach();
}
