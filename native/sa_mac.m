/* sa_mac.m - native macOS AppKit shell: menu bar, Spaces fullscreen, frame persistence,
 * Quit confirmation alert (incl. Dock Quit), and 2-tab Settings window (Cmd+,) with click-to-rebind. */
#import <Cocoa/Cocoa.h>
#include <SDL2/SDL.h>
#include <SDL2/SDL_syswm.h>
#include "sa_host.h"
#include "version.h"

static SDL_Window *g_sdl_win;
static NSWindow *g_ns_win;
static int g_fs_state;
static int g_fs_transitioning;
static unsigned g_fs_gen;
static int g_pending_initial_fs;

enum {
    PAD_TARGET_NONE = -2,
    PAD_TARGET_START = -1,
    MAC_VK_ESC = 53,
    MAC_VK_DELETE = 51,
    MAC_VK_FWD_DELETE = 117,
    MAC_VK_RCMD = 54,
    MAC_VK_LCMD = 55,
    MAC_VK_LSHIFT = 56,
    MAC_VK_CAPSLOCK = 57,
    MAC_VK_LOPT = 58,
    MAC_VK_LCTRL = 59,
    MAC_VK_RSHIFT = 60,
    MAC_VK_ROPT = 61,
    MAC_VK_RCTRL = 62,
};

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

static const char *ACT_LABELS[SA_ACT_N] = {
    "Up", "Down", "Left", "Right",
    "Start", "Shot", "Power-up", "Rapid Shot",
    "Blow", "Pause", "Reset"
};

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

/* macOS virtual keyCode -> SDL_Scancode (physical US ANSI positions) */
static int vk_mac_to_scancode(unsigned short kc) {
    switch (kc) {
    case 0: return SDL_SCANCODE_A; case 1: return SDL_SCANCODE_S; case 2: return SDL_SCANCODE_D;
    case 3: return SDL_SCANCODE_F; case 4: return SDL_SCANCODE_H; case 5: return SDL_SCANCODE_G;
    case 6: return SDL_SCANCODE_Z; case 7: return SDL_SCANCODE_X; case 8: return SDL_SCANCODE_C;
    case 9: return SDL_SCANCODE_V; case 10: return SDL_SCANCODE_NONUSBACKSLASH;
    case 11: return SDL_SCANCODE_B; case 12: return SDL_SCANCODE_Q;
    case 13: return SDL_SCANCODE_W; case 14: return SDL_SCANCODE_E; case 15: return SDL_SCANCODE_R;
    case 16: return SDL_SCANCODE_Y; case 17: return SDL_SCANCODE_T;
    case 18: return SDL_SCANCODE_1; case 19: return SDL_SCANCODE_2; case 20: return SDL_SCANCODE_3;
    case 21: return SDL_SCANCODE_4; case 22: return SDL_SCANCODE_6; case 23: return SDL_SCANCODE_5;
    case 24: return SDL_SCANCODE_EQUALS; case 25: return SDL_SCANCODE_9; case 26: return SDL_SCANCODE_7;
    case 27: return SDL_SCANCODE_MINUS; case 28: return SDL_SCANCODE_8; case 29: return SDL_SCANCODE_0;
    case 30: return SDL_SCANCODE_RIGHTBRACKET; case 31: return SDL_SCANCODE_O; case 32: return SDL_SCANCODE_U;
    case 33: return SDL_SCANCODE_LEFTBRACKET; case 34: return SDL_SCANCODE_I; case 35: return SDL_SCANCODE_P;
    case 36: return SDL_SCANCODE_RETURN; case 37: return SDL_SCANCODE_L; case 38: return SDL_SCANCODE_J;
    case 39: return SDL_SCANCODE_APOSTROPHE; case 40: return SDL_SCANCODE_K; case 41: return SDL_SCANCODE_SEMICOLON;
    case 42: return SDL_SCANCODE_BACKSLASH; case 43: return SDL_SCANCODE_COMMA; case 44: return SDL_SCANCODE_SLASH;
    case 45: return SDL_SCANCODE_N; case 46: return SDL_SCANCODE_M; case 47: return SDL_SCANCODE_PERIOD;
    case 48: return SDL_SCANCODE_TAB; case 49: return SDL_SCANCODE_SPACE; case 50: return SDL_SCANCODE_GRAVE;
    case 56: return SDL_SCANCODE_LSHIFT; case 57: return SDL_SCANCODE_CAPSLOCK;
    case 58: return SDL_SCANCODE_LALT; case 59: return SDL_SCANCODE_LCTRL;
    case 60: return SDL_SCANCODE_RSHIFT; case 61: return SDL_SCANCODE_RALT; case 62: return SDL_SCANCODE_RCTRL;
    case 64: return SDL_SCANCODE_F17;
    case 65: return SDL_SCANCODE_KP_PERIOD; case 67: return SDL_SCANCODE_KP_MULTIPLY;
    case 69: return SDL_SCANCODE_KP_PLUS; case 75: return SDL_SCANCODE_KP_DIVIDE;
    case 76: return SDL_SCANCODE_KP_ENTER; case 78: return SDL_SCANCODE_KP_MINUS;
    case 79: return SDL_SCANCODE_F18; case 80: return SDL_SCANCODE_F19;
    case 82: return SDL_SCANCODE_KP_0; case 83: return SDL_SCANCODE_KP_1; case 84: return SDL_SCANCODE_KP_2;
    case 85: return SDL_SCANCODE_KP_3; case 86: return SDL_SCANCODE_KP_4; case 87: return SDL_SCANCODE_KP_5;
    case 88: return SDL_SCANCODE_KP_6; case 89: return SDL_SCANCODE_KP_7; case 90: return SDL_SCANCODE_F20;
    case 91: return SDL_SCANCODE_KP_8; case 92: return SDL_SCANCODE_KP_9;
    case 96: return SDL_SCANCODE_F5; case 97: return SDL_SCANCODE_F6; case 98: return SDL_SCANCODE_F7;
    case 99: return SDL_SCANCODE_F3; case 100: return SDL_SCANCODE_F8; case 101: return SDL_SCANCODE_F9;
    case 103: return SDL_SCANCODE_F11; case 105: return SDL_SCANCODE_F13; case 106: return SDL_SCANCODE_F16;
    case 107: return SDL_SCANCODE_F14; case 109: return SDL_SCANCODE_F10; case 111: return SDL_SCANCODE_F12;
    case 113: return SDL_SCANCODE_F15; case 114: return SDL_SCANCODE_INSERT; case 115: return SDL_SCANCODE_HOME;
    case 116: return SDL_SCANCODE_PAGEUP; case 118: return SDL_SCANCODE_F4; case 119: return SDL_SCANCODE_END;
    case 120: return SDL_SCANCODE_F2; case 121: return SDL_SCANCODE_PAGEDOWN; case 122: return SDL_SCANCODE_F1;
    case 123: return SDL_SCANCODE_LEFT; case 124: return SDL_SCANCODE_RIGHT;
    case 125: return SDL_SCANCODE_DOWN; case 126: return SDL_SCANCODE_UP;
    default: return 0;
    }
}

