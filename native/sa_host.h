/* sa_host.h - Senjin Aleste, native port: common services of the host layer
 * (PE loader, game memory, Windows imports rewritten natively). */
#pragma once
#include <stdint.h>
#include <stdio.h>
#include "x86rt.h"

/* ---- layout of the game's 32-bit address space (inside MEM) ---- */
#define G_STACKS     0x02000000u   /* thread stacks: 1 MB each */
#define G_STACK_SIZE 0x00100000u
#define G_MAXTHREADS 64
#define G_TEBS       0x7F000000u   /* one TEB (4 KB) per thread */
#define G_HEAP_LO    0x06000000u   /* game heap (right after the 64 thread stacks) */
#define G_HEAP_HI    0x7E000000u
#define G_STRINGS    0x7E000000u   /* static strings and structures provided by the host */
#define G_MAGIC      0xFFF00000u   /* "magic" import addresses: G_MAGIC + 16 * index */

/* ---- log ---- */
extern int sa_verbose;
void sa_log(const char *fmt, ...);
void sa_fatal(const char *fmt, ...);
void sa_log_write(const char *line, int fatal);

/* ---- paths & INI (sa_paths.c) ---- */
extern char sa_data_dir[1024], sa_cache_dir[1024], sa_log_dir[1024], sa_ffmpeg_bin[1024];
typedef struct { const char *key; int val; } sa_ini_kv;
void sa_paths_init(const char *cli_dir);
void sa_log_open(void);
void sa_log_close(void);
const char *sa_ini_path(void);
const char *sa_cfg_path(void);
void sa_read_path(const char *rel, char *out, size_t n);
void sa_write_path(const char *rel, char *out, size_t n);
int sa_ini_get_int(const char *sec_name, const char *key, int def);
void sa_ini_set_int(const char *sec_name, const char *key, int val);
void sa_ini_set_ints(const char *sec_name, const sa_ini_kv *kvs, int count);

/* ---- macOS / video UX controls ---- */
enum {
    SA_ACT_UP = 0, SA_ACT_DOWN, SA_ACT_LEFT, SA_ACT_RIGHT,
    SA_ACT_START, SA_ACT_SHOT, SA_ACT_POWERUP, SA_ACT_RAPID,
    SA_ACT_BLOW, SA_ACT_PAUSE, SA_ACT_RESET, SA_ACT_N
};
enum {
    SA_OV_RK_NORMAL = 0,
    SA_OV_RK_CYCLE  = 1,
    SA_OV_RK_DANGER = 2,
    SA_OV_RK_MUTED  = 3,
    SA_OV_RK_BIND   = 4,
};
#define SA_PAD_MAX 18
extern const int SA_PADMAP_DEFAULTS[6];
extern int sa_padmap[6];
extern int sa_pad_start;
extern int sa_keybinds[SA_ACT_N][2];
extern volatile int sa_input_capturing;
void sa_config_save_padmap(void);
void sa_keys_load(void);
void sa_keys_save(void);
void sa_keys_reset_defaults(void);
uint32_t sa_pad_poll_pressed_mask(void);
int sa_pad_poll_snapshot(uint32_t *mask, int16_t *lx, int16_t *ly);
void sa_pads_mark_dirty(void);
const char *sa_pad_code_name(int code);
#ifdef __APPLE__
int sa_sdl_btn_to_pad_code(int b);
int sa_joy_btn_to_pad_code(int jb);
#endif
void sa_clear_inputs(void);
void sa_apm_latch_held(void);
int sa_key_is_latched(int sc);
void sa_pause_wait_release(void);
void sa_reset_wait_release(void);
void sa_esc_reset(void);
void sa_esc_sync(void);
int sa_esc_handle(int in_pause);
int sa_video_get_crt(void);
void sa_video_set_crt(int lvl);
int sa_video_get_nobezel(void);
void sa_video_set_nobezel(int on);
int sa_video_get_tate(void);
void sa_video_set_tate(int on);
int sa_video_get_tate_dir(void);
void sa_video_set_tate_dir(int dir);
int sa_video_is_tate_active(void);
int sa_video_get_latency(void);
void sa_video_set_latency(int lat);
int sa_video_get_intscale(void);
void sa_video_set_intscale(int on);
int sa_video_get_scale(void);
void sa_video_set_scale(int pct);
int sa_video_get_fullscreen(void);
void sa_video_set_fullscreen(int on, int from_os);
void sa_video_toggle_fullscreen(void);
void sa_video_redraw(void);
void sa_request_pause_toggle(void);
void sa_request_restart(int force);
void sa_soft_reset_request(void);
void sa_request_quit(void);
void sa_restart_now(void);
void sa_audio_shutdown(void);
int sa_is_paused(void);
void sa_cursor_on_input(void);
void sa_cursor_on_mouse(void);
void sa_cursor_set_focus(int focused);
int sa_ux_get_aime(void);
void sa_ux_load(void);
void sa_poll_host_actions(void);
void sa_focus_lost(void);
void sa_focus_gained(void);
#ifdef __APPLE__
void sa_overlay_render(int ww, int wh, int tate, int tate_dir);
int sa_overlay_handle_pause(void);
void sa_overlay_open(int auto_mode);
void sa_overlay_open_confirm_restart(int resume_on_cancel);
void sa_overlay_close(void);
void sa_overlay_mark_dirty(void);
void sa_overlay_row_layout(int count, float *start_y, float *row_h);
void sa_mac_toggle_fullscreen(void);
void sa_mac_update_menu(void);
int sa_mac_is_fullscreen(void);
int sa_mac_is_game_key(void);
void sa_mac_open_url_path(const char *path);
void sa_mac_draw_overlay_rgba(int w, int h, uint8_t *rgba,
                              const char *title, const char *subtitle,
                              const char *const *labels, const char *const *values,
                              const int *kinds, int count, int sel, int hover,
                              int capturing, const char *footer);
