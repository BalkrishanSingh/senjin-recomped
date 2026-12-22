/* sa_paths.c - platform paths (~/Library on macOS), log file rotation, ffmpeg lookup, INI helpers. */
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "sa_host.h"
#ifdef __APPLE__
#include <mach-o/dyld.h>
#endif

char sa_data_dir[1024];
char sa_cache_dir[1024];
char sa_log_dir[1024];
char sa_ffmpeg_bin[1024];
static char g_ini_path[PATH_MAX];
static char g_cfg_path[PATH_MAX];

static FILE *log_fp;
static pthread_mutex_t log_lk = PTHREAD_MUTEX_INITIALIZER;

static int path_join(char *out, size_t n, const char *a, const char *b) {
    int k = snprintf(out, n, "%s/%s", a, b);
    return k > 0 && (size_t)k < n;
}

static void mkdir_p(const char *path) {
    if (!path || !*path) return;
    char tmp[PATH_MAX];
    int k = snprintf(tmp, sizeof tmp, "%s", path);
    if (k <= 0 || (size_t)k >= sizeof tmp) return;
    for (char *p = tmp + 1; *p; p++) {
        if (*p == '/') {
            *p = 0;
            mkdir(tmp, 0755);
            *p = '/';
        }
    }
    mkdir(tmp, 0755);
}

static void ensure_parent(const char *path) {
    if (!path || !*path) return;
    char tmp[PATH_MAX];
    int k = snprintf(tmp, sizeof tmp, "%s", path);
    if (k <= 0 || (size_t)k >= sizeof tmp) return;
    char *sl = strrchr(tmp, '/');
    if (sl && sl != tmp) {
        *sl = 0;
        mkdir_p(tmp);
    }
}

void sa_log_open(void) {
#ifdef __APPLE__
    if (!sa_log_dir[0]) return;
    mkdir_p(sa_log_dir);
    char cur[PATH_MAX], prev[PATH_MAX];
    if (!path_join(cur, sizeof cur, sa_log_dir, "log.txt") ||
        !path_join(prev, sizeof prev, sa_log_dir, "log.prev.txt")) return;
    pthread_mutex_lock(&log_lk);
    if (log_fp) { fclose(log_fp); log_fp = NULL; }
    rename(cur, prev);
    log_fp = fopen(cur, "wb");
    if (log_fp) setvbuf(log_fp, NULL, _IOLBF, 0);
    pthread_mutex_unlock(&log_lk);
#endif
}

void sa_log_close(void) {
    pthread_mutex_lock(&log_lk);
    if (log_fp) {
        fflush(log_fp);
        fclose(log_fp);
        log_fp = NULL;
    }
    pthread_mutex_unlock(&log_lk);
}

void sa_log_write(const char *line, int fatal) {
    pthread_mutex_lock(&log_lk);
    if (fatal) fputs("FATAL: ", stderr);
    fputs(line, stderr);
    fputc('\n', stderr);
    if (log_fp) {
        if (fatal) fputs("FATAL: ", log_fp);
        fputs(line, log_fp);
        fputc('\n', log_fp);
        fflush(log_fp);
    }
    pthread_mutex_unlock(&log_lk);
}

static int file_exists(const char *p) { return access(p, F_OK) == 0; }

#ifdef __APPLE__
static int exe_dir(char *out, size_t n) {
    uint32_t sz = (uint32_t)n;
    if (_NSGetExecutablePath(out, &sz) != 0) return 0;
    char real[PATH_MAX];
    if (realpath(out, real)) {
        int k = snprintf(out, n, "%s", real);
        if (k <= 0 || (size_t)k >= n) return 0;
    }
    char *sl = strrchr(out, '/');
    if (!sl) return 0;
    *sl = 0;
    return 1;
}
#endif

