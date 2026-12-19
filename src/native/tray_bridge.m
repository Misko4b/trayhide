#import "bridge.h"
#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>

static NSString *const kLaunchAgentLabel  = @"com.trayhide.app";
static NSString *const kToggleAutosave    = @"TrayHideToggle";
static NSString *const kSeparatorAutosave = @"TrayHideSeparator";
static NSString *const kTogglePosKey      = @"NSStatusItem Preferred Position TrayHideToggle";
static NSString *const kSeparatorPosKey   = @"NSStatusItem Preferred Position TrayHideSeparator";

static NSString *launch_agent_plist_path(void) {
    return [[NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents"]
        stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.plist", kLaunchAgentLabel]];
}

static NSString *current_executable_path(void) {
    NSString *exe = [[NSBundle mainBundle] executablePath];
    if (exe.length > 0) return exe;
    return [[[NSProcessInfo processInfo] arguments] firstObject] ?: @"/Applications/TrayHide.app/Contents/MacOS/TrayHide";
}

int32_t trayhide_macos_is_launch_at_login_enabled(void) {
    return [[NSFileManager defaultManager] fileExistsAtPath:launch_agent_plist_path()] ? 1 : 0;
}

int32_t trayhide_macos_set_launch_at_login(int32_t enabled) {
    NSString *path = launch_agent_plist_path();
    NSFileManager *fm = [NSFileManager defaultManager];

    if (!enabled) {
        if ([fm fileExistsAtPath:path]) {
            NSError *err = nil;
            [fm removeItemAtPath:path error:&err];
            return err == nil ? 1 : 0;
        }
        return 1;
    }

    NSError *err = nil;
    [fm createDirectoryAtPath:[path stringByDeletingLastPathComponent]
  withIntermediateDirectories:YES
                   attributes:nil
                        error:&err];
    if (err) return 0;

    NSString *installedBin = @"/Applications/TrayHide.app/Contents/MacOS/TrayHide";
    NSString *binPath = [fm isExecutableFileAtPath:installedBin] ? installedBin : current_executable_path();

    NSDictionary *plist = @{
        @"Label": kLaunchAgentLabel,
        @"ProgramArguments": @[binPath],
        @"RunAtLoad": @YES,
        @"KeepAlive": @{ @"SuccessfulExit": @NO },
        @"ProcessType": @"Interactive",
    };

    NSData *data = [NSPropertyListSerialization dataWithPropertyList:plist
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0
                                                               error:&err];
    if (!data || err) return 0;
    return [data writeToFile:path atomically:YES] ? 1 : 0;
}

// Crisp Retina template icon (auto-adapts to Light & Dark macOS menu bars)
static NSImage *make_chevron_icon(BOOL pointLeft) {
    NSImage *img = [NSImage imageWithSize:NSMakeSize(16, 18) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor blackColor] setStroke];
        NSBezierPath *p = [NSBezierPath bezierPath];
        p.lineWidth = 1.75;
        p.lineCapStyle = NSLineCapStyleRound;
        p.lineJoinStyle = NSLineJoinStyleRound;
        if (pointLeft) {
            // ‹ (collapsed: click to reveal hidden icons to the left)
            [p moveToPoint:NSMakePoint(10.5, 13.5)];
            [p lineToPoint:NSMakePoint(5.5, 9.0)];
            [p lineToPoint:NSMakePoint(10.5, 4.5)];
        } else {
            // › (expanded: click to hide icons to the left)
            [p moveToPoint:NSMakePoint(5.5, 13.5)];
            [p lineToPoint:NSMakePoint(10.5, 9.0)];
            [p lineToPoint:NSMakePoint(5.5, 4.5)];
        }
        [p stroke];
        return YES;
    }];
    img.template = YES;
    return img;
}

// Borderless non-activating curtain window positioned right inside the menu bar (layer 26 = above layer-25 icons, below popups).
// Used when Reduce Transparency is active for < 1 ms zero-lag hide/reveal (bypasses macOS 26 ControlCenter's 500 ms shrink throttle).
@interface TrayHideCurtainPanel : NSPanel
@end

