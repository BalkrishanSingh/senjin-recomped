/* sa_mac.m - native macOS AppKit shell: menu bar, Spaces fullscreen, frame persistence,
 * instant Quit, and CoreGraphics overlay rasterizer. */
#import <Cocoa/Cocoa.h>
#include <SDL2/SDL.h>
#include <SDL2/SDL_syswm.h>
#include "sa_host.h"
#include "version.h"

static NSWindow *g_ns_win;
static int g_fs_state;
static int g_fs_transitioning;
static unsigned g_fs_gen;
static int g_pending_initial_fs;

static NSMenuItem *mi_pause;
static NSMenuItem *mi_fs;
static NSMenuItem *mi_bezel;
static NSMenuItem *mi_tate;
static NSMenuItem *mi_intscale;
static NSMenuItem *mi_crt[4];
static NSMenuItem *mi_tdir[2];
static NSMenuItem *mi_lat[3];
static NSMenuItem *mi_grid[4];
static const int GRID_VALS[4] = { 100, 200, 300, 400 };

/* Forward SDL2's NSApplicationDelegate methods while intercepting Dock/system Quit. */
@interface SAAppDelegateProxy : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) id<NSApplicationDelegate> target;
@end

@implementation SAAppDelegateProxy
- (BOOL)respondsToSelector:(SEL)sel {
    if (sel == @selector(applicationShouldTerminate:)) return YES;
    return [self.target respondsToSelector:sel] || [super respondsToSelector:sel];
}
- (id)forwardingTargetForSelector:(SEL)sel {
    return [self.target respondsToSelector:sel] ? self.target : nil;
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    (void)sender;
    return NSTerminateNow;
}
@end

static SAAppDelegateProxy *g_app_delegate;

@interface SAMacController : NSObject
@end

static SAMacController *g_ctrl;

@implementation SAMacController

- (void)windowWillEnterFS:(NSNotification *)n { (void)n; g_fs_transitioning = 1; }
- (void)windowWillExitFS:(NSNotification *)n  { (void)n; g_fs_transitioning = 1; }

- (void)windowDidEnterFS:(NSNotification *)n {
    (void)n;
    g_fs_gen++;
    g_fs_transitioning = 0;
    g_fs_state = 1;
    sa_video_set_fullscreen(1, 1);
}

- (void)windowDidExitFS:(NSNotification *)n {
    (void)n;
    g_fs_gen++;
    g_fs_transitioning = 0;
    g_fs_state = 0;
    sa_video_set_fullscreen(0, 1);
}

- (void)appDidResignActive:(NSNotification *)n {
    (void)n;
    sa_clear_inputs();
    sa_cursor_set_focus(0);
    sa_focus_lost();
}

- (void)appDidBecomeActive:(NSNotification *)n {
    (void)n;
    int gameKey = sa_mac_is_game_key();
    sa_cursor_set_focus(gameKey);
    if (gameKey) sa_focus_gained();
}

- (void)windowDidMiniaturize:(NSNotification *)n {
    (void)n;
    sa_clear_inputs();
    sa_focus_lost();
}

- (void)windowDidDeminiaturize:(NSNotification *)n {
    (void)n;
    if ([NSApp isActive]) sa_focus_gained();
}