void sa_paths_init(const char *cli_dir) {
    const char *home = getenv("HOME");
    if (!home || !*home) home = "/tmp";

#ifdef __APPLE__
    char bin_dir[PATH_MAX] = "";
    char res_dir[PATH_MAX] = "";
    if (exe_dir(bin_dir, sizeof bin_dir)) {
        char candidate[PATH_MAX];
        if (path_join(candidate, sizeof candidate, bin_dir, "../Resources")) {
            char real[PATH_MAX];
            if (realpath(candidate, real)) snprintf(res_dir, sizeof res_dir, "%s", real);
        }
    }

    if (cli_dir && *cli_dir) {
        snprintf(sa_game_dir, sizeof sa_game_dir, "%s", cli_dir);
    } else if (res_dir[0]) {
        char bundled[PATH_MAX];
        if (path_join(bundled, sizeof bundled, res_dir, "game") && file_exists(bundled))
            snprintf(sa_game_dir, sizeof sa_game_dir, "%s", bundled);
    }
    if (!sa_game_dir[0]) snprintf(sa_game_dir, sizeof sa_game_dir, ".");

    const char *ed = getenv("SA_DATA_DIR");
    if (ed && *ed) snprintf(sa_data_dir, sizeof sa_data_dir, "%s", ed);
    else snprintf(sa_data_dir, sizeof sa_data_dir, "%s/Library/Application Support/Senjin Aleste", home);
    mkdir_p(sa_data_dir);

    const char *ec = getenv("SA_CACHE_DIR");
    if (ec && *ec) snprintf(sa_cache_dir, sizeof sa_cache_dir, "%s", ec);
    else snprintf(sa_cache_dir, sizeof sa_cache_dir, "%s/Library/Caches/Senjin Aleste", home);
    mkdir_p(sa_cache_dir);

    const char *el = getenv("SA_LOG_DIR");
    if (el && *el) snprintf(sa_log_dir, sizeof sa_log_dir, "%s", el);
    else snprintf(sa_log_dir, sizeof sa_log_dir, "%s/Library/Logs/Senjin Aleste", home);
    sa_log_open();

    /* Resolve ffmpeg explicitly: Finder-launched .app bundles do not inherit /opt/homebrew/bin */
    const char *ef = getenv("SA_FFMPEG");
    if (ef && *ef && access(ef, X_OK) == 0) {
        snprintf(sa_ffmpeg_bin, sizeof sa_ffmpeg_bin, "%s", ef);
    } else if (res_dir[0]) {
        char bundled_ff[PATH_MAX];
        if (path_join(bundled_ff, sizeof bundled_ff, res_dir, "bin/ffmpeg") && access(bundled_ff, X_OK) == 0)
            snprintf(sa_ffmpeg_bin, sizeof sa_ffmpeg_bin, "%s", bundled_ff);
    }
    if (!sa_ffmpeg_bin[0] && access("/opt/homebrew/bin/ffmpeg", X_OK) == 0)
        snprintf(sa_ffmpeg_bin, sizeof sa_ffmpeg_bin, "/opt/homebrew/bin/ffmpeg");
    if (!sa_ffmpeg_bin[0] && access("/usr/local/bin/ffmpeg", X_OK) == 0)
        snprintf(sa_ffmpeg_bin, sizeof sa_ffmpeg_bin, "/usr/local/bin/ffmpeg");
    if (!sa_ffmpeg_bin[0])
        snprintf(sa_ffmpeg_bin, sizeof sa_ffmpeg_bin, "ffmpeg");
#else
    snprintf(sa_game_dir, sizeof sa_game_dir, "%s", (cli_dir && *cli_dir) ? cli_dir : ".");
    snprintf(sa_data_dir, sizeof sa_data_dir, "%s", sa_game_dir);
    const char *x = getenv("XDG_CACHE_HOME");
    if (x && *x) snprintf(sa_cache_dir, sizeof sa_cache_dir, "%s/senjin_aleste", x);
    else snprintf(sa_cache_dir, sizeof sa_cache_dir, "%s/.cache/senjin_aleste", home);
    mkdir_p(sa_cache_dir);
    sa_log_dir[0] = 0;
    snprintf(sa_ffmpeg_bin, sizeof sa_ffmpeg_bin, "ffmpeg");
#endif
    path_join(g_ini_path, sizeof g_ini_path, sa_data_dir[0] ? sa_data_dir : ".", "aleste.ini");
    path_join(g_cfg_path, sizeof g_cfg_path, sa_data_dir[0] ? sa_data_dir : ".", "config.txt");
}

