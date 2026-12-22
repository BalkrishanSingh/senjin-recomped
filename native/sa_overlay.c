/* sa_overlay.c - TATE-aware in-game Pause Menu, Settings, and Controls overlay.
 * Renders to an upright RGBA bitmap via CoreGraphics/AppKit (sa_mac.m) and draws
 * it as an OpenGL quad rotated to match the active TATE mode & direction. */
#ifdef __APPLE__
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <SDL2/SDL.h>
#include <OpenGL/gl3.h>
#include "sa_host.h"
#include "version.h"

#define OV_W 1080
#define OV_H 1260
#define MAX_ROWS 16

enum {
    PAGE_PAUSE = 0,
    PAGE_SETTINGS,
    PAGE_CONTROLS,
    PAGE_CONFIRM_RESTART,
};

enum {
    PAD_TARGET_NONE  = -2,
    PAD_TARGET_START = -1,
};

static int g_page;
static int g_sel;
static int g_pause_sel;
static int g_hover = -1;
static int g_dirty = 1;
static int g_ev_dy, g_ev_dx, g_ev_ok, g_ev_back;
static int g_ev_click, g_ev_rclick;
static int g_mouse_x, g_mouse_y, g_mouse_moved;
static int g_click_x, g_click_y;

static void clear_events(void) {
    g_ev_dy = g_ev_dx = g_ev_ok = g_ev_back = 0;
    g_ev_click = g_ev_rclick = 0;
    g_mouse_moved = 0;
}

static void goto_page(int page) {
    if (g_page == PAGE_PAUSE && page != PAGE_PAUSE)
        g_pause_sel = g_sel;
    g_page = page;
    g_sel = (page == PAGE_PAUSE) ? g_pause_sel : 0;
    g_hover = -1;
    clear_events();
    g_dirty = 1;
}
static int g_active;
static int g_auto_mode;
static int g_ctl_mode;         /* 0 = Gamepad, 1 = Keyboard 1, 2 = Keyboard 2 */
static int g_capturing;
static int g_cap_act = -1;
static int g_cap_wait_release;
static uint32_t g_cap_prev_pad;
static int g_pad_wait_release;
static int g_confirm_back_page;
static int g_confirm_back_sel;
static int g_confirm_resume_on_cancel;

static uint8_t *g_rgba;
static GLuint g_tex, g_prog, g_vao, g_vbo;
static GLint g_u_tex = -1;

/* Pending discrete events fed by sa_overlay_on_sdl_event() */
static int g_cap_key_sc, g_cap_key_clear, g_cap_key_cancel, g_cap_pad_code;

static const char *ACT_LABELS[SA_ACT_N] = {
    "Up", "Down", "Left", "Right",
    "Start", "Shot", "Power-up", "Rapid Shot",
    "Blow", "Pause", "Reset"
};
static const char *CRT_NAMES[4] = { "Off", "Soft", "Medium", "Strong" };
static const char *LAT_NAMES[3] = { "Driver (2-3f lag)", "Balanced (1f lag)", "Lowest (0f, +GPU)" };

/* Single source of truth for row vertical layout (shared with sa_mac_draw_overlay_rgba). */
void sa_overlay_row_layout(int count, float *start_y, float *row_h) {
    float list_top = 166.0f;
    float list_bot = (float)OV_H - 96.0f;
    float denom = (float)(count > 10 ? count : 10);
    float rh = (list_bot - list_top) / denom;
    if (rh > 82.0f) rh = 82.0f;
    float total_h = rh * (float)count;
    if (row_h) *row_h = rh;
    if (start_y) *start_y = list_top + ((list_bot - list_top) - total_h) * 0.42f;
}

static int pad_target_for_act(int act) {
    switch (act) {
    case SA_ACT_START:   return PAD_TARGET_START;
    case SA_ACT_SHOT:    return 0;
    case SA_ACT_POWERUP: return 1;
    case SA_ACT_RAPID:   return 2;
    case SA_ACT_BLOW:    return 3;
    case SA_ACT_PAUSE:   return 4;
    case SA_ACT_RESET:   return 5;
    default:             return PAD_TARGET_NONE;
    }
}
static int pad_get_for_act(int act) {
    int t = pad_target_for_act(act);
    if (t == PAD_TARGET_START) return sa_pad_start;
    if (t >= 0 && t < 6) return sa_padmap[t];
    return 0;
}
static void pad_set_for_act(int act, int code) {
    int t = pad_target_for_act(act);
    if (t == PAD_TARGET_START) sa_pad_start = code;
    else if (t >= 0 && t < 6) sa_padmap[t] = code;
    sa_config_save_padmap();
}