- (void)syncUI {
    int crt = sa_video_get_crt();
    int nobezel = sa_video_get_nobezel();
    int tate = sa_video_get_tate();
    int tdir = sa_video_get_tate_dir();
    int isc = sa_video_get_intscale();
    int grid = sa_video_get_scale();
    int lat = sa_video_get_latency();
    int paused = sa_is_paused();
    int fs = g_ns_win ? (([g_ns_win styleMask] & NSWindowStyleMaskFullScreen) != 0) : g_fs_state;
    g_fs_state = fs;

    if (mi_pause) [mi_pause setTitle:paused ? @"Resume Game (Esc)" : @"Pause / Settings (Esc)"];
    if (mi_fs) [mi_fs setTitle:fs ? @"Exit Full Screen" : @"Enter Full Screen"];
    if (mi_bezel) {
        [mi_bezel setState:(!tate && !nobezel) ? NSControlStateValueOn : NSControlStateValueOff];
        [mi_bezel setEnabled:!tate];
        [mi_bezel setTitle:tate ? @"Show Bezel (off in TATE)" : @"Show Bezel (F8)"];
    }
    if (mi_tate) [mi_tate setState:tate ? NSControlStateValueOn : NSControlStateValueOff];
    if (mi_intscale) [mi_intscale setState:isc ? NSControlStateValueOn : NSControlStateValueOff];
    for (int i = 0; i < 4; i++) if (mi_crt[i]) [mi_crt[i] setState:(crt == i) ? NSControlStateValueOn : NSControlStateValueOff];
    for (int i = 0; i < 2; i++) if (mi_tdir[i]) [mi_tdir[i] setState:(tdir == i + 1) ? NSControlStateValueOn : NSControlStateValueOff];
    for (int i = 0; i < 3; i++) if (mi_lat[i]) [mi_lat[i] setState:(lat == i) ? NSControlStateValueOn : NSControlStateValueOff];
    for (int i = 0; i < 4; i++) if (mi_grid[i]) [mi_grid[i] setState:(grid == GRID_VALS[i]) ? NSControlStateValueOn : NSControlStateValueOff];
}

- (void)showAbout:(id)sender {
    (void)sender;
    NSDictionary *opts = @{
        NSAboutPanelOptionApplicationName: @"Senjin Aleste",
        NSAboutPanelOptionApplicationVersion: [NSString stringWithUTF8String:SALE_VERSION_FULL],
        NSAboutPanelOptionCredits: [[NSAttributedString alloc] initWithString:@"Native macOS arm64 static recompilation\nBuilt locally from your copy via senjin-recomped (MIT)."]
    };
    [NSApp orderFrontStandardAboutPanelWithOptions:opts];
}

- (void)requestQuit:(id)sender    { (void)sender; sa_request_quit(); }
- (void)requestRestart:(id)sender { (void)sender; sa_request_restart(0); }
- (void)togglePause:(id)sender    { (void)sender; sa_request_pause_toggle(); }
- (void)toggleFS:(id)sender       { (void)sender; sa_mac_toggle_fullscreen(); }
- (void)toggleBezel:(id)sender    { (void)sender; sa_video_set_nobezel(!sa_video_get_nobezel()); }
- (void)toggleTate:(id)sender     { (void)sender; sa_video_set_tate(!sa_video_get_tate()); }
- (void)toggleIntScale:(id)sender { (void)sender; sa_video_set_intscale(!sa_video_get_intscale()); }
- (void)pickCRT:(NSMenuItem *)s   { sa_video_set_crt((int)s.tag); }
- (void)pickTateDir:(NSMenuItem *)s { sa_video_set_tate_dir((int)s.tag); }
- (void)pickLatency:(NSMenuItem *)s { sa_video_set_latency((int)s.tag); }
- (void)pickGrid:(NSMenuItem *)s  { sa_video_set_scale((int)s.tag); }
- (void)openDataFolder:(id)sender { (void)sender; sa_mac_open_url_path(sa_data_dir); }
- (void)openLogsFolder:(id)sender { (void)sender; sa_mac_open_url_path(sa_log_dir); }

@end

static NSMenuItem *addItem(NSMenu *m, NSString *title, SEL action, NSString *key, NSEventModifierFlags mods, NSInteger tag) {
    NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];
    it.keyEquivalentModifierMask = mods;
    it.target = action ? g_ctrl : nil;
    it.tag = tag;
    [m addItem:it];
    return it;
}