static NSString *scancode_label(int sc) {
    if (sc <= 0) return @"—";
    switch (sc) {
    case SDL_SCANCODE_UP: return @"↑ Up";
    case SDL_SCANCODE_DOWN: return @"↓ Down";
    case SDL_SCANCODE_LEFT: return @"← Left";
    case SDL_SCANCODE_RIGHT: return @"→ Right";
    case SDL_SCANCODE_RETURN: return @"↩ Return";
    case SDL_SCANCODE_SPACE: return @"Space";
    case SDL_SCANCODE_LSHIFT: return @"LShift";
    case SDL_SCANCODE_RSHIFT: return @"RShift";
    case SDL_SCANCODE_LCTRL: return @"LCtrl";
    case SDL_SCANCODE_RCTRL: return @"RCtrl";
    case SDL_SCANCODE_LALT: return @"LOpt";
    case SDL_SCANCODE_RALT: return @"ROpt";
    default: {
        const char *nm = SDL_GetScancodeName((SDL_Scancode)sc);
        return (nm && *nm) ? [NSString stringWithUTF8String:nm] : [NSString stringWithFormat:@"Key %d", sc];
    }
    }
}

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
    if (!sa_ux_get_confirm_quit()) return NSTerminateNow;
    int was_paused = sa_is_paused();
    if (!was_paused) sa_pause_set(1);
    sa_cursor_set_focus(0);
    int ok = sa_mac_confirm_quit();
    sa_clear_inputs();
    sa_esc_reset();
    if (ok) return NSTerminateNow;
    if (!was_paused) {
        sa_pause_set(0);
        sa_cursor_set_focus(sa_mac_is_game_key());
    }
    return NSTerminateCancel;
}
@end

static SAAppDelegateProxy *g_app_delegate;

@interface SAMacController : NSObject <NSWindowDelegate>
@property (nonatomic, strong) NSPanel *prefsWin;
@property (nonatomic, strong) NSTabView *tabs;
/* General tab */
@property (nonatomic, strong) NSPopUpButton *crtPop;
@property (nonatomic, strong) NSButton *bezelChk;
@property (nonatomic, strong) NSButton *tateChk;
@property (nonatomic, strong) NSPopUpButton *tateDirPop;
@property (nonatomic, strong) NSButton *intScaleChk;
@property (nonatomic, strong) NSPopUpButton *gridPop;
@property (nonatomic, strong) NSPopUpButton *latPop;
@property (nonatomic, strong) NSButton *fsChk;
@property (nonatomic, strong) NSButton *aimeChk;
@property (nonatomic, strong) NSButton *autoPauseChk;
@property (nonatomic, strong) NSButton *confirmQuitChk;
@property (nonatomic, strong) NSPopUpButton *escPop;
/* Controls tab */
@property (nonatomic, strong) NSMutableArray<NSButton *> *keyBtns1;
@property (nonatomic, strong) NSMutableArray<NSButton *> *keyBtns2;
@property (nonatomic, strong) NSMutableArray<id> *padBtnViews;
@property (nonatomic, strong) NSTextField *bindHint;
/* Capture state */
@property (nonatomic, assign) int capAct;
@property (nonatomic, assign) int capSlot;
@property (nonatomic, strong) id keyMonitor;
@property (nonatomic, strong) NSTimer *padTimer;
@property (nonatomic, assign) int padPrevMask;
@property (nonatomic, assign) BOOL padWaitRelease;
@end