const char *sa_ini_path(void) { return g_ini_path[0] ? g_ini_path : "aleste.ini"; }
const char *sa_cfg_path(void) { return g_cfg_path[0] ? g_cfg_path : "config.txt"; }

void sa_read_path(const char *rel, char *out, size_t n) {
    if (!rel || !*rel) { snprintf(out, n, "%s", sa_game_dir); return; }
#ifdef __APPLE__
    char cand[PATH_MAX];
    if (path_join(cand, sizeof cand, sa_data_dir, rel) && file_exists(cand)) {
        snprintf(out, n, "%s", cand);
        return;
    }
    if (!path_join(out, n, sa_game_dir, rel) && n > 0) out[0] = 0;
#else
    snprintf(out, n, "%s", rel);
#endif
}

void sa_write_path(const char *rel, char *out, size_t n) {
#ifdef __APPLE__
    if (!path_join(out, n, sa_data_dir, rel)) {
        if (n > 0) out[0] = 0;
        return;
    }
    ensure_parent(out);
#else
    snprintf(out, n, "%s", rel);
#endif
}

/* ---------- shared INI helpers ---------- */
static pthread_mutex_t ini_lk = PTHREAD_MUTEX_INITIALIZER;

static int is_sec_match(const char *s, size_t line_len, const char *hdr, size_t hl) {
    if (line_len < hl || strncmp(s, hdr, hl) != 0) return 0;
    size_t i = hl;
    while (i < line_len && (s[i] == ' ' || s[i] == '\t')) i++;
    return i == line_len || s[i] == '\r' || s[i] == '\n' || s[i] == ';' || s[i] == '#';
}

/* Match "key = val" or "key=val", returning pointer right after '=' or NULL. */
static const char *match_key_val(const char *s, size_t line_len, const char *key) {
    size_t kl = strlen(key);
    if (line_len < kl || strncmp(s, key, kl) != 0) return NULL;
    size_t i = kl;
    while (i < line_len && (s[i] == ' ' || s[i] == '\t')) i++;
    if (i >= line_len || s[i] != '=') return NULL;
    return s + i + 1;
}

int sa_ini_get_int(const char *sec_name, const char *key, int def) {
    if (!sec_name || !key) return def;
    char hdr[128];
    int hk = snprintf(hdr, sizeof hdr, "[%s]", sec_name);
    if (hk <= 0 || (size_t)hk >= sizeof hdr) return def;
    size_t hl = (size_t)hk;
    int val = def, sec = 0;
    pthread_mutex_lock(&ini_lk);
    FILE *f = fopen(sa_ini_path(), "rb");
    if (f) {
        char l[1024];
        while (fgets(l, sizeof l, f)) {
            size_t len = strlen(l);
            if (len == sizeof l - 1 && l[len - 1] != '\n') {
                int ch;
                while ((ch = fgetc(f)) != EOF && ch != '\n') {}
            }
            const char *s = l;
            size_t slen = len;
            while (slen && (*s == ' ' || *s == '\t')) { s++; slen--; }
            if (slen && *s == '[') {
                sec = is_sec_match(s, slen, hdr, hl);
            } else if (sec) {
                const char *vp = match_key_val(s, slen, key);
                if (vp) val = atoi(vp);
            }
        }
        fclose(f);
    }
    pthread_mutex_unlock(&ini_lk);
    return val;
}