static void build_menus(void) {
    NSMenu *bar = [[NSMenu alloc] init];

    /* App menu (Settings live inside the unified TATE-aware Esc pause menu) */
    NSMenuItem *appItem = [[NSMenuItem alloc] init];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Senjin Aleste"];
    addItem(appMenu, @"About Senjin Aleste", @selector(showAbout:), @"", 0, 0);
    [appMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *hide = [appMenu addItemWithTitle:@"Hide Senjin Aleste" action:@selector(hide:) keyEquivalent:@"h"];
    hide.target = NSApp;
    NSMenuItem *hideOthers = [appMenu addItemWithTitle:@"Hide Others" action:@selector(hideOtherApplications:) keyEquivalent:@"h"];
    hideOthers.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
    hideOthers.target = NSApp;
    NSMenuItem *showAll = [appMenu addItemWithTitle:@"Show All" action:@selector(unhideAllApplications:) keyEquivalent:@""];
    showAll.target = NSApp;
    [appMenu addItem:[NSMenuItem separatorItem]];
    addItem(appMenu, @"Quit Senjin Aleste", @selector(requestQuit:), @"q", NSEventModifierFlagCommand, 0);
    appItem.submenu = appMenu;
    [bar addItem:appItem];

    /* Game menu */
    NSMenuItem *gameItem = [[NSMenuItem alloc] init];
    NSMenu *gameMenu = [[NSMenu alloc] initWithTitle:@"Game"];
    mi_pause = addItem(gameMenu, @"Pause / Settings (Esc)", @selector(togglePause:), @"", 0, 0);
    addItem(gameMenu, @"Restart Game", @selector(requestRestart:), @"r", NSEventModifierFlagCommand, 0);
    [gameMenu addItem:[NSMenuItem separatorItem]];
    addItem(gameMenu, @"Show Data & Saves in Finder", @selector(openDataFolder:), @"", 0, 0);
    addItem(gameMenu, @"Show Logs in Finder", @selector(openLogsFolder:), @"", 0, 0);
    gameItem.submenu = gameMenu;
    [bar addItem:gameItem];

    /* View menu */
    NSMenuItem *viewItem = [[NSMenuItem alloc] init];
    NSMenu *viewMenu = [[NSMenu alloc] initWithTitle:@"View"];
    mi_fs = addItem(viewMenu, @"Enter Full Screen", @selector(toggleFS:), @"f",
                    NSEventModifierFlagCommand | NSEventModifierFlagControl, 0);
    [viewMenu addItem:[NSMenuItem separatorItem]];
    mi_bezel = addItem(viewMenu, @"Show Bezel (F8)", @selector(toggleBezel:), @"", 0, 0);

    NSMenuItem *crtParent = [[NSMenuItem alloc] initWithTitle:@"CRT Filter (F9)" action:nil keyEquivalent:@""];
    NSMenu *crtMenu = [[NSMenu alloc] initWithTitle:@"CRT Filter"];
    NSArray<NSString *> *cn = @[@"Off", @"Soft", @"Medium", @"Strong"];
    for (int i = 0; i < 4; i++) mi_crt[i] = addItem(crtMenu, cn[i], @selector(pickCRT:), @"", 0, i);
    crtParent.submenu = crtMenu;
    [viewMenu addItem:crtParent];

    mi_tate = addItem(viewMenu, @"TATE Mode — 90° Rotate (F7)", @selector(toggleTate:), @"", 0, 0);
    NSMenuItem *tdParent = [[NSMenuItem alloc] initWithTitle:@"TATE Direction" action:nil keyEquivalent:@""];
    NSMenu *tdMenu = [[NSMenu alloc] initWithTitle:@"TATE Direction"];
    mi_tdir[0] = addItem(tdMenu, @"Clockwise Monitor", @selector(pickTateDir:), @"", 0, 1);
    mi_tdir[1] = addItem(tdMenu, @"Counter-Clockwise Monitor", @selector(pickTateDir:), @"", 0, 2);
    tdParent.submenu = tdMenu;
    [viewMenu addItem:tdParent];

    [viewMenu addItem:[NSMenuItem separatorItem]];
    mi_intscale = addItem(viewMenu, @"Integer Pixel Scale", @selector(toggleIntScale:), @"", 0, 0);

    NSMenuItem *gParent = [[NSMenuItem alloc] initWithTitle:@"Display Scale Grid" action:nil keyEquivalent:@""];
    NSMenu *gMenu = [[NSMenu alloc] initWithTitle:@"Display Scale Grid"];
    for (int i = 0; i < 4; i++) mi_grid[i] = addItem(gMenu, [NSString stringWithFormat:@"%d%%", GRID_VALS[i]], @selector(pickGrid:), @"", 0, GRID_VALS[i]);
    gParent.submenu = gMenu;
    [viewMenu addItem:gParent];

    NSMenuItem *lParent = [[NSMenuItem alloc] initWithTitle:@"Input Latency" action:nil keyEquivalent:@""];
    NSMenu *lMenu = [[NSMenu alloc] initWithTitle:@"Input Latency"];
    NSArray<NSString *> *ln = @[@"Driver (2-3f lag)", @"Balanced (1f lag)", @"Lowest (0f, +GPU)"];
    for (int i = 0; i < 3; i++) mi_lat[i] = addItem(lMenu, ln[i], @selector(pickLatency:), @"", 0, i);
    lParent.submenu = lMenu;
    [viewMenu addItem:lParent];

    viewItem.submenu = viewMenu;
    [bar addItem:viewItem];

    /* Window menu */
    NSMenuItem *winItem = [[NSMenuItem alloc] init];
    NSMenu *winMenu = [[NSMenu alloc] initWithTitle:@"Window"];
    [winMenu addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [winMenu addItemWithTitle:@"Zoom" action:@selector(performZoom:) keyEquivalent:@""];
    [winMenu addItemWithTitle:@"Close Window" action:@selector(performClose:) keyEquivalent:@"w"];
    [winMenu addItem:[NSMenuItem separatorItem]];
    [winMenu addItemWithTitle:@"Bring All to Front" action:@selector(arrangeInFront:) keyEquivalent:@""];
    winItem.submenu = winMenu;
    [bar addItem:winItem];

    [NSApp setMainMenu:bar];
    [NSApp setWindowsMenu:winMenu];
}

void sa_mac_setup(SDL_Window *win) {
    @autoreleasepool {
        SDL_SysWMinfo wm;
        SDL_VERSION(&wm.version);
        if (!SDL_GetWindowWMInfo(win, &wm) || wm.subsystem != SDL_SYSWM_COCOA) {
            sa_log("mac: unable to acquire NSWindow");
            return;
        }
        g_ns_win = wm.info.cocoa.window;
        if (!g_ctrl) g_ctrl = [[SAMacController alloc] init];

        if (!g_app_delegate) {
            g_app_delegate = [[SAAppDelegateProxy alloc] init];
            g_app_delegate.target = [NSApp delegate];
            [NSApp setDelegate:g_app_delegate];
        }

        [g_ns_win setCollectionBehavior:([g_ns_win collectionBehavior] | NSWindowCollectionBehaviorFullScreenPrimary)];
        [g_ns_win setFrameAutosaveName:@"SenjinAlesteMainWindow"];

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:g_ctrl selector:@selector(windowWillEnterFS:) name:NSWindowWillEnterFullScreenNotification object:g_ns_win];
        [nc addObserver:g_ctrl selector:@selector(windowWillExitFS:) name:NSWindowWillExitFullScreenNotification object:g_ns_win];
        [nc addObserver:g_ctrl selector:@selector(windowDidEnterFS:) name:NSWindowDidEnterFullScreenNotification object:g_ns_win];
        [nc addObserver:g_ctrl selector:@selector(windowDidExitFS:) name:NSWindowDidExitFullScreenNotification object:g_ns_win];
        [nc addObserver:g_ctrl selector:@selector(windowDidMiniaturize:) name:NSWindowDidMiniaturizeNotification object:g_ns_win];
        [nc addObserver:g_ctrl selector:@selector(windowDidDeminiaturize:) name:NSWindowDidDeminiaturizeNotification object:g_ns_win];
        [nc addObserver:g_ctrl selector:@selector(appDidResignActive:) name:NSApplicationDidResignActiveNotification object:NSApp];
        [nc addObserver:g_ctrl selector:@selector(appDidBecomeActive:) name:NSApplicationDidBecomeActiveNotification object:NSApp];

        build_menus();
        g_pending_initial_fs = sa_ini_get_int("config", "FULLSCREEN", 0) != 0;
        [g_ctrl syncUI];
    }
}

void sa_mac_on_window_shown(void) {
    @autoreleasepool {
        if (g_pending_initial_fs && g_ns_win) {
            g_pending_initial_fs = 0;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (g_ns_win && !(([g_ns_win styleMask] & NSWindowStyleMaskFullScreen) != 0))
                    sa_mac_toggle_fullscreen();
            });
        }
    }
}