static const char *scancode_label_buf(int sc, char *buf, size_t n) {
    if (sc <= 0) return "—";
    switch (sc) {
    case SDL_SCANCODE_UP: return "↑ Up";
    case SDL_SCANCODE_DOWN: return "↓ Down";
    case SDL_SCANCODE_LEFT: return "← Left";
    case SDL_SCANCODE_RIGHT: return "→ Right";
    case SDL_SCANCODE_RETURN: return "↩ Return";
    case SDL_SCANCODE_SPACE: return "Space";
    case SDL_SCANCODE_LSHIFT: return "LShift";
    case SDL_SCANCODE_RSHIFT: return "RShift";
    case SDL_SCANCODE_LCTRL: return "LCtrl";
    case SDL_SCANCODE_RCTRL: return "RCtrl";
    case SDL_SCANCODE_LALT: return "LOpt";
    case SDL_SCANCODE_RALT: return "ROpt";
    default: {
        const char *nm = SDL_GetScancodeName((SDL_Scancode)sc);
        if (nm && *nm) { snprintf(buf, n, "%s", nm); return buf; }
        snprintf(buf, n, "Key %d", sc);
        return buf;
    }
    }
}

enum {
    ID_NONE = 0,
    ID_RESUME, ID_RESTART, ID_SETTINGS, ID_CONTROLS, ID_FS, ID_TATE, ID_QUIT,
    ID_CRT, ID_BEZEL, ID_INTSCALE, ID_LAT,
    ID_BACK,
    ID_CTL_MODE, ID_CTL_RESET,
    ID_CTL_ACT_BASE = 100,
    ID_CONFIRM_NO = 200, ID_CONFIRM_YES = 201,
};

typedef struct {
    int id;
    int kind;
    char label[64];
    char value[64];
} ov_row;