@implementation TrayHideCurtainPanel
- (NSRect)constrainFrameRect:(NSRect)frameRect toScreen:(NSScreen *)screen {
    return frameRect;
}
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface TrayHideAppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSStatusItem *toggleItem;
@property (nonatomic, strong) NSStatusItem *separatorItem; // Fallback for translucent menu bars
@property (nonatomic, strong) NSMutableArray<TrayHideCurtainPanel *> *curtainPanels;
@property (nonatomic, strong) NSTimer *curtainSyncTimer;
@property (nonatomic, strong) NSMenu *contextMenu;
@property (nonatomic, strong) NSMenuItem *miToggle;
@property (nonatomic, strong) NSMenuItem *miAutoOff;
@property (nonatomic, strong) NSMenuItem *miAuto5;
@property (nonatomic, strong) NSMenuItem *miAuto10;
@property (nonatomic, strong) NSMenuItem *miAuto30;
@property (nonatomic, strong) NSMenuItem *miStartCollapsed;
@property (nonatomic, strong) NSMenuItem *miLogin;
@property (nonatomic, strong) NSTimer *autohideTimer;

@property (nonatomic, assign) int32_t initialCollapsed;
@property (nonatomic, assign) int32_t initialStartCollapsed;
@property (nonatomic, assign) int32_t initialAutohide;
@property (nonatomic, assign) int32_t initialLogin;
@property (nonatomic, assign) BOOL isCollapsed;
@property (nonatomic, assign) int32_t autohideSeconds;
@end

static TrayHideAppDelegate *g_delegate = nil;

@implementation TrayHideAppDelegate

- (void)buildContextMenu {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"TrayHide"];

    self.miToggle = [[NSMenuItem alloc] initWithTitle:@"Hide Icons" action:@selector(onMenuToggle:) keyEquivalent:@""];
    self.miToggle.target = self;
    [menu addItem:self.miToggle];

    NSMenuItem *miHint = [[NSMenuItem alloc] initWithTitle:@"Hold ⌘ and drag › to choose where hiding starts" action:nil keyEquivalent:@""];
    miHint.enabled = NO;
    [menu addItem:miHint];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *hdrAuto = [[NSMenuItem alloc] initWithTitle:@"Auto-Hide After Expand" action:nil keyEquivalent:@""];
    hdrAuto.enabled = NO;
    [menu addItem:hdrAuto];

    self.miAutoOff = [[NSMenuItem alloc] initWithTitle:@"Manual Only" action:@selector(onAutoOff:) keyEquivalent:@""];
    self.miAutoOff.target = self;
    [menu addItem:self.miAutoOff];

    self.miAuto5 = [[NSMenuItem alloc] initWithTitle:@"After 5 seconds" action:@selector(onAuto5:) keyEquivalent:@""];
    self.miAuto5.target = self;
    [menu addItem:self.miAuto5];

    self.miAuto10 = [[NSMenuItem alloc] initWithTitle:@"After 10 seconds" action:@selector(onAuto10:) keyEquivalent:@""];
    self.miAuto10.target = self;
    [menu addItem:self.miAuto10];

    self.miAuto30 = [[NSMenuItem alloc] initWithTitle:@"After 30 seconds" action:@selector(onAuto30:) keyEquivalent:@""];
    self.miAuto30.target = self;
    [menu addItem:self.miAuto30];

    [menu addItem:[NSMenuItem separatorItem]];

    self.miStartCollapsed = [[NSMenuItem alloc] initWithTitle:@"Start Collapsed on Login" action:@selector(onToggleStartCollapsed:) keyEquivalent:@""];
    self.miStartCollapsed.target = self;
    [menu addItem:self.miStartCollapsed];

    self.miLogin = [[NSMenuItem alloc] initWithTitle:@"Launch at Login" action:@selector(onToggleLogin:) keyEquivalent:@""];
    self.miLogin.target = self;
    [menu addItem:self.miLogin];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *miQuit = [[NSMenuItem alloc] initWithTitle:@"Quit TrayHide" action:@selector(onQuit:) keyEquivalent:@"q"];
    miQuit.target = self;
    [menu addItem:miQuit];

    self.contextMenu = menu;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    self.curtainPanels = [NSMutableArray array];
    [self buildContextMenu];

    NSStatusBar *bar = [NSStatusBar systemStatusBar];

    self.toggleItem = [bar statusItemWithLength:22.0];
    self.toggleItem.autosaveName = kToggleAutosave;
    self.toggleItem.button.image = make_chevron_icon(NO);
    self.toggleItem.button.toolTip = @"TrayHide — Left-click: hide/show icons to the left · ⌘+drag to reposition · Right-click: settings";
    self.toggleItem.button.target = self;
    self.toggleItem.button.action = @selector(onToggleClicked:);
    // Fire immediately on mouse-down for zero-latency click feel (macOS intercepts ⌘+drag at WindowServer level).
    [self.toggleItem.button sendActionOn:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown)];

    NSNotificationCenter *wsnc = [[NSWorkspace sharedWorkspace] notificationCenter];
    [wsnc addObserver:self selector:@selector(onEnvironmentChanged:) name:NSWorkspaceDidLaunchApplicationNotification object:nil];
    [wsnc addObserver:self selector:@selector(onEnvironmentChanged:) name:NSWorkspaceDidTerminateApplicationNotification object:nil];
    [wsnc addObserver:self selector:@selector(onEnvironmentChanged:) name:NSWorkspaceActiveSpaceDidChangeNotification object:nil];
    [wsnc addObserver:self selector:@selector(onEnvironmentChanged:) name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onEnvironmentChanged:)
                                                 name:NSApplicationDidChangeScreenParametersNotification
                                               object:nil];
    if (self.toggleItem.button.window) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onEnvironmentChanged:)
                                                     name:NSWindowDidMoveNotification
                                                   object:self.toggleItem.button.window];
    }
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                        selector:@selector(onEnvironmentChanged:)
                                                            name:@"AppleInterfaceThemeChangedNotification"
                                                          object:nil];

    // Let macOS finish restoring autosaveName position before applying initial collapsed state.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.toggleItem.button.window) {
            [[NSNotificationCenter defaultCenter] removeObserver:self name:NSWindowDidMoveNotification object:self.toggleItem.button.window];
            [[NSNotificationCenter defaultCenter] addObserver:self
                                                     selector:@selector(onEnvironmentChanged:)
                                                         name:NSWindowDidMoveNotification
                                                       object:self.toggleItem.button.window];
        }
        [self applyCollapsed:(self.initialCollapsed != 0)
                    autohide:self.initialAutohide
              startCollapsed:(self.initialStartCollapsed != 0)
                       login:(self.initialLogin != 0)
              armAutohideNow:NO];
    });
}