int sa_mac_is_fullscreen(void) {
    if (!g_ns_win) return g_fs_state;
    return ([g_ns_win styleMask] & NSWindowStyleMaskFullScreen) != 0;
}

int sa_mac_is_game_key(void) {
    return g_ns_win && [g_ns_win isKeyWindow];
}

void sa_mac_toggle_fullscreen(void) {
    @autoreleasepool {
        if (!g_ns_win || g_fs_transitioning) return;
        g_fs_transitioning = 1;
        unsigned gen = ++g_fs_gen;
        [g_ns_win toggleFullScreen:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (g_fs_gen == gen) g_fs_transitioning = 0;
        });
    }
}

void sa_mac_update_menu(void) {
    @autoreleasepool {
        if (g_ctrl) [g_ctrl syncUI];
    }
}

void sa_mac_open_url_path(const char *path) {
    if (!path || !*path) return;
    @autoreleasepool {
        NSString *p = [NSString stringWithUTF8String:path];
        if (!p) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:p]];
        });
    }
}

/* Crisp CoreGraphics/AppKit rasterizer for the TATE-aware in-game overlay.
 * Output buffer is premultiplied sRGB RGBA (top-to-bottom memory layout -> GL UV v=0 is top). */
void sa_mac_draw_overlay_rgba(int w, int h, uint8_t *rgba,
                              const char *title, const char *subtitle,
                              const char *const *labels, const char *const *values,
                              const int *kinds, int count, int sel, int hover,
                              int capturing, const char *footer) {
    if (!rgba || w <= 0 || h <= 0) return;
    @autoreleasepool {
        static CGContextRef cg;
        static uint8_t *cg_buf;
        static int cg_w, cg_h;
        static NSFont *f_title, *f_sub, *f_footer;
        static NSMutableParagraphStyle *ps_right, *ps_center;
        static NSColor *c_bg, *c_border, *c_div, *c_white, *c_sub, *c_sub_cap;
        static NSColor *c_sel, *c_danger_bg, *c_bind_bg, *c_hov;
        static NSColor *c_lbl, *c_danger, *c_muted, *c_val, *c_footer;

        if (!f_title) {
            f_title  = [NSFont systemFontOfSize:48 weight:NSFontWeightBold];
            f_sub    = [NSFont systemFontOfSize:24 weight:NSFontWeightMedium];
            f_footer = [NSFont systemFontOfSize:22 weight:NSFontWeightMedium];
            ps_right = [[NSMutableParagraphStyle alloc] init]; ps_right.alignment = NSTextAlignmentRight;
            ps_center = [[NSMutableParagraphStyle alloc] init]; ps_center.alignment = NSTextAlignmentCenter;
            c_bg        = [NSColor colorWithSRGBRed:0.055 green:0.065 blue:0.090 alpha:0.94];
            c_border    = [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.18];
            c_div       = [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.14];
            c_white     = [NSColor whiteColor];
            c_sub       = [NSColor colorWithSRGBRed:0.66 green:0.70 blue:0.76 alpha:1.0];
            c_sub_cap   = [NSColor colorWithSRGBRed:1.0 green:0.65 blue:0.20 alpha:1.0];
            c_sel       = [NSColor colorWithSRGBRed:0.12 green:0.45 blue:0.98 alpha:0.96];
            c_danger_bg = [NSColor colorWithSRGBRed:0.84 green:0.20 blue:0.20 alpha:0.94];
            c_bind_bg   = [NSColor colorWithSRGBRed:0.92 green:0.48 blue:0.08 alpha:0.96];
            c_hov       = [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.10];
            c_lbl       = [NSColor colorWithSRGBRed:0.93 green:0.94 blue:0.96 alpha:1.0];
            c_danger    = [NSColor colorWithSRGBRed:1.0 green:0.46 blue:0.44 alpha:1.0];
            c_muted     = [NSColor colorWithSRGBRed:0.50 green:0.53 blue:0.58 alpha:1.0];
            c_val       = [NSColor colorWithSRGBRed:0.52 green:0.76 blue:1.0 alpha:1.0];
            c_footer    = [NSColor colorWithSRGBRed:0.64 green:0.68 blue:0.74 alpha:1.0];
        }

        if (!cg || cg_buf != rgba || cg_w != w || cg_h != h) {
            if (cg) CGContextRelease(cg);
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            cg = CGBitmapContextCreate(
                rgba, (size_t)w, (size_t)h, 8, (size_t)w * 4, cs,
                (CGBitmapInfo)kCGImageAlphaPremultipliedLast | (CGBitmapInfo)kCGBitmapByteOrder32Big
            );
            CGColorSpaceRelease(cs);
            if (!cg) return;
            CGContextTranslateCTM(cg, 0, (CGFloat)h);
            CGContextScaleCTM(cg, 1.0, -1.0);
            cg_buf = rgba; cg_w = w; cg_h = h;
        }

        CGContextClearRect(cg, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h));
        NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithCGContext:cg flipped:YES];
        NSGraphicsContext *prev = [NSGraphicsContext currentContext];
        [NSGraphicsContext setCurrentContext:gc];

        NSRect card = NSMakeRect(16, 16, (CGFloat)w - 32, (CGFloat)h - 32);
        NSBezierPath *cp = [NSBezierPath bezierPathWithRoundedRect:card xRadius:36 yRadius:36];
        [c_bg setFill];
        [cp fill];
        [cp setLineWidth:2.5];
        [c_border setStroke];
        [cp stroke];

        NSString *tStr = title ? [NSString stringWithUTF8String:title] : @"";
        [tStr drawInRect:NSMakeRect(60, 48, (CGFloat)w - 120, 60)
          withAttributes:@{ NSFontAttributeName: f_title, NSForegroundColorAttributeName: c_white }];

        NSString *sStr = subtitle ? [NSString stringWithUTF8String:subtitle] : @"";
        [sStr drawInRect:NSMakeRect(62, 108, (CGFloat)w - 124, 36)
          withAttributes:@{ NSFontAttributeName: f_sub, NSForegroundColorAttributeName: capturing ? c_sub_cap : c_sub }];

        [c_div setFill];
        NSRectFillUsingOperation(NSMakeRect(56, 152, (CGFloat)w - 112, 2), NSCompositingOperationSourceOver);

        float start_y_f = 0.0f, row_h_f = 0.0f;
        sa_overlay_row_layout(count, &start_y_f, &row_h_f);
        CGFloat start_y = (CGFloat)start_y_f, row_h = (CGFloat)row_h_f;
        static CGFloat cached_font_sz;
        static NSFont *lblFont, *lblFontSel, *valFont;
        CGFloat font_sz = row_h >= 68.0 ? 29.0 : (row_h >= 58.0 ? 26.0 : 23.0);
        if (!lblFont || cached_font_sz != font_sz) {
            cached_font_sz = font_sz;
            lblFont = [NSFont systemFontOfSize:font_sz weight:NSFontWeightMedium];
            lblFontSel = [NSFont systemFontOfSize:font_sz weight:NSFontWeightSemibold];
            valFont = [NSFont monospacedDigitSystemFontOfSize:(font_sz - 2.0) weight:NSFontWeightMedium];
        }

        for (int i = 0; i < count; i++) {
            CGFloat y = start_y + (CGFloat)i * row_h;
            NSRect rf = NSMakeRect(46, y + 4, (CGFloat)w - 92, row_h - 8);
            int kind = kinds ? kinds[i] : 0;
            BOOL isSel = (i == sel);
            BOOL isHov = (i == hover && !isSel);

            if (isSel || kind == SA_OV_RK_BIND) {
                NSBezierPath *rp = [NSBezierPath bezierPathWithRoundedRect:rf xRadius:16 yRadius:16];
                [(kind == SA_OV_RK_BIND ? c_bind_bg : (kind == SA_OV_RK_DANGER ? c_danger_bg : c_sel)) setFill];
                [rp fill];
            } else if (isHov && kind != SA_OV_RK_MUTED) {
                NSBezierPath *rp = [NSBezierPath bezierPathWithRoundedRect:rf xRadius:16 yRadius:16];
                [c_hov setFill];
                [rp fill];
            }

            NSColor *lCol = (isSel || kind == SA_OV_RK_BIND) ? c_white : (kind == SA_OV_RK_DANGER ? c_danger : (kind == SA_OV_RK_MUTED ? c_muted : c_lbl));
            NSString *lStr = (labels && labels[i]) ? [NSString stringWithUTF8String:labels[i]] : @"";
            NSString *vStr = (values && values[i]) ? [NSString stringWithUTF8String:values[i]] : @"";
            if (kind == SA_OV_RK_CYCLE && vStr.length > 0 && isSel) vStr = [NSString stringWithFormat:@"‹  %@  ›", vStr];

            NSFont *lf = isSel ? lblFontSel : lblFont;
            CGFloat ty = rf.origin.y + (rf.size.height - (font_sz + 6.0)) * 0.5;
            [lStr drawInRect:NSMakeRect(rf.origin.x + 28, ty, rf.size.width * 0.56, font_sz + 10.0)
              withAttributes:@{ NSFontAttributeName: lf, NSForegroundColorAttributeName: lCol }];

            if (vStr.length > 0) {
                NSColor *vCol = (isSel || kind == SA_OV_RK_BIND) ? c_white : (kind == SA_OV_RK_MUTED ? c_muted : c_val);
                CGFloat vy = rf.origin.y + (rf.size.height - (font_sz + 4.0)) * 0.5;
                [vStr drawInRect:NSMakeRect(rf.origin.x + rf.size.width * 0.42, vy, rf.size.width * 0.58 - 28, font_sz + 8.0)
                  withAttributes:@{ NSFontAttributeName: valFont, NSForegroundColorAttributeName: vCol, NSParagraphStyleAttributeName: ps_right }];
            }
        }

        [c_div setFill];
        NSRectFillUsingOperation(NSMakeRect(56, (CGFloat)h - 82, (CGFloat)w - 112, 2), NSCompositingOperationSourceOver);

        NSString *fStr = footer ? [NSString stringWithUTF8String:footer] : @"";
        [fStr drawInRect:NSMakeRect(40, (CGFloat)h - 66, (CGFloat)w - 80, 38)
          withAttributes:@{ NSFontAttributeName: f_footer, NSForegroundColorAttributeName: c_footer, NSParagraphStyleAttributeName: ps_center }];

        [NSGraphicsContext setCurrentContext:prev];
    }
}