static int build_rows(ov_row *rows, char *title, size_t tn, char *sub, size_t sn, char *footer, size_t fn) {
    int n = 0;
    int tate = sa_video_get_tate();
    int tdir = sa_video_get_tate_dir();
    int fs = sa_video_get_fullscreen();

    if (g_page == PAGE_PAUSE) {
        snprintf(title, tn, "PAUSED");
        if (g_auto_mode) snprintf(sub, sn, "Auto-paused");
        else snprintf(sub, sn, "Senjin Aleste · v%s", SALE_VERSION_FULL);
        snprintf(footer, fn, "↑↓ Navigate   ↩ / A Confirm   Esc / B Resume   Click supported");

        rows[n++] = (ov_row){ ID_RESUME,   SA_OV_RK_NORMAL, "Resume",       "" };
        rows[n++] = (ov_row){ ID_RESTART,  SA_OV_RK_NORMAL, "Restart Game", "" };
        rows[n++] = (ov_row){ ID_SETTINGS, SA_OV_RK_NORMAL, "Settings",     "›" };
        rows[n++] = (ov_row){ ID_CONTROLS, SA_OV_RK_NORMAL, "Controls",     "›" };
        rows[n++] = (ov_row){ ID_QUIT,     SA_OV_RK_DANGER, "Quit Game",    "" };
        return n;
    }

    if (g_page == PAGE_SETTINGS) {
        snprintf(title, tn, "SETTINGS");
        snprintf(sub, sn, "Saved immediately · applies live");
        snprintf(footer, fn, "←→ / ↩ Change   Esc / B Back   F7 TATE · F8 Bezel · F9 CRT");

        int crt = sa_video_get_crt();
        int nobezel = sa_video_get_nobezel();
        int isc = sa_video_get_intscale();
        int lat = sa_video_get_latency();

        rows[n] = (ov_row){ ID_CRT, SA_OV_RK_CYCLE, "CRT Filter", "" };
        snprintf(rows[n++].value, 64, "%s", CRT_NAMES[crt & 3]);

        rows[n] = (ov_row){ ID_BEZEL, tate ? SA_OV_RK_MUTED : SA_OV_RK_CYCLE, "Bezel Artwork", "" };
        snprintf(rows[n++].value, 64, "%s", tate ? "Off (TATE)" : (nobezel ? "Off" : "On"));

        rows[n] = (ov_row){ ID_TATE, SA_OV_RK_CYCLE, "TATE Mode", "" };
        snprintf(rows[n++].value, 64, "%s", !tate ? "Off" : (tdir == 2 ? "CCW (90°)" : "CW (90°)"));

        rows[n] = (ov_row){ ID_INTSCALE, SA_OV_RK_CYCLE, "Integer Scale", "" };
        snprintf(rows[n++].value, 64, "%s", isc ? "On" : "Off");

        rows[n] = (ov_row){ ID_LAT, SA_OV_RK_CYCLE, "Input Latency", "" };
        snprintf(rows[n++].value, 64, "%s", LAT_NAMES[lat < 0 ? 0 : (lat > 2 ? 2 : lat)]);

        rows[n] = (ov_row){ ID_FS, SA_OV_RK_CYCLE, "Full Screen", "" };
        snprintf(rows[n++].value, 64, "%s", fs ? "On" : "Off");

        rows[n++] = (ov_row){ ID_BACK, SA_OV_RK_NORMAL, "Back", "" };
        return n;
    }

    if (g_page == PAGE_CONTROLS) {
        snprintf(title, tn, "CONTROLS");
        if (g_capturing) {
            snprintf(sub, sn, "Rebinding %s…", ACT_LABELS[g_cap_act]);
            snprintf(footer, fn, "Press any %s   ·   Esc cancels   ·   Delete clears",
                     g_ctl_mode == 0 ? "controller button" : "key");
        } else {
            snprintf(sub, sn, "Saved immediately · applies live");
            snprintf(footer, fn, "←→ Input Slot   ↩ / A Rebind   Esc / B Back");
        }

        rows[n] = (ov_row){ ID_CTL_MODE, SA_OV_RK_CYCLE, "Input Slot", "" };
        snprintf(rows[n++].value, 64, "%s",
                 g_ctl_mode == 0 ? "Gamepad" : (g_ctl_mode == 1 ? "Keyboard 1" : "Keyboard 2"));

        char kbuf[64];
        for (int i = 0; i < SA_ACT_N; i++) {
            int bindable = (g_ctl_mode != 0) || (pad_target_for_act(i) != PAD_TARGET_NONE);
            rows[n].id = ID_CTL_ACT_BASE + i;
            snprintf(rows[n].label, 64, "%s", ACT_LABELS[i]);
            if (g_capturing && g_cap_act == i) {
                rows[n].kind = SA_OV_RK_BIND;
                snprintf(rows[n].value, 64, "%s", g_ctl_mode == 0 ? "Press button…" : "Press key…");
            } else if (!bindable) {
                rows[n].kind = SA_OV_RK_MUTED;
                snprintf(rows[n].value, 64, "D-Pad / Stick");
            } else if (g_ctl_mode == 0) {
                rows[n].kind = SA_OV_RK_NORMAL;
                snprintf(rows[n].value, 64, "%s", sa_pad_code_name(pad_get_for_act(i)));
            } else {
                rows[n].kind = SA_OV_RK_NORMAL;
                snprintf(rows[n].value, 64, "%s",
                         scancode_label_buf(sa_keybinds[i][g_ctl_mode - 1], kbuf, sizeof kbuf));
            }
            n++;
        }
        rows[n++] = (ov_row){ ID_CTL_RESET, SA_OV_RK_DANGER, "Reset All Defaults", "" };
        rows[n++] = (ov_row){ ID_BACK,      SA_OV_RK_NORMAL, "Back",               "" };
        return n;
    }

    snprintf(title, tn, "RESTART GAME?");
    snprintf(sub, sn, "Returns to the title screen.");
    snprintf(footer, fn, "Unsaved run progress will be lost.");
    rows[n++] = (ov_row){ ID_CONFIRM_NO,  SA_OV_RK_NORMAL, "Cancel",      "" };
    rows[n++] = (ov_row){ ID_CONFIRM_YES, SA_OV_RK_DANGER, "Restart Now", "" };
    return n;
}

static void start_capture(int act) {
    if (act < 0 || act >= SA_ACT_N) return;
    if (g_ctl_mode == 0 && pad_target_for_act(act) == PAD_TARGET_NONE) return;
    sa_clear_inputs();
    g_capturing = 1;
    g_cap_act = act;
    sa_input_capturing = 1;
    g_cap_key_sc = g_cap_key_clear = g_cap_key_cancel = g_cap_pad_code = 0;
    g_cap_prev_pad = sa_pad_poll_pressed_mask();
    g_cap_wait_release = (g_cap_prev_pad != 0);
    g_dirty = 1;
    sa_log("overlay: capture start for %s (mode=%d, prevMask=0x%x)", ACT_LABELS[act], g_ctl_mode, g_cap_prev_pad);
}

