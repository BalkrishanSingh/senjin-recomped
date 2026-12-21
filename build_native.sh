#!/bin/sh
# Senjin Aleste: builds the native port (Linux / macOS 64-bit) from the generated C (recomp/gen). Usage: sh build_native.sh [output_dir]
# (normally called by ./build.sh, which first generates the C from your exe)
# The generated C (recomp/gen) is compiled once (cached .o files); the native layer is rebuilt every time.
P="$(cd "$(dirname "$0")" && pwd)"; KIT="${KIT:-$P/kit}"; OUT="${1:-$P/out}"; B="$P/recomp/build"
mkdir -p "$B" "$OUT"
python3 "$KIT/version/gen_version.py" --dir "$P" --out "$B" >/dev/null || exit 1
OS="$(uname -s)"
if [ "$OS" = "Darwin" ]; then
  CC="clang"
  NCPU="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
  SDL_INC="-I$(sdl2-config --prefix)/include"
  MINOS="-mmacosx-version-min=14.0"
  CF="-O1 -w -fno-strict-aliasing -DGL_SILENCE_DEPRECATION $MINOS $SDL_INC $(sdl2-config --cflags) $(pkg-config --cflags freetype2 fontconfig) -I$P/recomp/gen -I$KIT/recomp_x86 -I$P/native -I$B"
  LIBS="$MINOS -lm -lpthread $(sdl2-config --libs) $(pkg-config --libs freetype2 fontconfig) -framework OpenGL -framework Cocoa"
  find "$P/recomp/gen" -maxdepth 1 -name 'rc_*.c' | while IFS= read -r c; do
    o="$B/$(basename "$c" .c).o"
    [ "$o" -nt "$c" ] || printf '%s\0' "$c"
  done | (export CC CF B; xargs -0 -n 1 -P "$NCPU" sh -c 'b="$(basename "$1" .c)"; $CC $CF -c "$1" -o "$B/$b.o"' _) || exit 1
else
  CC="gcc"
  CF="-O1 -w -fno-strict-aliasing $(sdl2-config --cflags) $(pkg-config --cflags freetype2 fontconfig) -I$P/recomp/gen -I$KIT/recomp_x86 -I$P/native -I$B"
  LIBS="-lm -lpthread $(sdl2-config --libs) $(pkg-config --libs freetype2 fontconfig) -lGL"
  for c in "$P"/recomp/gen/rc_*.c; do o="$B/$(basename "$c" .c).o"; [ "$o" -nt "$c" ] || printf '%s\0' "$c"; done | (export CC CF B; xargs -0 -r -P 2 -n 1 sh -c 'b="$(basename "$1" .c)"; $CC $CF -c "$1" -o "$B/$b.o"' _) || exit 1
fi
$CC $CF -g -c "$KIT/recomp_x86/x86rt.c" -o "$B/x86rt.o" || exit 1
for c in "$P"/native/*.c; do $CC $CF -g -c "$c" -o "$B/n_$(basename "$c" .c).o" || exit 1; done
EXTRA_OBJ=""
if [ "$OS" = "Darwin" ] && [ -f "$P/native/sa_mac.m" ]; then
  clang $CF -fobjc-arc -g -c "$P/native/sa_mac.m" -o "$B/m_sa_mac.o" || exit 1
  EXTRA_OBJ="$B/m_sa_mac.o"
fi
for o in "$B"/rc_*.o; do [ -f "$P/recomp/gen/$(basename "$o" .o).c" ] || rm -f "$o"; done
rm -f "$B/n_sa_mac.o"
if [ -n "$EXTRA_OBJ" ]; then
  $CC -o "$OUT/senjin_aleste" "$B"/rc_*.o "$B/x86rt.o" "$B"/n_*.o "$EXTRA_OBJ" $LIBS || exit 1
else
  $CC -o "$OUT/senjin_aleste" "$B"/rc_*.o "$B/x86rt.o" "$B"/n_*.o $LIBS || exit 1
fi
# the native layer must not export names a system library could bind to (#7: GLib's g_free on Wayland)
if [ "$OS" = "Darwin" ]; then
  X="$(nm -gU "$OUT/senjin_aleste" 2>/dev/null | awk '$2 ~ /^[TDSB]$/ {print $3}' | grep -vE '^(_(f_[0-9a-f]+|rc_|sa_|SA_|x86_|call_ind|jmp_ind|cpu|MEM|main|pe_|imp_|k32_|ole_|user32_|misc_|d3d9_|bcrypt_|dinput_|gdi_|sjis_|uni_|sm_to_|xaudio2_|config_sync|mem_init|g_alloc|gh_|g_size|g_heap|g_static|g_wstr|g_str|thread_|imports_|PostQuit|OBJC_)|__mh_execute_header)')"
else
  X="$(nm -D --defined-only "$OUT/senjin_aleste" 2>/dev/null | awk '$2 ~ /^[TDB]$/ && $3 !~ /^(_|(environ|stderr|stdout|stdin|main)(@|$))/ {print $3}')"
fi
[ -z "$X" ] || echo "warning: symbols exported by out/senjin_aleste: $X"
echo "NATIF_OK $OUT/senjin_aleste"