- (BOOL)useInstantCurtainMode {
    // When Reduce Transparency is enabled, the menu bar is a pixel-uniform solid color ->
    // borderless level-26 curtain is 100% seamless and hides/reveals in < 1 ms on every display!
    return [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceTransparency];
}

- (NSColor *)solidMenuBarColor {
    NSAppearance *app = self.toggleItem.button.effectiveAppearance ?: NSApp.effectiveAppearance;
    NSAppearanceName best = [app bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]];
    if ([best isEqualToString:NSAppearanceNameDarkAqua]) {
        // Exact sRGB color of macOS Dark Mode menu bar with Reduce Transparency (#202020)
        return [NSColor colorWithSRGBRed:(32.0 / 255.0) green:(32.0 / 255.0) blue:(32.0 / 255.0) alpha:1.0];
    }
    return [NSColor colorWithSRGBRed:(246.0 / 255.0) green:(246.0 / 255.0) blue:(246.0 / 255.0) alpha:1.0];
}

// Live distance from the right edge of its display to toggleItem's right edge.
// Always prefers live NSWindow geometry (tracks dynamic right-side icons like AirPods/Focus/Mic immediately!).
- (double)liveToggleRightEdgeDistance {
    NSWindow *togWin = self.toggleItem.button.window;
    if (togWin && togWin.screen && togWin.frame.size.width > 0.0) {
        double dist = (double)(NSMaxX(togWin.screen.frame) - NSMaxX(togWin.frame));
        if (dist >= 0.0) {
            return dist;
        }
    }
    NSNumber *pref = [[NSUserDefaults standardUserDefaults] objectForKey:kTogglePosKey];
    return pref ? pref.doubleValue : 0.0;
}

// Canonical macOS autosaveName sort key for Classic Push fallback mode.
- (double)preferredToggleSortKey {
    NSNumber *pref = [[NSUserDefaults standardUserDefaults] objectForKey:kTogglePosKey];
    if (pref != nil && pref.doubleValue > 0.0) {
        return pref.doubleValue;
    }
    return [self liveToggleRightEdgeDistance];
}

- (CGFloat)barrierWidthForScreens {
    CGFloat maxW = 2000.0;
    for (NSScreen *sc in [NSScreen screens]) {
        if (sc.frame.size.width + 200.0 > maxW) {
            maxW = sc.frame.size.width + 200.0;
        }
    }
    return maxW;
}