static SAMacController *g_ctrl;

@implementation SAMacController

- (instancetype)init {
    self = [super init];
    if (self) _capAct = -1;
    return self;
}

- (void)windowWillEnterFS:(NSNotification *)n { (void)n; g_fs_transitioning = 1; }
- (void)windowWillExitFS:(NSNotification *)n  { (void)n; g_fs_transitioning = 1; }

- (void)windowDidEnterFS:(NSNotification *)n {
    (void)n;
    g_fs_gen++;
    g_fs_transitioning = 0;
    g_fs_state = 1;
    sa_video_set_fullscreen(1, 1); /* invokes sync_menu -> syncUI */
}

- (void)windowDidExitFS:(NSNotification *)n {
    (void)n;
    g_fs_gen++;
    g_fs_transitioning = 0;
    g_fs_state = 0;
    sa_video_set_fullscreen(0, 1); /* invokes sync_menu -> syncUI */
}

- (void)appDidResignActive:(NSNotification *)n {
    (void)n;
    [self cancelCapture];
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

- (void)windowDidResignKey:(NSNotification *)n {
    if (n.object == self.prefsWin) [self cancelCapture];
}

- (void)windowWillClose:(NSNotification *)n {
    if (n.object == self.prefsWin) {
        [self cancelCapture];
        sa_cursor_set_focus(sa_mac_is_game_key());
    }
}

- (void)cancelCapture {
    if (self.keyMonitor) {
        [NSEvent removeMonitor:self.keyMonitor];
        self.keyMonitor = nil;
    }
    if (self.padTimer) {
        [self.padTimer invalidate];
        self.padTimer = nil;
    }
    if (self.capAct >= 0) sa_log("controls: capture cancelled");
    self.capAct = -1;
    sa_input_capturing = 0;
    if (self.bindHint) {
        self.bindHint.stringValue = @"Click any slot to rebind. Esc cancels · Delete clears.";
        self.bindHint.textColor = [NSColor secondaryLabelColor];
    }
    [self syncBindButtons];
}

- (void)applyBindBtn:(NSButton *)b title:(NSString *)title active:(BOOL)active {
    b.title = title;
    if (active) {
        b.bezelColor = [NSColor controlAccentColor];
        b.contentTintColor = [NSColor whiteColor];
    } else {
        b.bezelColor = nil;
        b.contentTintColor = nil;
    }
}

- (void)syncBindButtons {
    if (!self.keyBtns1) return;
    for (int i = 0; i < SA_ACT_N; i++) {
        BOOL c1 = (self.capAct == i && self.capSlot == 0);
        BOOL c2 = (self.capAct == i && self.capSlot == 1);
        [self applyBindBtn:self.keyBtns1[i] title:(c1 ? @"Press key…" : scancode_label(sa_keybinds[i][0])) active:c1];
        [self applyBindBtn:self.keyBtns2[i] title:(c2 ? @"Press key…" : scancode_label(sa_keybinds[i][1])) active:c2];

        id pv = self.padBtnViews[i];
        if ([pv isKindOfClass:[NSButton class]]) {
            BOOL cp = (self.capAct == i && self.capSlot == 2);
            NSString *t = cp ? @"Press button…" : [NSString stringWithUTF8String:sa_pad_code_name(pad_get_for_act(i))];
            [self applyBindBtn:(NSButton *)pv title:t active:cp];
        }
    }
}

- (void)syncGridPopup:(int)grid {
    if (!self.gridPop) return;
    while (self.gridPop.numberOfItems > 4) [self.gridPop removeItemAtIndex:4];
    int gi = -1;
    for (int i = 0; i < 4; i++) if (GRID_VALS[i] == grid) { gi = i; break; }
    if (gi < 0) {
        [self.gridPop addItemWithTitle:[NSString stringWithFormat:@"%d%% (custom)", grid]];
        gi = 4;
    }
    [self.gridPop selectItemAtIndex:gi];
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

    if (mi_pause) [mi_pause setTitle:paused ? @"Resume Game (P)" : @"Pause Game (P)"];
    if (mi_fs) [mi_fs setTitle:fs ? @"Exit Full Screen" : @"Enter Full Screen"];
    if (mi_bezel) [mi_bezel setState:nobezel ? NSControlStateValueOff : NSControlStateValueOn];
    if (mi_tate) [mi_tate setState:tate ? NSControlStateValueOn : NSControlStateValueOff];
    if (mi_intscale) [mi_intscale setState:isc ? NSControlStateValueOn : NSControlStateValueOff];
    for (int i = 0; i < 4; i++) if (mi_crt[i]) [mi_crt[i] setState:(crt == i) ? NSControlStateValueOn : NSControlStateValueOff];
    for (int i = 0; i < 2; i++) if (mi_tdir[i]) [mi_tdir[i] setState:(tdir == i + 1) ? NSControlStateValueOn : NSControlStateValueOff];
    for (int i = 0; i < 3; i++) if (mi_lat[i]) [mi_lat[i] setState:(lat == i) ? NSControlStateValueOn : NSControlStateValueOff];
    for (int i = 0; i < 4; i++) if (mi_grid[i]) [mi_grid[i] setState:(grid == GRID_VALS[i]) ? NSControlStateValueOn : NSControlStateValueOff];

    if (self.prefsWin) {
        [self.crtPop selectItemAtIndex:crt];
        [self.bezelChk setState:nobezel ? NSControlStateValueOff : NSControlStateValueOn];
        [self.tateChk setState:tate ? NSControlStateValueOn : NSControlStateValueOff];
        [self.tateDirPop selectItemAtIndex:(tdir == 2) ? 1 : 0];
        [self.intScaleChk setState:isc ? NSControlStateValueOn : NSControlStateValueOff];
        [self syncGridPopup:grid];
        [self.latPop selectItemAtIndex:lat];
        [self.fsChk setState:fs ? NSControlStateValueOn : NSControlStateValueOff];
        [self.aimeChk setState:sa_ux_get_aime() ? NSControlStateValueOff : NSControlStateValueOn];
        [self.autoPauseChk setState:sa_ux_get_auto_pause() ? NSControlStateValueOn : NSControlStateValueOff];
        [self.confirmQuitChk setState:sa_ux_get_confirm_quit() ? NSControlStateValueOn : NSControlStateValueOff];
        [self.escPop selectItemAtIndex:sa_ux_get_esc_mode() ? 1 : 0];
        [self syncBindButtons];
    }
}

/* Click-to-rebind capture */
- (void)capturePadCode:(int)code {
    if (self.capAct < 0 || self.capSlot != 2 || code < 1 || code > 16) return;
    sa_log("controls: bound %s gamepad -> %s (%d)", ACT_LABELS[self.capAct], sa_pad_code_name(code), code);
    pad_set_for_act(self.capAct, code);
    [self cancelCapture];
}

- (void)beginBind:(NSButton *)sender {
    int tag = (int)sender.tag;
    int act = tag / 4;
    int slot = tag % 4;
    if (self.capAct == act && self.capSlot == slot) { [self cancelCapture]; return; }
    [self cancelCapture];
    if (act < 0 || act >= SA_ACT_N) return;

    sa_clear_inputs();
    sa_input_capturing = 1;
    self.capAct = act;
    self.capSlot = slot;
    [self syncBindButtons];

    NSString *aname = [NSString stringWithUTF8String:ACT_LABELS[act]];
    if (slot == 2) {
        self.bindHint.stringValue = [NSString stringWithFormat:@"Press a controller button for %@… (Esc cancels · Delete clears)", aname];
        self.bindHint.textColor = [NSColor controlAccentColor];
        self.padPrevMask = sa_pad_poll_pressed_mask();
        self.padWaitRelease = (self.padPrevMask != 0);
        sa_log("controls: pad capture start for %s (prevMask=0x%x)", ACT_LABELS[act], self.padPrevMask);
        NSTimer *tm = [NSTimer timerWithTimeInterval:0.016 target:self selector:@selector(pollPadCapture:) userInfo:nil repeats:YES];
        [[NSRunLoop mainRunLoop] addTimer:tm forMode:NSRunLoopCommonModes];
        self.padTimer = tm;
    } else {
        self.bindHint.stringValue = [NSString stringWithFormat:@"Press a key for %@ (slot %d)… (Esc cancels · Delete clears)", aname, slot + 1];
        self.bindHint.textColor = [NSColor controlAccentColor];
    }

    __weak typeof(self) weakSelf = self;
    NSEventMask mouseMask = NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown;
    NSEventMask mask = mouseMask | ((slot == 2) ? NSEventMaskKeyDown : (NSEventMaskKeyDown | NSEventMaskFlagsChanged));
    self.keyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:mask handler:^NSEvent *(NSEvent *ev) {
        SAMacController *s = weakSelf;
        if (!s || s.capAct < 0) return ev;

        if (ev.type == NSEventTypeLeftMouseDown || ev.type == NSEventTypeRightMouseDown) {
            if (ev.window != s.prefsWin) [s cancelCapture];
            return ev;
        }
        if (ev.window != s.prefsWin) {
            [s cancelCapture];
            return ev;
        }

        unsigned short kc = ev.keyCode;
        if (ev.type == NSEventTypeKeyDown) {
            if (ev.modifierFlags & NSEventModifierFlagCommand) {
                [s cancelCapture];
                return ev;
            }
            if (kc == MAC_VK_ESC) { [s cancelCapture]; return nil; }
            if (kc == MAC_VK_DELETE || kc == MAC_VK_FWD_DELETE) {
                if (s.capSlot == 2) pad_set_for_act(s.capAct, 0);
                else { sa_keybinds[s.capAct][s.capSlot] = 0; sa_keys_save(); }
                [s cancelCapture];
                return nil;
            }
            if (s.capSlot == 2) return nil;
            int sc = vk_mac_to_scancode(kc);
            if (sc > 0) {
                sa_keybinds[s.capAct][s.capSlot] = sc;
                sa_keys_save();
                [s cancelCapture];
            } else {
                s.bindHint.stringValue = @"Unsupported key — press another key (Esc cancels · Delete clears).";
                s.bindHint.textColor = [NSColor systemOrangeColor];
            }
            return nil;
        }
        if (ev.type == NSEventTypeFlagsChanged && s.capSlot != 2) {
            if (kc == MAC_VK_LCMD || kc == MAC_VK_RCMD) return ev;
            int sc = vk_mac_to_scancode(kc);
            if (sc > 0) {
                BOOL pressed = NO;
                NSEventModifierFlags f = ev.modifierFlags;
                if (kc == MAC_VK_LSHIFT || kc == MAC_VK_RSHIFT) pressed = (f & NSEventModifierFlagShift) != 0;
                else if (kc == MAC_VK_LCTRL || kc == MAC_VK_RCTRL) pressed = (f & NSEventModifierFlagControl) != 0;
                else if (kc == MAC_VK_LOPT || kc == MAC_VK_ROPT) pressed = (f & NSEventModifierFlagOption) != 0;
                else if (kc == MAC_VK_CAPSLOCK) pressed = (f & NSEventModifierFlagCapsLock) != 0;
                if (pressed) {
                    sa_keybinds[s.capAct][s.capSlot] = sc;
                    sa_keys_save();
                    [s cancelCapture];
                    return nil;
                }
            }
        }
        return ev;
    }];
}