static void seed_mouse_pos(void) {
    extern SDL_Window *sa_window;
    if (sa_window) {
        int gx = 0, gy = 0, wx = 0, wy = 0;
        SDL_GetGlobalMouseState(&gx, &gy);
        SDL_GetWindowPosition(sa_window, &wx, &wy);
        g_mouse_x = gx - wx;
        g_mouse_y = gy - wy;
    } else {
        SDL_GetMouseState(&g_mouse_x, &g_mouse_y);
    }
}

static void stop_capture(void) {
    if (!g_capturing) return;
    g_capturing = 0;
    g_cap_act = -1;
    sa_input_capturing = 0;
    g_pad_wait_release = 1;
    g_cap_key_sc = g_cap_key_clear = g_cap_key_cancel = g_cap_pad_code = 0;
    sa_pause_wait_release();
    sa_reset_wait_release();
    sa_esc_sync();
    clear_events();
    seed_mouse_pos();
    g_dirty = 1;
}

void sa_overlay_mark_dirty(void) { g_dirty = 1; }

void sa_overlay_open(int auto_mode) {
    g_active = 1;
    g_auto_mode = auto_mode;
    g_confirm_resume_on_cancel = 0;
    g_pause_sel = 0;
    goto_page(PAGE_PAUSE);
    g_capturing = 0;
    g_cap_act = -1;
    sa_input_capturing = 0;
    g_pad_wait_release = 1;
    seed_mouse_pos();
}

void sa_overlay_open_confirm_restart(int resume_on_cancel) {
    stop_capture();
    if (g_page == PAGE_CONFIRM_RESTART) return;
    g_auto_mode = 0;
    g_confirm_back_page = g_page;
    g_confirm_back_sel = g_sel;
    g_confirm_resume_on_cancel = resume_on_cancel ? 1 : 0;
    goto_page(PAGE_CONFIRM_RESTART);
}

static int cancel_confirm(void) {
    if (g_confirm_resume_on_cancel) {
        g_confirm_resume_on_cancel = 0;
        g_page = PAGE_PAUSE;
        return 1;
    }
    g_page = g_confirm_back_page;
    g_sel = (g_confirm_back_page == PAGE_PAUSE) ? g_pause_sel : g_confirm_back_sel;
    g_hover = -1;
    clear_events();
    g_dirty = 1;
    return 0;
}

void sa_overlay_close(void) {
    stop_capture();
    g_active = 0;
    g_auto_mode = 0;
    g_hover = -1;
}