- (TrayHideCurtainPanel *)curtainPanelAtIndex:(NSUInteger)idx {
    while (self.curtainPanels.count <= idx) {
        TrayHideCurtainPanel *p = [[TrayHideCurtainPanel alloc]
            initWithContentRect:NSMakeRect(0, 0, 10, 30)
                      styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                        backing:NSBackingStoreBuffered
                          defer:NO];
        p.level = (NSWindowLevel)(CGWindowLevelForKey(kCGStatusWindowLevelKey) + 1);
        p.opaque = YES;
        p.hasShadow = NO;
        p.ignoresMouseEvents = NO;
        p.hidesOnDeactivate = NO;
        p.collectionBehavior = (NSWindowCollectionBehaviorCanJoinAllSpaces |
                                NSWindowCollectionBehaviorStationary |
                                NSWindowCollectionBehaviorIgnoresCycle);
        [self.curtainPanels addObject:p];
    }
    return self.curtainPanels[idx];
}

- (void)hideAllCurtains {
    if (self.curtainSyncTimer) {
        [self.curtainSyncTimer invalidate];
        self.curtainSyncTimer = nil;
    }
    for (TrayHideCurtainPanel *p in self.curtainPanels) {
        [p orderOut:nil];
    }
}

- (void)updateCurtains {
    if (!self.isCollapsed || ![self useInstantCurtainMode]) {
        [self hideAllCurtains];
        return;
    }

    NSArray<NSScreen *> *screens = [NSScreen screens];
    if (screens.count == 0) {
        [self hideAllCurtains];
        return;
    }

    CGFloat primaryH = screens.firstObject.frame.size.height;
    double toggleRightDist = [self liveToggleRightEdgeDistance];
    NSWindow *togWin = self.toggleItem.button.window;
    CGFloat toggleExpectedW = (togWin && togWin.frame.size.width > 12.0) ? togWin.frame.size.width : 38.0;
    NSColor *bgColor = [self solidMenuBarColor];

    // Query onscreen layer-25 menu bar status items (requires ZERO macOS permissions).
    CFArrayRef rawList = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
    NSArray *winList = CFBridgingRelease(rawList);

    typedef struct {
        CGFloat x, y, w, h;
    } ItemRect;
    ItemRect items[128];
    NSUInteger itemCount = 0;

    for (NSDictionary *info in winList) {
        NSNumber *layerNum = info[(id)kCGWindowLayer];
        if (!layerNum || layerNum.intValue != 25) continue;
        NSDictionary *b = info[(id)kCGWindowBounds];
        if (!b) continue;
        CGRect r = CGRectZero;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)b, &r)) continue;
        if (r.size.width < 4.0 || r.size.width > 500.0 || r.size.height < 16.0 || r.size.height > 64.0) continue;
        if (itemCount < 128) {
            items[itemCount++] = (ItemRect){ r.origin.x, r.origin.y, r.size.width, r.size.height };
        }
    }

    NSUInteger panelIdx = 0;

    for (NSScreen *sc in screens) {
        CGFloat scLeft = sc.frame.origin.x;
        CGFloat scRight = NSMaxX(sc.frame);
        CGFloat cgScTop = primaryH - NSMaxY(sc.frame);
        CGFloat expectedToggleRightX = scRight - (CGFloat)toggleRightDist;

        // 1. Find TrayHide's toggle chevron on this display (using live distance + width tie-breaker).
        BOOL foundToggle = NO;
        CGFloat bestScore = 24.0;
        ItemRect toggleRect = {0, 0, 0, 0};

        for (NSUInteger i = 0; i < itemCount; i++) {
            ItemRect it = items[i];
            if (it.x < scLeft - 2.0 || (it.x + it.w) > scRight + 4.0) continue;
            if (fabs(it.y - cgScTop) > 8.0) continue;
            CGFloat posDiff = fabs((it.x + it.w) - expectedToggleRightX);
            CGFloat widthPenalty = fabs(it.w - toggleExpectedW) * 0.5;
            CGFloat score = posDiff + widthPenalty;
            if (posDiff < 24.0 && score < bestScore) {
                bestScore = score;
                toggleRect = it;
                foundToggle = YES;
            }
        }

        if (!foundToggle) {
            // Menu bar is hidden on this display (e.g. fullscreen game/video) -> keep curtain hidden.
            continue;
        }

        // 2. Find bounding span of every status icon strictly to the LEFT of the chevron on this display.
        BOOL foundHidden = NO;
        CGFloat minLeftX = toggleRect.x;

        for (NSUInteger i = 0; i < itemCount; i++) {
            ItemRect it = items[i];
            if (it.x < scLeft - 2.0 || (it.x + it.w) > scRight + 4.0) continue;
            if (fabs(it.y - cgScTop) > 8.0) continue;
            if ((it.x + it.w) <= toggleRect.x + 3.0) {
                if (!foundHidden || it.x < minLeftX) {
                    minLeftX = it.x;
                    foundHidden = YES;
                }
            }
        }

        if (!foundHidden) continue;

        CGFloat curtainLeft = MAX(scLeft, minLeftX - 4.0);
        CGFloat curtainRight = toggleRect.x;
        CGFloat curtainW = curtainRight - curtainLeft;
        if (curtainW < 4.0) continue;

        CGFloat cocoaY = primaryH - (toggleRect.y + toggleRect.h);
        NSRect frame = NSMakeRect(curtainLeft, cocoaY, curtainW, toggleRect.h);

        TrayHideCurtainPanel *p = [self curtainPanelAtIndex:panelIdx++];
        p.backgroundColor = bgColor;
        if (!NSEqualRects(p.frame, frame)) {
            [p setFrame:frame display:NO];
        }
        [p orderFrontRegardless];
    }

    // Hide any unused panels (e.g., fullscreen display or disconnected monitor)
    for (NSUInteger i = panelIdx; i < self.curtainPanels.count; i++) {
        [self.curtainPanels[i] orderOut:nil];
    }

    if (!self.curtainSyncTimer) {
        self.curtainSyncTimer = [NSTimer scheduledTimerWithTimeInterval:1.5
                                                                repeats:YES
                                                                  block:^(NSTimer * _Nonnull timer) {
            [self updateCurtains];
        }];
    }
}