- (void)pollPadCapture:(NSTimer *)t {
    (void)t;
    if (self.capAct < 0 || self.capSlot != 2) { [self cancelCapture]; return; }
    int mask = sa_pad_poll_pressed_mask();
    if (self.padWaitRelease) {
        if (mask == 0) self.padWaitRelease = NO;
        self.padPrevMask = mask;
        return;
    }
    int fresh = mask & ~self.padPrevMask;
    self.padPrevMask = mask;
    if (!fresh) return;
    for (int c = 1; c <= 16; c++) {
        if (fresh & (1 << c)) { [self capturePadCode:c]; return; }
    }
}

/* Menu Actions */
- (void)showAbout:(id)sender {
    (void)sender;
    NSDictionary *opts = @{
        NSAboutPanelOptionApplicationName: @"Senjin Aleste",
        NSAboutPanelOptionApplicationVersion: [NSString stringWithUTF8String:SALE_VERSION_FULL],
        NSAboutPanelOptionCredits: [[NSAttributedString alloc] initWithString:@"Native macOS arm64 static recompilation\nBuilt locally from your copy via senjin-recomped (MIT)."]
    };
    [NSApp orderFrontStandardAboutPanelWithOptions:opts];
}

- (void)requestQuit:(id)sender { (void)sender; [self cancelCapture]; sa_request_quit(0); }
- (void)togglePause:(id)sender { (void)sender; sa_request_pause_toggle(); }
- (void)toggleFS:(id)sender { (void)sender; sa_mac_toggle_fullscreen(); }
- (void)toggleBezel:(id)sender { (void)sender; sa_video_set_nobezel(!sa_video_get_nobezel()); }
- (void)toggleTate:(id)sender { (void)sender; sa_video_set_tate(!sa_video_get_tate()); }
- (void)toggleIntScale:(id)sender { (void)sender; sa_video_set_intscale(!sa_video_get_intscale()); }
- (void)pickCRT:(NSMenuItem *)sender { sa_video_set_crt((int)sender.tag); }
- (void)pickTateDir:(NSMenuItem *)sender { sa_video_set_tate_dir((int)sender.tag); }
- (void)pickLatency:(NSMenuItem *)sender { sa_video_set_latency((int)sender.tag); }
- (void)pickGrid:(NSMenuItem *)sender { sa_video_set_scale((int)sender.tag); }