void sa_overlay_on_sdl_event(const SDL_Event *e) {
    if (!g_active || !e) return;
    if (e->type == SDL_WINDOWEVENT && e->window.event == SDL_WINDOWEVENT_LEAVE) {
        if (g_hover != -1) { g_hover = -1; g_dirty = 1; }
        g_mouse_moved = 0;
        return;
    }
    if (e->type == SDL_MOUSEMOTION) {
        if (g_capturing) return;
        if (e->motion.x == g_mouse_x && e->motion.y == g_mouse_y) return;
        g_mouse_x = e->motion.x;
        g_mouse_y = e->motion.y;
        g_mouse_moved = 1;
        return;
    }
    if (e->type == SDL_MOUSEBUTTONDOWN) {
        if (g_capturing) return;
        g_mouse_x = e->button.x;
        g_mouse_y = e->button.y;
        if (e->button.button == SDL_BUTTON_LEFT) {
            g_click_x = e->button.x;
            g_click_y = e->button.y;
            g_ev_click = 1;
        } else if (e->button.button == SDL_BUTTON_RIGHT) {
            g_ev_rclick = 1;
        }
        return;
    }
    if (e->type == SDL_CONTROLLERBUTTONDOWN && g_capturing && g_ctl_mode == 0) {
        int code = sa_sdl_btn_to_pad_code(e->cbutton.button);
        if (code && !g_cap_wait_release) g_cap_pad_code = code;
        return;
    }
    if (e->type == SDL_JOYBUTTONDOWN && g_capturing && g_ctl_mode == 0 && !SDL_IsGameController(e->jbutton.which)) {
        int code = sa_joy_btn_to_pad_code(e->jbutton.button);
        if (code && !g_cap_wait_release) g_cap_pad_code = code;
        return;
    }
    if (e->type == SDL_CONTROLLERAXISMOTION && g_capturing && g_ctl_mode == 0) {
        if (!g_cap_wait_release && e->caxis.value > 16384) {
            if (e->caxis.axis == SDL_CONTROLLER_AXIS_TRIGGERLEFT) g_cap_pad_code = 15;
            else if (e->caxis.axis == SDL_CONTROLLER_AXIS_TRIGGERRIGHT) g_cap_pad_code = 16;
        }
        return;
    }
    if (e->type == SDL_KEYDOWN) {
        if (e->key.keysym.mod & KMOD_GUI) return;
        SDL_Scancode sc = e->key.keysym.scancode;
        if (g_capturing) {
            if (sc == SDL_SCANCODE_ESCAPE) g_cap_key_cancel = 1;
            else if (sc == SDL_SCANCODE_BACKSPACE || sc == SDL_SCANCODE_DELETE) g_cap_key_clear = 1;
            else if (g_ctl_mode != 0 && sc > 0 && sc < SDL_NUM_SCANCODES && !e->key.repeat) g_cap_key_sc = (int)sc;
            return;
        }
        if (sc == SDL_SCANCODE_UP || sc == SDL_SCANCODE_W) { if (g_ev_dy > -4) g_ev_dy--; }
        else if (sc == SDL_SCANCODE_DOWN || sc == SDL_SCANCODE_S) { if (g_ev_dy < 4) g_ev_dy++; }
        else if (sc == SDL_SCANCODE_LEFT || sc == SDL_SCANCODE_A) { if (g_ev_dx > -4) g_ev_dx--; }
        else if (sc == SDL_SCANCODE_RIGHT || sc == SDL_SCANCODE_D) { if (g_ev_dx < 4) g_ev_dx++; }
        else if (sc == SDL_SCANCODE_RETURN || sc == SDL_SCANCODE_KP_ENTER || sc == SDL_SCANCODE_SPACE || sc == SDL_SCANCODE_Z) {
            if (!(sc == SDL_SCANCODE_RETURN && (e->key.keysym.mod & KMOD_ALT)) && !e->key.repeat) g_ev_ok = 1;
        } else if (sc == SDL_SCANCODE_BACKSPACE && !e->key.repeat) {
            g_ev_back = 1;
        }
    }
}

static int apply_row(int id, int dir) {
    switch (id) {
    case ID_RESUME: return 1;
    case ID_RESTART:
        sa_overlay_open_confirm_restart(0);
        return 0;
    case ID_SETTINGS:
        goto_page(PAGE_SETTINGS);
        return 0;
    case ID_CONTROLS:
        goto_page(PAGE_CONTROLS);
        return 0;
    case ID_QUIT:
        sa_request_quit();
        return 0;
    case ID_BACK:
        goto_page(PAGE_PAUSE);
        return 0;
    case ID_CONFIRM_NO:
        return cancel_confirm();
    case ID_CONFIRM_YES:
        sa_request_restart(1);
        return 0;
    case ID_CRT:
        sa_video_set_crt((sa_video_get_crt() + (dir < 0 ? 3 : 1)) & 3);
        g_dirty = 1; return 0;
    case ID_BEZEL:
        if (!sa_video_get_tate()) { sa_video_set_nobezel(!sa_video_get_nobezel()); g_dirty = 1; }
        return 0;
    case ID_TATE: {
        int t = sa_video_get_tate();
        int td = sa_video_get_tate_dir();
        if (!t) { sa_video_set_tate_dir(dir < 0 ? 2 : 1); sa_video_set_tate(1); }
        else if (dir < 0) { if (td == 2) sa_video_set_tate_dir(1); else sa_video_set_tate(0); }
        else { if (td == 1) sa_video_set_tate_dir(2); else sa_video_set_tate(0); }
        g_dirty = 1; return 0;
    }
    case ID_INTSCALE:
        sa_video_set_intscale(!sa_video_get_intscale());
        g_dirty = 1; return 0;
    case ID_LAT:
        sa_video_set_latency((sa_video_get_latency() + (dir < 0 ? 2 : 1)) % 3);
        g_dirty = 1; return 0;
    case ID_FS:
        sa_video_toggle_fullscreen();
        g_dirty = 1; return 0;
    case ID_CTL_MODE:
        g_ctl_mode = (g_ctl_mode + (dir < 0 ? 2 : 1)) % 3;
        g_dirty = 1; return 0;
    case ID_CTL_RESET:
        sa_keys_reset_defaults();
        sa_keys_save();
        for (int i = 0; i < 6; i++) sa_padmap[i] = SA_PADMAP_DEFAULTS[i];
        sa_pad_start = 5;
        sa_config_save_padmap();
        g_dirty = 1; return 0;
    default:
        if (id >= ID_CTL_ACT_BASE && id < ID_CTL_ACT_BASE + SA_ACT_N) start_capture(id - ID_CTL_ACT_BASE);
        return 0;
    }
}