- (void)installHiddenSeparator {
    NSStatusBar *bar = [NSStatusBar systemStatusBar];
    if (self.separatorItem) {
        [bar removeStatusItem:self.separatorItem];
        self.separatorItem = nil;
    }

    // Place invisible barrier strictly inside toggleItem's span (togglePos + 12pt),
    // guaranteeing it always sits immediately LEFT of toggleItem and RIGHT of the next icon.
    double toggleDist = [self preferredToggleSortKey];
    [[NSUserDefaults standardUserDefaults] setDouble:(toggleDist + 12.0) forKey:kSeparatorPosKey];

    NSStatusItem *sep = [bar statusItemWithLength:[self barrierWidthForScreens]];
    sep.autosaveName = kSeparatorAutosave;
    sep.button.image = nil;
    sep.button.toolTip = nil;
    sep.button.enabled = NO;
    self.separatorItem = sep;
}

- (void)removeHiddenSeparator {
    if (self.separatorItem) {
        [[NSStatusBar systemStatusBar] removeStatusItem:self.separatorItem];
        self.separatorItem = nil;
    }
}

- (void)onEnvironmentChanged:(NSNotification *)note {
    if (!self.isCollapsed) return;
    if ([self useInstantCurtainMode]) {
        [self removeHiddenSeparator];
        [self updateCurtains];
    } else {
        [self hideAllCurtains];
        if (!self.separatorItem) {
            [self installHiddenSeparator];
        }
    }
}

- (void)cancelAutohideTimer {
    if (self.autohideTimer) {
        [self.autohideTimer invalidate];
        self.autohideTimer = nil;
    }
}

- (void)scheduleAutohideIfNeeded {
    [self cancelAutohideTimer];
    if (!self.isCollapsed && self.autohideSeconds > 0) {
        self.autohideTimer = [NSTimer scheduledTimerWithTimeInterval:(NSTimeInterval)self.autohideSeconds
                                                             repeats:NO
                                                               block:^(NSTimer * _Nonnull timer) {
            self.autohideTimer = nil;
            trayhide_rust_on_action(TRAYHIDE_ACT_TOGGLE, 1);
        }];
    }
}

