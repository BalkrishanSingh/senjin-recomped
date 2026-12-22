/* sa_main.c - Senjin Aleste, native port (static recompilation): host entry point.
 * Usage: senjin_aleste [game_dir] [-v|-vv]   (folder containing senxin_aleste_apm3.exe and windata/) */
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <signal.h>
#include <limits.h>
#ifdef __APPLE__
#include <mach-o/dyld.h>
#endif
#include "sa_host.h"
#include "version.h"

void k32_register(void); void ole_register(void); void user32_register(void); void misc_register(void); void d3d9_register(void); void bcrypt_register(void); void dinput_register(void); void gdi_register(void);
void imports_report(void);
extern void call_ind(uint32_t);
static int g_argc;
static char **g_argv;
static char g_exe_abs[PATH_MAX];
static void on_usr1(int s) { (void)s; imports_report(); }
static void on_term(int s) { (void)s; _exit(130); }

void sa_restart_now(void) {
    sa_log("restarting game cleanly by user request");
    char path[PATH_MAX];
    int use_path = 0;
#ifdef __APPLE__
    char real[PATH_MAX];
    uint32_t sz = (uint32_t)sizeof path;
    if (_NSGetExecutablePath(path, &sz) == 0 && realpath(path, real)) {
        int k = snprintf(path, sizeof path, "%s", real);
        if (k <= 0 || (size_t)k >= sizeof path) return;
    } else if (g_exe_abs[0]) {
        int k = snprintf(path, sizeof path, "%s", g_exe_abs);
        if (k <= 0 || (size_t)k >= sizeof path) return;
    } else {
        return;
    }
#else
    if (g_exe_abs[0]) {
        int k = snprintf(path, sizeof path, "%s", g_exe_abs);
        if (k <= 0 || (size_t)k >= sizeof path) return;
    } else if (g_argv && g_argv[0]) {
        int k = snprintf(path, sizeof path, "%s", g_argv[0]);
        if (k <= 0 || (size_t)k >= sizeof path) return;
        use_path = 1;
    } else return;
#endif
    if (g_argc > 0 && g_argv) {
        char **av = calloc((size_t)g_argc + 1, sizeof(char *));
        if (av) {
            av[0] = path;
            for (int i = 1; i < g_argc; i++) av[i] = g_argv[i];
            av[g_argc] = NULL;
            sa_audio_shutdown();
            fflush(NULL);
            sa_log_close();
            if (use_path) execvp(path, av);
            else execv(path, av);
            free(av);
        }
    }
    fprintf(stderr, "FATAL: restart execv(%s) failed\n", path);
}

int main(int argc, char **argv) {
    g_argc = argc;
    g_argv = argv;
    if (argv && argv[0]) {
        if (!realpath(argv[0], g_exe_abs)) g_exe_abs[0] = 0;
    }
    const char *dir = NULL;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-v")) sa_verbose = 1;
        else if (!strcmp(argv[i], "-vv")) sa_verbose = 2;
        else if (!strncmp(argv[i], "-psn_", 5)) continue; /* Finder launch token */
        else dir = argv[i];
    }
    sa_paths_init(dir);
    sa_log("Senjin Aleste native - version %s", SALE_VERSION_FULL);
    sa_log("paths: game=\"%s\" data=\"%s\" cache=\"%s\" ffmpeg=\"%s\"", sa_game_dir, sa_data_dir, sa_cache_dir, sa_ffmpeg_bin);
    if (chdir(sa_game_dir)) sa_fatal("game folder not found: %s", sa_game_dir);
    { void config_sync(void); config_sync(); }
    sa_ux_load();
    mem_init();
    k32_register(); ole_register(); user32_register(); misc_register(); d3d9_register(); bcrypt_register(); dinput_register(); gdi_register();
    uint32_t entry = pe_load("senxin_aleste_apm3.exe");
    thread_setup_current(0);
    wr32(cpu.fs_base + 0x24, 1000);
    atexit(imports_report); signal(SIGUSR1, on_usr1); signal(SIGINT, on_term); signal(SIGTERM, on_term);
    push32(0xFFFFFFF0u);           /* return from the entry point: end */
    call_ind(entry);
    sa_log("entry point finished, eax=%u", cpu.eax);
    return (int)cpu.eax;
}