static void card_geom(int ww, int wh, int tate, float *scale, float *W, float *H) {
    *W = (float)OV_W;
    *H = (float)OV_H;
    float max_w = (float)ww * 0.88f;
    float max_h = (float)wh * 0.88f;
    float s = tate ? ((max_w / *H < max_h / *W) ? max_w / *H : max_h / *W)
                   : ((max_w / *W < max_h / *H) ? max_w / *W : max_h / *H);
    if (s > 1.0f) s = 1.0f;
    *scale = s;
}

static int mouse_to_row(int mx, int my, int row_count) {
    extern SDL_Window *sa_window;
    if (!sa_window || row_count <= 0) return -1;
    int lw = 0, lh = 0, dw = 0, dh = 0;
    SDL_GetWindowSize(sa_window, &lw, &lh);
    SDL_GL_GetDrawableSize(sa_window, &dw, &dh);
    if (lw <= 0 || lh <= 0 || dw <= 0 || dh <= 0) return -1;
    float px = (float)mx * ((float)dw / (float)lw);
    float py = (float)(lh - my) * ((float)dh / (float)lh);

    int tate = sa_video_is_tate_active();
    int tdir = sa_video_get_tate_dir();
    float s, W, H;
    card_geom(dw, dh, tate, &s, &W, &H);

    float cx = px - (float)dw * 0.5f;
    float cy = py - (float)dh * 0.5f;
    float dx = !tate ? cx : (tdir == 2 ? -cy : cy);
    float dy = !tate ? cy : (tdir == 2 ?  cx : -cx);
    float u = 0.5f + dx / (W * s);
    float v_top = 0.5f - dy / (H * s);
    if (u < 0.04f || u > 0.96f || v_top < 0.0f || v_top > 1.0f) return -1;

    float card_y = v_top * (float)OV_H;
    float start_y = 0.0f, row_h = 0.0f;
    sa_overlay_row_layout(row_count, &start_y, &row_h);
    if (card_y < start_y || card_y >= start_y + row_h * (float)row_count) return -1;
    int idx = (int)((card_y - start_y) / row_h);
    return (idx >= 0 && idx < row_count) ? idx : -1;
}