- (void)openDataFolder:(id)sender {
    (void)sender;
    [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:[NSString stringWithUTF8String:sa_data_dir]]];
}

- (void)openLogsFolder:(id)sender {
    (void)sender;
    [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:[NSString stringWithUTF8String:sa_log_dir]]];
}

/* Settings Window (2 tabs sized directly from NSTabView.contentRect) */
static NSTextField *makeLabel(NSString *text, NSRect frame, BOOL bold) {
    NSTextField *l = [NSTextField labelWithString:text];
    l.frame = frame;
    if (bold) l.font = [NSFont boldSystemFontOfSize:13];
    return l;
}

static NSButton *makeBindBtn(NSRect frame, int tag, id target) {
    NSButton *b = [[NSButton alloc] initWithFrame:frame];
    b.bezelStyle = NSBezelStyleRounded;
    b.font = [NSFont systemFontOfSize:12];
    b.tag = tag;
    b.target = target;
    b.action = @selector(beginBind:);
    return b;
}

- (void)showPrefs:(id)sender {
    (void)sender;
    sa_cursor_set_focus(0);
    if (!self.prefsWin) {
        NSRect frame = NSMakeRect(0, 0, 520, 572);
        NSPanel *w = [[NSPanel alloc] initWithContentRect:frame
                                                styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
        w.title = @"Senjin Aleste Settings";
        w.floatingPanel = YES;
        w.becomesKeyOnlyIfNeeded = NO;
        w.releasedWhenClosed = NO;
        w.delegate = self;
        [w center];

        NSView *cv = w.contentView;
        self.tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(16, 52, 488, 506)];
        NSTabViewItem *genItem = [[NSTabViewItem alloc] initWithIdentifier:@"general"];
        genItem.label = @"General";
        NSTabViewItem *ctlItem = [[NSTabViewItem alloc] initWithIdentifier:@"controls"];
        ctlItem.label = @"Controls";
        [self.tabs addTabViewItem:genItem];
        [self.tabs addTabViewItem:ctlItem];
        [cv addSubview:self.tabs];

        NSRect cr = self.tabs.contentRect;
        CGFloat W = cr.size.width;
        CGFloat H = cr.size.height;

        /* === Tab 1: General === */
        NSView *gv = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, W, H)];
        CGFloat y = H - 30;

        [gv addSubview:makeLabel(@"Video", NSMakeRect(18, y, 200, 20), YES)];
        y -= 30;
        [gv addSubview:makeLabel(@"CRT Filter:", NSMakeRect(18, y, 160, 20), NO)];
        self.crtPop = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(182, y - 3, W - 200, 26) pullsDown:NO];
        [self.crtPop addItemsWithTitles:@[@"Off", @"Soft (Scanlines)", @"Medium (Scanlines + Mask)", @"Strong"]];
        self.crtPop.target = self; self.crtPop.action = @selector(prefsChanged:);
        [gv addSubview:self.crtPop];
        y -= 28;

        self.bezelChk = [NSButton checkboxWithTitle:@"Show arcade bezel artwork (F8)" target:self action:@selector(prefsChanged:)];
        self.bezelChk.frame = NSMakeRect(182, y, W - 196, 20);
        [gv addSubview:self.bezelChk];
        y -= 25;

        self.tateChk = [NSButton checkboxWithTitle:@"TATE mode — 90° rotate (F7)" target:self action:@selector(prefsChanged:)];
        self.tateChk.frame = NSMakeRect(182, y, W - 196, 20);
        [gv addSubview:self.tateChk];
        y -= 30;

        [gv addSubview:makeLabel(@"TATE Direction:", NSMakeRect(18, y, 160, 20), NO)];
        self.tateDirPop = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(182, y - 3, W - 200, 26) pullsDown:NO];
        [self.tateDirPop addItemsWithTitles:@[@"Clockwise monitor", @"Counter-clockwise monitor"]];
        self.tateDirPop.target = self; self.tateDirPop.action = @selector(prefsChanged:);
        [gv addSubview:self.tateDirPop];
        y -= 27;

        self.intScaleChk = [NSButton checkboxWithTitle:@"Integer pixel scaling (sharpest pixels)" target:self action:@selector(prefsChanged:)];
        self.intScaleChk.frame = NSMakeRect(182, y, W - 196, 20);
        [gv addSubview:self.intScaleChk];
        y -= 30;

        [gv addSubview:makeLabel(@"Display Scale Grid:", NSMakeRect(18, y, 160, 20), NO)];
        self.gridPop = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(182, y - 3, W - 200, 26) pullsDown:NO];
        [self.gridPop addItemsWithTitles:@[@"100%", @"200%", @"300% (recommended for CRT)", @"400%"]];
        self.gridPop.target = self; self.gridPop.action = @selector(prefsChanged:);
        [gv addSubview:self.gridPop];
        y -= 30;

        [gv addSubview:makeLabel(@"Input Latency:", NSMakeRect(18, y, 160, 20), NO)];
        self.latPop = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(182, y - 3, W - 200, 26) pullsDown:NO];
        [self.latPop addItemsWithTitles:@[@"Driver default (0)", @"1 frame queued (default)", @"Lowest lag (2, more GPU load)"]];
        self.latPop.target = self; self.latPop.action = @selector(prefsChanged:);
        [gv addSubview:self.latPop];
        y -= 27;

        self.fsChk = [NSButton checkboxWithTitle:@"Full Screen (Ctrl+Cmd+F)" target:self action:@selector(fsChkChanged:)];
        self.fsChk.frame = NSMakeRect(182, y, W - 196, 20);
        [gv addSubview:self.fsChk];
        y -= 34;

        [gv addSubview:makeLabel(@"Game & Behavior", NSMakeRect(18, y, 220, 20), YES)];
        y -= 30;

        self.aimeChk = [NSButton checkboxWithTitle:@"Skip Aime card screens (applies on restart)" target:self action:@selector(prefsChanged:)];
        self.aimeChk.frame = NSMakeRect(18, y, W - 36, 20);
        [gv addSubview:self.aimeChk];
        y -= 25;

        self.autoPauseChk = [NSButton checkboxWithTitle:@"Auto-pause when unfocused (Cmd+Tab / Space switch)" target:self action:@selector(prefsChanged:)];
        self.autoPauseChk.frame = NSMakeRect(18, y, W - 36, 20);
        [gv addSubview:self.autoPauseChk];
        y -= 25;

        self.confirmQuitChk = [NSButton checkboxWithTitle:@"Confirm before quitting (Cmd+Q)" target:self action:@selector(prefsChanged:)];
        self.confirmQuitChk.frame = NSMakeRect(18, y, W - 36, 20);
        [gv addSubview:self.confirmQuitChk];
        y -= 31;

        [gv addSubview:makeLabel(@"Escape Key:", NSMakeRect(18, y, 160, 20), NO)];
        self.escPop = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(182, y - 3, W - 200, 26) pullsDown:NO];
        [self.escPop addItemsWithTitles:@[@"Exit Full Screen / Toggle Pause", @"Quit Game"]];
        self.escPop.target = self; self.escPop.action = @selector(prefsChanged:);
        [gv addSubview:self.escPop];

        genItem.view = gv;

        /* === Tab 2: Controls (click-to-rebind) === */
        NSView *kv = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, W, H)];

        CGFloat cy = H - 28;
        [kv addSubview:makeLabel(@"Action", NSMakeRect(16, cy, 94, 18), YES)];
        [kv addSubview:makeLabel(@"Key 1", NSMakeRect(114, cy, 96, 18), YES)];
        [kv addSubview:makeLabel(@"Key 2", NSMakeRect(216, cy, 96, 18), YES)];
        [kv addSubview:makeLabel(@"Gamepad", NSMakeRect(320, cy, W - 332, 18), YES)];
        cy -= 10;

        self.keyBtns1 = [NSMutableArray array];
        self.keyBtns2 = [NSMutableArray array];
        self.padBtnViews = [NSMutableArray array];

        for (int i = 0; i < SA_ACT_N; i++) {
            cy -= 29;
            [kv addSubview:makeLabel([NSString stringWithUTF8String:ACT_LABELS[i]], NSMakeRect(16, cy + 3, 94, 18), NO)];

            NSButton *b1 = makeBindBtn(NSMakeRect(110, cy - 1, 98, 25), i * 4 + 0, self);
            NSButton *b2 = makeBindBtn(NSMakeRect(212, cy - 1, 98, 25), i * 4 + 1, self);
            [kv addSubview:b1];
            [kv addSubview:b2];
            [self.keyBtns1 addObject:b1];
            [self.keyBtns2 addObject:b2];

            if (pad_target_for_act(i) != PAD_TARGET_NONE) {
                NSButton *bp = makeBindBtn(NSMakeRect(316, cy - 1, W - 330, 25), i * 4 + 2, self);
                [kv addSubview:bp];
                [self.padBtnViews addObject:bp];
            } else {
                NSTextField *fixed = makeLabel(@"D-Pad / Left Stick", NSMakeRect(322, cy + 3, W - 336, 18), NO);
                fixed.textColor = [NSColor secondaryLabelColor];
                fixed.font = [NSFont systemFontOfSize:11];
                [kv addSubview:fixed];
                [self.padBtnViews addObject:[NSNull null]];
            }
        }

        self.bindHint = [NSTextField labelWithString:@"Click any slot to rebind. Esc cancels · Delete clears."];
        self.bindHint.frame = NSMakeRect(16, 62, W - 32, 20);
        self.bindHint.font = [NSFont systemFontOfSize:11];
        self.bindHint.textColor = [NSColor secondaryLabelColor];
        [kv addSubview:self.bindHint];

        NSButton *rst = [NSButton buttonWithTitle:@"Reset All Defaults" target:self action:@selector(resetControls:)];
        rst.frame = NSMakeRect(14, 18, 150, 26);
        [kv addSubview:rst];

        NSTextField *note = [NSTextField wrappingLabelWithString:@"Saved immediately to aleste.ini.\nDefaults: Arrows + WASD, Z/X/C/V + J/K/L/I."];
        note.frame = NSMakeRect(172, 13, W - 188, 32);
        note.font = [NSFont systemFontOfSize:10];
        note.textColor = [NSColor tertiaryLabelColor];
        [kv addSubview:note];

        ctlItem.view = kv;

        /* Shared footer buttons */
        NSButton *btnData = [NSButton buttonWithTitle:@"Open Saves & Config" target:self action:@selector(openDataFolder:)];
        btnData.frame = NSMakeRect(20, 14, 170, 28);
        [cv addSubview:btnData];

        NSButton *btnLogs = [NSButton buttonWithTitle:@"Open Logs" target:self action:@selector(openLogsFolder:)];
        btnLogs.frame = NSMakeRect(198, 14, 110, 28);
        [cv addSubview:btnLogs];

        self.prefsWin = w;
    }
    [self syncUI];
    [self.prefsWin makeKeyAndOrderFront:nil];
}