#endif

/* ---- game memory ---- */
void mem_init(void);
uint32_t g_alloc(uint32_t size, int zero);            /* game heap (HeapAlloc & co) */
void gh_free(uint32_t p);
uint32_t g_size(uint32_t p);
void g_heap_stats(unsigned *top, unsigned *fsmall, unsigned *fbig);   /* MB */
uint32_t gh_realloc(uint32_t p, uint32_t size);
uint32_t g_static(uint32_t size);                      /* permanent host area */
uint32_t gh_strdup(const char *s);
uint32_t g_wstrdup(const char *s);                     /* UTF-8 -> UTF-16 in game memory */
uint32_t g_wstrdup_reuse(uint32_t *buf, uint32_t *cap, const char *s);   /* same, reusing *buf when large enough */
const char *g_str(uint32_t p);                         /* game char* -> host pointer */
int g_wstr_to_utf8(uint32_t p, char *out, int n);      /* game wchar_t* -> host UTF-8 */

/* ---- pause (sa_misc.c) ---- */
extern volatile int sa_paused;
uint64_t sa_clock_ns(void);                            /* game clock: monotonic, stands still while paused */
void sa_pause_set(int on);
int sa_pause_button(void);                             /* pause control held (gamepad "Pause" button, P, Pause key) */
int sa_reset_button(void);                             /* reset control held (gamepad "Reset" button, Reset key) */

/* ---- loader ---- */
uint32_t pe_load(const char *path);                    /* returns the entry point */
extern uint32_t pe_image_base, pe_tls_index_addr, pe_tls_start, pe_tls_end;
extern char sa_exe_path[1024], sa_game_dir[1024];

/* ---- threads ---- */
uint32_t thread_setup_current(int idx);                /* TEB + stack for the current thread, returns the top of stack */
int thread_alloc_slot(void);                            /* free slot for a host thread */
//                /* TEB + stack for the current thread, returns the top of stack */

/* ---- imports ---- */
#define ARG(n)   rd32(cpu.esp + 4 + 4 * (n))
#define RET_STD(nargs, v) do { cpu.eax = (uint32_t)(v); cpu.esp += 4 + 4 * (nargs); } while (0)
#define RET_C(v) do { cpu.eax = (uint32_t)(v); cpu.esp += 4; } while (0)
typedef struct { const char *name; void (*fn)(void); } imp_def;
void imports_init(void);
uint32_t imp_magic_for(const char *name);              /* for GetProcAddress */
void imp_register(const imp_def *defs);               /* each import module registers itself */