int sa_overlay_handle_pause(void) {
    ov_row rows[MAX_ROWS];
    char title[64], sub[128], footer[128];
    int n = build_rows(rows, title, sizeof title, sub, sizeof sub, footer, sizeof footer);
    if (g_sel >= n) g_sel = n - 1;
    if (g_sel < 0) g_sel = 0;

    uint32_t pmask = 0;
    int16_t lx = 0, ly = 0;
    sa_pad_poll_snapshot(&pmask, &lx, &ly);

    if (g_capturing) {
        if (g_cap_key_cancel) { stop_capture(); return 0; }
        if (g_cap_key_clear) {
            if (g_ctl_mode == 0) pad_set_for_act(g_cap_act, 0);
            else { sa_keybinds[g_cap_act][g_ctl_mode - 1] = 0; sa_keys_save(); }
            stop_capture();
            return 0;
        }
        if (g_ctl_mode != 0 && g_cap_key_sc > 0) {
            sa_keybinds[g_cap_act][g_ctl_mode - 1] = g_cap_key_sc;
            sa_keys_save();
            sa_log("overlay: bound %s key slot %d -> sc=%d", ACT_LABELS[g_cap_act], g_ctl_mode, g_cap_key_sc);
            stop_capture();
            return 0;
        }
        if (g_ctl_mode == 0) {
            if (g_cap_wait_release) {
                if (pmask == 0) g_cap_wait_release = 0;
                g_cap_prev_pad = pmask;
                return 0;
            }
            int code = g_cap_pad_code;
            if (!code) {
                uint32_t fresh = pmask & ~g_cap_prev_pad;
                g_cap_prev_pad = pmask;
                for (int c = 1; c <= SA_PAD_MAX; c++) {
                    if (fresh & (1u << c)) { code = c; break; }
                }
            }
            if (code >= 1 && code <= SA_PAD_MAX) {
                sa_log("overlay: bound %s gamepad -> %s (%d)", ACT_LABELS[g_cap_act], sa_pad_code_name(code), code);
                pad_set_for_act(g_cap_act, code);
                stop_capture();
            }
        }
        return 0;
    }

    static uint32_t pprev;
    static int held_dir, held_ticks;
    int pad_u = (pmask & (1u << 1)) || ly > 18000;
    int pad_d = (pmask & (1u << 2)) || ly < -18000;
    int pad_l = (pmask & (1u << 3)) || lx < -18000;
    int pad_r = (pmask & (1u << 4)) || lx > 18000;
    int cur_dir = pad_u ? 1 : (pad_d ? 2 : (pad_l ? 3 : (pad_r ? 4 : 0)));

    if (g_pad_wait_release) {
        if (pmask == 0 && cur_dir == 0) g_pad_wait_release = 0;
        pprev = pmask; held_dir = 0; held_ticks = 0;
    } else {
        uint32_t pfresh = pmask & ~pprev;
        pprev = pmask;
        if (cur_dir != 0) {
            if (cur_dir != held_dir) { held_dir = cur_dir; held_ticks = 0; }
            else held_ticks++;
            if (held_ticks == 0 || (held_ticks >= 18 && (held_ticks % 4) == 0)) {
                if (cur_dir == 1) g_ev_dy--;
                else if (cur_dir == 2) g_ev_dy++;
                else if (cur_dir == 3) g_ev_dx--;
                else if (cur_dir == 4) g_ev_dx++;
            }
        } else {
            held_dir = 0; held_ticks = 0;
        }
        if (pfresh & (1u << 11)) g_ev_ok = 1;
        if (pfresh & (1u << 12)) g_ev_back = 1;
    }

    if (sa_esc_handle(1)) g_ev_back = 1;

    if (g_mouse_moved) {
        g_mouse_moved = 0;
        int hr = mouse_to_row(g_mouse_x, g_mouse_y, n);
        if (hr != g_hover) { g_hover = hr; if (hr >= 0) g_sel = hr; g_dirty = 1; }
    }
    if (g_ev_click) {
        g_ev_click = 0;
        g_ev_rclick = 0;
        int hr = mouse_to_row(g_click_x, g_click_y, n);
        if (hr >= 0 && rows[hr].kind != SA_OV_RK_MUTED) {
            g_sel = hr; g_auto_mode = 0; g_dirty = 1;
            return apply_row(rows[g_sel].id, 1);
        }
    }
    if (g_ev_rclick) { g_ev_rclick = 0; g_ev_back = 1; }

    /* Any interaction clears the auto-paused subtitle once the user is in the menu */
    if ((g_ev_dy || g_ev_dx || g_ev_ok || g_ev_back) && g_auto_mode) {
        g_auto_mode = 0; g_dirty = 1;
    }
    if (g_ev_dy) {
        g_sel = ((g_sel + g_ev_dy) % n + n) % n;
        g_ev_dy = 0; g_hover = -1; g_dirty = 1;
    }
    if (g_ev_dx) {
        int dir = g_ev_dx > 0 ? 1 : -1;
        g_ev_dx = 0;
        if (rows[g_sel].kind == SA_OV_RK_CYCLE) return apply_row(rows[g_sel].id, dir);
    }
    if (g_ev_ok) {
        g_ev_ok = 0;
        if (rows[g_sel].kind != SA_OV_RK_MUTED) return apply_row(rows[g_sel].id, 1);
    }
    if (g_ev_back) {
        g_ev_back = 0;
        if (g_page == PAGE_PAUSE) return 1;
        if (g_page == PAGE_CONFIRM_RESTART) return cancel_confirm();
        goto_page(PAGE_PAUSE);
    }
    return 0;
}

static const char *OV_VS =
    "#version 330 core\n"
    "layout(location=0) in vec2 aPos; layout(location=1) in vec2 aUV;\n"
    "out vec2 vUV;\n"
    "void main(){ vUV = aUV; gl_Position = vec4(aPos, 0.0, 1.0); }\n";
static const char *OV_PS =
    "#version 330 core\n"
    "in vec2 vUV; uniform sampler2D uTex; out vec4 o;\n"
    "void main(){ o = texture(uTex, vUV); }\n";

static GLuint compile_sh(GLenum t, const char *src) {
    GLuint s = glCreateShader(t);
    glShaderSource(s, 1, &src, NULL);
    glCompileShader(s);
    GLint ok = 0; glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) { char log[1024]; glGetShaderInfoLog(s, sizeof log, NULL, log); sa_log("overlay GLSL: %s", log); }
    return s;
}