- (void)prefsChanged:(id)sender {
    if (sender == self.crtPop) sa_video_set_crt((int)self.crtPop.indexOfSelectedItem);
    else if (sender == self.bezelChk) sa_video_set_nobezel(self.bezelChk.state != NSControlStateValueOn);
    else if (sender == self.tateChk) sa_video_set_tate(self.tateChk.state == NSControlStateValueOn);
    else if (sender == self.tateDirPop) sa_video_set_tate_dir(self.tateDirPop.indexOfSelectedItem == 1 ? 2 : 1);
    else if (sender == self.intScaleChk) sa_video_set_intscale(self.intScaleChk.state == NSControlStateValueOn);
    else if (sender == self.gridPop) {
        int gi = (int)self.gridPop.indexOfSelectedItem;
        if (gi >= 0 && gi < 4) sa_video_set_scale(GRID_VALS[gi]);
    }
    else if (sender == self.latPop) sa_video_set_latency((int)self.latPop.indexOfSelectedItem);
    else if (sender == self.aimeChk) sa_ux_set_aime(self.aimeChk.state != NSControlStateValueOn);
    else if (sender == self.autoPauseChk) sa_ux_set_auto_pause(self.autoPauseChk.state == NSControlStateValueOn);
    else if (sender == self.confirmQuitChk) sa_ux_set_confirm_quit(self.confirmQuitChk.state == NSControlStateValueOn);
    else if (sender == self.escPop) sa_ux_set_esc_mode((int)self.escPop.indexOfSelectedItem);
}