- (void)applyCollapsed:(BOOL)collapsed
              autohide:(int32_t)autohideSec
        startCollapsed:(BOOL)startCollapsed
                 login:(BOOL)login
        armAutohideNow:(BOOL)armAutohide {
    self.autohideSeconds = autohideSec;
    self.isCollapsed = collapsed;

    if (collapsed) {
        [self cancelAutohideTimer];
        if ([self useInstantCurtainMode]) {
            [self removeHiddenSeparator];
            [self updateCurtains];
        } else {
            [self hideAllCurtains];
            [self installHiddenSeparator];
        }
        self.toggleItem.button.image = make_chevron_icon(YES); // ‹
        self.miToggle.title = @"Show Hidden Icons";
    } else {
        [self hideAllCurtains];
        [self removeHiddenSeparator];
        self.toggleItem.button.image = make_chevron_icon(NO);  // ›
        self.miToggle.title = @"Hide Icons";
        if (armAutohide) {
            [self scheduleAutohideIfNeeded];
        } else {
            [self cancelAutohideTimer];
        }
    }

    self.miAutoOff.state = (autohideSec == 0)  ? NSControlStateValueOn : NSControlStateValueOff;
    self.miAuto5.state   = (autohideSec == 5)  ? NSControlStateValueOn : NSControlStateValueOff;
    self.miAuto10.state  = (autohideSec == 10) ? NSControlStateValueOn : NSControlStateValueOff;
    self.miAuto30.state  = (autohideSec == 30) ? NSControlStateValueOn : NSControlStateValueOff;

    self.miStartCollapsed.state = startCollapsed ? NSControlStateValueOn : NSControlStateValueOff;
    self.miLogin.state          = login          ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)showContextMenuFromButton:(NSStatusBarButton *)btn {
    [self cancelAutohideTimer];
    [self.contextMenu popUpMenuPositioningItem:nil
                                    atLocation:NSMakePoint(0, btn.bounds.size.height + 4.0)
                                        inView:btn];
    [self scheduleAutohideIfNeeded];
}

- (void)onToggleClicked:(id)sender {
    NSEvent *ev = [NSApp currentEvent];
    if ((ev.modifierFlags & NSEventModifierFlagCommand) != 0) {
        return;
    }
    BOOL rightClick = (ev.type == NSEventTypeRightMouseDown) ||
                      (ev.type == NSEventTypeRightMouseUp) ||
                      ((ev.modifierFlags & NSEventModifierFlagOption) != 0);
    if (rightClick) {
        [self showContextMenuFromButton:self.toggleItem.button];
        return;
    }
    trayhide_rust_on_action(TRAYHIDE_ACT_TOGGLE, self.isCollapsed ? 0 : 1);
}

- (void)onMenuToggle:(id)s           { trayhide_rust_on_action(TRAYHIDE_ACT_TOGGLE, self.isCollapsed ? 0 : 1); }
- (void)onAutoOff:(id)s              { trayhide_rust_on_action(TRAYHIDE_ACT_SET_AUTOHIDE, 0); }
- (void)onAuto5:(id)s                { trayhide_rust_on_action(TRAYHIDE_ACT_SET_AUTOHIDE, 5); }
- (void)onAuto10:(id)s               { trayhide_rust_on_action(TRAYHIDE_ACT_SET_AUTOHIDE, 10); }
- (void)onAuto30:(id)s               { trayhide_rust_on_action(TRAYHIDE_ACT_SET_AUTOHIDE, 30); }
- (void)onToggleStartCollapsed:(id)s { trayhide_rust_on_action(TRAYHIDE_ACT_TOGGLE_START_HID, 0); }
- (void)onToggleLogin:(id)s          { trayhide_rust_on_action(TRAYHIDE_ACT_TOGGLE_LOGIN, 0); }
- (void)onQuit:(id)s {
    [self hideAllCurtains];
    [self removeHiddenSeparator];
    [NSApp terminate:nil];
}

@end

void trayhide_macos_apply_state(int32_t is_collapsed,
                                int32_t autohide_seconds,
                                int32_t start_collapsed,
                                int32_t launch_at_login) {
    dispatch_block_t blk = ^{
        [g_delegate applyCollapsed:(is_collapsed != 0)
                          autohide:autohide_seconds
                    startCollapsed:(start_collapsed != 0)
                             login:(launch_at_login != 0)
                    armAutohideNow:YES];
    };
    if ([NSThread isMainThread]) {
        blk();
    } else {
        dispatch_async(dispatch_get_main_queue(), blk);
    }
}

void trayhide_macos_init_and_run(int32_t initial_collapsed,
                                 int32_t start_collapsed,
                                 int32_t autohide_seconds,
                                 int32_t launch_at_login) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        g_delegate = [TrayHideAppDelegate new];
        g_delegate.initialCollapsed = initial_collapsed;
        g_delegate.initialStartCollapsed = start_collapsed;
        g_delegate.initialAutohide = autohide_seconds;
        g_delegate.initialLogin = launch_at_login;
        app.delegate = g_delegate;
        [app run];
    }
}