void sa_overlay_render(int ww, int wh, int tate, int tdir) {
    if (!g_active || ww <= 0 || wh <= 0) return;
    if (!g_rgba) g_rgba = calloc((size_t)OV_W * OV_H * 4, 1);
    if (!g_rgba) return;

    if (!g_tex) {
        glGenTextures(1, &g_tex);
        glBindTexture(GL_TEXTURE_2D, g_tex);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, OV_W, OV_H, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
        glGenVertexArrays(1, &g_vao);
        glGenBuffers(1, &g_vbo);
        GLuint vs = compile_sh(GL_VERTEX_SHADER, OV_VS);
        GLuint ps = compile_sh(GL_FRAGMENT_SHADER, OV_PS);
        g_prog = glCreateProgram();
        glAttachShader(g_prog, vs); glAttachShader(g_prog, ps);
        glBindAttribLocation(g_prog, 0, "aPos");
        glBindAttribLocation(g_prog, 1, "aUV");
        glLinkProgram(g_prog);
        GLint linked = 0; glGetProgramiv(g_prog, GL_LINK_STATUS, &linked);
        if (!linked) { char log[1024]; glGetProgramInfoLog(g_prog, sizeof log, NULL, log); sa_log("overlay link: %s", log); }
        g_u_tex = glGetUniformLocation(g_prog, "uTex");
        glDeleteShader(vs); glDeleteShader(ps);
        g_dirty = 1;
    }

    if (g_dirty) {
        g_dirty = 0;
        ov_row rows[MAX_ROWS];
        const char *labels[MAX_ROWS], *values[MAX_ROWS];
        int kinds[MAX_ROWS];
        char title[64], sub[128], footer[128];
        int n = build_rows(rows, title, sizeof title, sub, sizeof sub, footer, sizeof footer);
        for (int i = 0; i < n; i++) {
            labels[i] = rows[i].label;
            values[i] = rows[i].value;
            kinds[i] = rows[i].kind;
        }
        sa_mac_draw_overlay_rgba(OV_W, OV_H, g_rgba, title, sub, labels, values, kinds, n,
                                 g_sel, g_hover, g_capturing, footer);
        glBindTexture(GL_TEXTURE_2D, g_tex);
        glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
        glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, OV_W, OV_H, GL_RGBA, GL_UNSIGNED_BYTE, g_rgba);
    }

    float s, W, H;
    card_geom(ww, wh, tate, &s, &W, &H);
    float hw = 0.5f * W * s, hh = 0.5f * H * s;

    const float corners[4][4] = {
        { -hw, -hh, 0.0f, 1.0f },
        {  hw, -hh, 1.0f, 1.0f },
        { -hw,  hh, 0.0f, 0.0f },
        {  hw,  hh, 1.0f, 0.0f },
    };
    float verts[16];
    for (int i = 0; i < 4; i++) {
        float dx = corners[i][0], dy = corners[i][1];
        float sx = !tate ? (ww * 0.5f + dx) : (tdir == 2 ? (ww * 0.5f + dy) : (ww * 0.5f - dy));
        float sy = !tate ? (wh * 0.5f + dy) : (tdir == 2 ? (wh * 0.5f - dx) : (wh * 0.5f + dx));
        verts[4 * i + 0] = (sx / (float)ww) * 2.0f - 1.0f;
        verts[4 * i + 1] = (sy / (float)wh) * 2.0f - 1.0f;
        verts[4 * i + 2] = corners[i][2];
        verts[4 * i + 3] = corners[i][3];
    }

    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0);
    glViewport(0, 0, ww, wh);
    glDisable(GL_SCISSOR_TEST);
    glDisable(GL_DEPTH_TEST);
    glDisable(GL_STENCIL_TEST);
    glDisable(GL_CULL_FACE);
    glEnable(GL_BLEND);
    glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
    glBlendEquation(GL_FUNC_ADD);
    glUseProgram(g_prog);
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, g_tex);
    glUniform1i(g_u_tex, 0);
    glBindVertexArray(g_vao);
    glBindBuffer(GL_ARRAY_BUFFER, g_vbo);
    glBufferData(GL_ARRAY_BUFFER, sizeof verts, verts, GL_STREAM_DRAW);
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 16, (void *)0);
    glEnableVertexAttribArray(1);
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, 16, (void *)8);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    glDisable(GL_BLEND);
    glUseProgram(0);
}
#endif