- (void)fsChkChanged:(id)sender {
    (void)sender;
    BOOL want = self.fsChk.state == NSControlStateValueOn;
    if ((int)want != sa_mac_is_fullscreen()) sa_mac_toggle_fullscreen();
}

- (void)resetControls:(id)sender {
    (void)sender;
    [self cancelCapture];
    sa_keys_reset_defaults();
    sa_keys_save();
    for (int i = 0; i < 6; i++) sa_padmap[i] = SA_PADMAP_DEFAULTS[i];
    sa_pad_start = 5;
    sa_config_save_padmap();
    [self syncBindButtons];
}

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

    /* App menu */
    NSMenuItem *appItem = [[NSMenuItem alloc] init];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Senjin Aleste"];
    addItem(appMenu, @"About Senjin Aleste", @selector(showAbout:), @"", 0, 0);
    [appMenu addItem:[NSMenuItem separatorItem]];
    addItem(appMenu, @"Settings…", @selector(showPrefs:), @",", NSEventModifierFlagCommand, 0);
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
    mi_pause = addItem(gameMenu, @"Pause Game (P)", @selector(togglePause:), @"", 0, 0);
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
    for (int i = 0; i < 4; i++) {
        NSString *t = [NSString stringWithFormat:@"%d%%", GRID_VALS[i]];
        mi_grid[i] = addItem(gMenu, t, @selector(pickGrid:), @"", 0, GRID_VALS[i]);
    }
    gParent.submenu = gMenu;
    [viewMenu addItem:gParent];

    NSMenuItem *lParent = [[NSMenuItem alloc] initWithTitle:@"Input Latency" action:nil keyEquivalent:@""];
    NSMenu *lMenu = [[NSMenu alloc] initWithTitle:@"Input Latency"];
    NSArray<NSString *> *ln = @[@"Driver Default (0)", @"1 Frame Queued (Default)", @"Lowest Lag (2)"];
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
        g_sdl_win = win;
        SDL_SysWMinfo wm;
        SDL_VERSION(&wm.version);
        if (!SDL_GetWindowWMInfo(win, &wm) || wm.subsystem != SDL_SYSWM_COCOA) {
            sa_log("mac: unable to acquire NSWindow");
            return;
        }
        g_ns_win = wm.info.cocoa.window;
        if (!g_ctrl) g_ctrl = [[SAMacController alloc] init];

        /* Wrap SDL2's NSApplicationDelegate so Dock -> Quit also prompts cleanly */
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

void sa_mac_on_pad_button(int code) {
    @autoreleasepool {
        if (g_ctrl && g_ctrl.capAct >= 0 && g_ctrl.capSlot == 2) {
            [g_ctrl capturePadCode:code];
        }
    }
}

void sa_mac_toggle_fullscreen(void) {
    @autoreleasepool {
        if (!g_ns_win || g_fs_transitioning) return;
        g_fs_transitioning = 1;
        unsigned gen = ++g_fs_gen;
        [g_ns_win toggleFullScreen:nil];
        /* generation-tagged safety clear in case macOS declines/fails fullscreen */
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

int sa_mac_confirm_quit(void) {
    @autoreleasepool {
        NSAlert *a = [[NSAlert alloc] init];
        a.messageText = @"Quit Senjin Aleste?";
        a.informativeText = @"Any unsaved progress in the current run will be lost.";
        [a addButtonWithTitle:@"Cancel"];  /* Default Return button = Cancel (safe) */
        [a addButtonWithTitle:@"Quit"];
        a.alertStyle = NSAlertStyleWarning;
        NSModalResponse r = [a runModal];
        return r == NSAlertSecondButtonReturn;
    }
}