void sa_ini_set_ints(const char *sec_name, const sa_ini_kv *kvs, int count) {
    if (!sec_name || !kvs || count <= 0) return;
    char hdr[128];
    int hk = snprintf(hdr, sizeof hdr, "[%s]", sec_name);
    if (hk <= 0 || (size_t)hk >= sizeof hdr) return;
    size_t hl = (size_t)hk;

    size_t extra = hl + 32;
    for (int i = 0; i < count; i++) extra += strlen(kvs[i].key) + 32;

    pthread_mutex_lock(&ini_lk);
    const char *path = sa_ini_path();
    char *buf = NULL;
    size_t n = 0;
    FILE *f = fopen(path, "rb");
    if (f) {
        if (fseek(f, 0, SEEK_END) != 0) { fclose(f); pthread_mutex_unlock(&ini_lk); return; }
        long sz = ftell(f);
        if (sz < 0) { fclose(f); pthread_mutex_unlock(&ini_lk); return; }
        if (fseek(f, 0, SEEK_SET) != 0) { fclose(f); pthread_mutex_unlock(&ini_lk); return; }
        n = (size_t)sz;
        buf = malloc(n + 1);
        if (!buf) { fclose(f); pthread_mutex_unlock(&ini_lk); return; }
        size_t got = n ? fread(buf, 1, n, f) : 0;
        int err = ferror(f);
        fclose(f);
        if (got != n || err) {
            free(buf);
            sa_log("ini: short/failed read of %s, refusing to overwrite", path);
            pthread_mutex_unlock(&ini_lk);
            return;
        }
        buf[n] = 0;
    }

    int *done = calloc((size_t)count, sizeof(int));
    char *out = malloc(n + extra + 64);
    if (!done || !out) {
        free(done); free(out); free(buf);
        pthread_mutex_unlock(&ini_lk);
        return;
    }

    size_t o = 0;
    int sec = 0, saw_sec = 0;
    const char *p = buf ? buf : "";
    const char *end = p + n;
    while (p < end) {
        const char *e = memchr(p, '\n', (size_t)(end - p));
        size_t len = e ? (size_t)(e - p + 1) : (size_t)(end - p);
        const char *s = p;
        size_t slen = len;
        while (slen && (*s == ' ' || *s == '\t')) { s++; slen--; }
        if (slen && *s == '[') {
            if (sec) {
                for (int i = 0; i < count; i++) {
                    if (!done[i]) { o += (size_t)sprintf(out + o, "%s=%d\r\n", kvs[i].key, kvs[i].val); done[i] = 1; }
                }
            }
            sec = is_sec_match(s, slen, hdr, hl);
            if (sec) saw_sec = 1;
        }
        int matched = 0;
        if (sec) {
            for (int i = 0; i < count; i++) {
                if (match_key_val(s, slen, kvs[i].key)) {
                    if (!done[i]) { o += (size_t)sprintf(out + o, "%s=%d\r\n", kvs[i].key, kvs[i].val); done[i] = 1; }
                    matched = 1;
                    break;
                }
            }
        }
        if (!matched) { memcpy(out + o, p, len); o += len; }
        p += len;
    }
    int any_left = 0;
    for (int i = 0; i < count; i++) if (!done[i]) any_left = 1;
    if (any_left) {
        if (o && out[o - 1] != '\n') { out[o++] = '\r'; out[o++] = '\n'; }
        if (!saw_sec) o += (size_t)sprintf(out + o, "%s\r\n", hdr);
        for (int i = 0; i < count; i++) {
            if (!done[i]) o += (size_t)sprintf(out + o, "%s=%d\r\n", kvs[i].key, kvs[i].val);
        }
    }

    char tmp[PATH_MAX];
    int tk = snprintf(tmp, sizeof tmp, "%s.XXXXXX", path);
    int ok = 0;
    if (tk > 0 && (size_t)tk < sizeof tmp) {
        ensure_parent(path);
        int fd = mkstemp(tmp);
        if (fd >= 0) {
            f = fdopen(fd, "wb");
            if (f) {
                size_t wr = fwrite(out, 1, o, f);
                int ferr = ferror(f);
                int fc = fclose(f);
                if (wr == o && !ferr && fc == 0) ok = (rename(tmp, path) == 0);
            } else {
                close(fd);
            }
            if (!ok) unlink(tmp);
        }
    }
    if (!ok) sa_log("ini: failed writing %s", path);
    free(done);
    free(out);
    free(buf);
    pthread_mutex_unlock(&ini_lk);
}

void sa_ini_set_int(const char *sec_name, const char *key, int val) {
    sa_ini_kv kv = { key, val };
    sa_ini_set_ints(sec_name, &kv, 1);
}
