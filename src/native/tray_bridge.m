#import "bridge.h"
#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>

static NSString *const kLaunchAgentLabel  = @"com.trayhide.app";
static NSString *const kToggleAutosave    = @"TrayHideToggle";
static NSString *const kSeparatorAutosave = @"TrayHideSeparator";
static NSString *const kTogglePosKey      = @"NSStatusItem Preferred Position TrayHideToggle";
static NSString *const kSeparatorPosKey   = @"NSStatusItem Preferred Position TrayHideSeparator";

static const CGFloat kFeatherWidth        = 18.0;
static const CFTimeInterval kExpandDur    = 0.15;
static const CFTimeInterval kCollapseDur  = 0.13;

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

// Smoothly morphable Retina chevron: t = 0.0 -> `›` (expanded), t = 0.5 -> `|`, t = 1.0 -> `‹` (collapsed)
static NSImage *make_chevron_icon_morph(CGFloat t) {
    if (t < 0.0) t = 0.0;
    if (t > 1.0) t = 1.0;
    CGFloat xOuter = 5.5 + (10.5 - 5.5) * t;
    CGFloat xTip   = 10.5 + (5.5 - 10.5) * t;

    NSImage *img = [NSImage imageWithSize:NSMakeSize(16, 18) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor blackColor] setStroke];
        NSBezierPath *p = [NSBezierPath bezierPath];
        p.lineWidth = 1.75;
        p.lineCapStyle = NSLineCapStyleRound;
        p.lineJoinStyle = NSLineJoinStyleRound;
        [p moveToPoint:NSMakePoint(xOuter, 13.5)];
        [p lineToPoint:NSMakePoint(xTip, 9.0)];
        [p lineToPoint:NSMakePoint(xOuter, 4.5)];
        [p stroke];
        return YES;
    }];
    img.template = YES;
    return img;
}

// GPU-composited curtain window positioned right inside the menu bar (layer 26 = above layer-25 icons, below popups).
// Supports silky 120Hz feathered horizontal wipe with zero window-frame IPC during animation.
@interface TrayHideCurtainPanel : NSPanel
@property (nonatomic, strong) CALayer *wipeContainer;
@property (nonatomic, strong) CALayer *solidLayer;
@property (nonatomic, strong) CAGradientLayer *featherLayer;
- (void)applySolidRGB:(CGFloat)rgb;
- (void)layoutWipeLayersForSize:(NSSize)size;
- (CGFloat)currentTranslationX;
@end

@implementation TrayHideCurtainPanel

- (instancetype)initCurtain {
    self = [super initWithContentRect:NSMakeRect(0, 0, 10, 30)
                            styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                              backing:NSBackingStoreBuffered
                                defer:NO];
    if (self) {
        self.level = (NSWindowLevel)(CGWindowLevelForKey(kCGStatusWindowLevelKey) + 1);
        self.opaque = NO;
        self.backgroundColor = [NSColor clearColor];
        self.hasShadow = NO;
        self.ignoresMouseEvents = NO;
        self.hidesOnDeactivate = NO;
        self.collectionBehavior = (NSWindowCollectionBehaviorCanJoinAllSpaces |
                                   NSWindowCollectionBehaviorStationary |
                                   NSWindowCollectionBehaviorIgnoresCycle);

        NSView *cv = self.contentView;
        cv.wantsLayer = YES;
        cv.layer.masksToBounds = YES;
        cv.layer.backgroundColor = CGColorGetConstantColor(kCGColorClear);

        self.wipeContainer = [CALayer layer];
        self.wipeContainer.actions = @{
            @"position": [NSNull null],
            @"bounds": [NSNull null],
            @"frame": [NSNull null],
            @"transform": [NSNull null],
            @"opacity": [NSNull null],
        };

        self.solidLayer = [CALayer layer];
        self.solidLayer.actions = self.wipeContainer.actions;

        self.featherLayer = [CAGradientLayer layer];
        self.featherLayer.actions = self.wipeContainer.actions;
        self.featherLayer.startPoint = CGPointMake(0.0, 0.5);
        self.featherLayer.endPoint   = CGPointMake(1.0, 0.5);

        [self.wipeContainer addSublayer:self.solidLayer];
        [self.wipeContainer addSublayer:self.featherLayer];
        [cv.layer addSublayer:self.wipeContainer];
    }
    return self;
}

- (NSRect)constrainFrameRect:(NSRect)frameRect toScreen:(NSScreen *)screen {
    return frameRect;
}
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }

- (void)applySolidRGB:(CGFloat)rgb {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGFloat solidComp[4] = { rgb, rgb, rgb, 1.0 };
    CGFloat clearComp[4] = { rgb, rgb, rgb, 0.0 };
    CGColorRef solid = CGColorCreate(cs, solidComp);
    CGColorRef clear = CGColorCreate(cs, clearComp);

    self.solidLayer.backgroundColor = solid;
    self.featherLayer.colors = @[ (__bridge id)solid, (__bridge id)clear ];

    CGColorRelease(solid);
    CGColorRelease(clear);
    CGColorSpaceRelease(cs);
}

- (void)layoutWipeLayersForSize:(NSSize)size {
    CGFloat totalW = size.width + kFeatherWidth;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.wipeContainer.anchorPoint = CGPointMake(0.0, 0.0);
    self.wipeContainer.bounds      = CGRectMake(0, 0, totalW, size.height);
    self.wipeContainer.position    = CGPointMake(0, 0);
    self.solidLayer.frame          = CGRectMake(0, 0, size.width, size.height);
    self.featherLayer.frame        = CGRectMake(size.width, 0, kFeatherWidth, size.height);
    [CATransaction commit];
}

- (CGFloat)currentTranslationX {
    CALayer *pres = self.wipeContainer.presentationLayer ?: self.wipeContainer;
    return pres.transform.m41;
}

@end

@interface TrayHideAppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSStatusItem *toggleItem;
@property (nonatomic, strong) NSStatusItem *separatorItem; // Fallback for translucent menu bars
@property (nonatomic, strong) NSMutableArray<TrayHideCurtainPanel *> *curtainPanels;
@property (nonatomic, strong) NSTimer *curtainSyncTimer;
@property (nonatomic, strong) NSTimer *chevronAnimTimer;
@property (nonatomic, assign) CGFloat chevronMorph; // 0.0 = › (expanded), 1.0 = ‹ (collapsed)
@property (nonatomic, assign) NSUInteger animGeneration;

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
    self.chevronMorph = 0.0;
    [self buildContextMenu];

    NSStatusBar *bar = [NSStatusBar systemStatusBar];

    self.toggleItem = [bar statusItemWithLength:22.0];
    self.toggleItem.autosaveName = kToggleAutosave;
    self.toggleItem.button.image = make_chevron_icon_morph(0.0);
    self.toggleItem.button.toolTip = @"TrayHide — Left-click: hide/show icons to the left · ⌘+drag to reposition · Right-click: settings";
    self.toggleItem.button.target = self;
    self.toggleItem.button.action = @selector(onToggleClicked:);
    // Fire immediately on mouse-down for zero-latency feel (macOS intercepts ⌘+drag at WindowServer level).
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
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                        selector:@selector(onEnvironmentChanged:)
                                                            name:@"AppleInterfaceThemeChangedNotification"
                                                          object:nil];

    // Let macOS finish restoring autosaveName position before applying initial collapsed state (no startup animation).
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self applyCollapsed:(self.initialCollapsed != 0)
                    autohide:self.initialAutohide
              startCollapsed:(self.initialStartCollapsed != 0)
                       login:(self.initialLogin != 0)
              armAutohideNow:NO
                    animated:NO];
    });
}

- (BOOL)useInstantCurtainMode {
    return [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceTransparency];
}

- (CGFloat)solidMenuBarRGB {
    NSAppearance *app = self.toggleItem.button.effectiveAppearance ?: NSApp.effectiveAppearance;
    NSAppearanceName best = [app bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]];
    if ([best isEqualToString:NSAppearanceNameDarkAqua]) {
        // Exact sRGB match for macOS Dark Mode menu bar with Reduce Transparency (#202020)
        return 32.0 / 255.0;
    }
    return 246.0 / 255.0;
}

- (void)animateChevronToCollapsed:(BOOL)collapsed animated:(BOOL)animated {
    if (self.chevronAnimTimer) {
        [self.chevronAnimTimer invalidate];
        self.chevronAnimTimer = nil;
    }
    CGFloat target = collapsed ? 1.0 : 0.0;
    if (!animated || fabs(self.chevronMorph - target) < 0.01) {
        self.chevronMorph = target;
        self.toggleItem.button.image = make_chevron_icon_morph(target);
        return;
    }

    CGFloat start = self.chevronMorph;
    CFTimeInterval t0 = CACurrentMediaTime();
    CFTimeInterval dur = collapsed ? kCollapseDur : kExpandDur;

    self.chevronAnimTimer = [NSTimer scheduledTimerWithTimeInterval:(1.0 / 60.0)
                                                            repeats:YES
                                                              block:^(NSTimer * _Nonnull timer) {
        CFTimeInterval elapsed = CACurrentMediaTime() - t0;
        CGFloat u = (CGFloat)(elapsed / dur);
        if (u >= 1.0) {
            self.chevronMorph = target;
            self.toggleItem.button.image = make_chevron_icon_morph(target);
            [timer invalidate];
            self.chevronAnimTimer = nil;
            return;
        }
        // Smooth cubic ease-out
        CGFloat eased = 1.0 - (1.0 - u) * (1.0 - u) * (1.0 - u);
        self.chevronMorph = start + (target - start) * eased;
        self.toggleItem.button.image = make_chevron_icon_morph(self.chevronMorph);
    }];
}

- (double)toggleRightEdgeDistance {
    NSNumber *pref = [[NSUserDefaults standardUserDefaults] objectForKey:kTogglePosKey];
    if (pref != nil && pref.doubleValue > 0.0) {
        return pref.doubleValue;
    }
    NSWindow *togWin = self.toggleItem.button.window;
    if (togWin && togWin.screen && togWin.frame.size.width > 0.0) {
        double dist = (double)(NSMaxX(togWin.screen.frame) - NSMaxX(togWin.frame));
        if (dist >= 0.0) {
            return dist;
        }
    }
    return 0.0;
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
        [self.curtainPanels addObject:[[TrayHideCurtainPanel alloc] initCurtain]];
    }
    return self.curtainPanels[idx];
}

- (void)stopCurtainSyncTimer {
    if (self.curtainSyncTimer) {
        [self.curtainSyncTimer invalidate];
        self.curtainSyncTimer = nil;
    }
}

- (void)hideAllCurtainsAnimated:(BOOL)animated {
    [self stopCurtainSyncTimer];
    self.animGeneration += 1;
    NSUInteger gen = self.animGeneration;

    if (!animated) {
        for (TrayHideCurtainPanel *p in self.curtainPanels) {
            [p.wipeContainer removeAllAnimations];
            [p orderOut:nil];
        }
        return;
    }

    // Reveal icons immediately for mouse clicks even while the 150ms velvet wipe is sliding left!
    CAMediaTimingFunction *ease = [CAMediaTimingFunction functionWithControlPoints:0.16f :1.0f :0.30f :1.0f];

    for (TrayHideCurtainPanel *p in self.curtainPanels) {
        if (!p.isVisible) continue;
        p.ignoresMouseEvents = YES;

        CGFloat fromTx = [p currentTranslationX];
        CGFloat toTx   = -(p.frame.size.width + kFeatherWidth);

        [CATransaction begin];
        [CATransaction setAnimationDuration:kExpandDur];
        [CATransaction setAnimationTimingFunction:ease];
        [CATransaction setCompletionBlock:^{
            if (self.animGeneration == gen && !self.isCollapsed) {
                [p orderOut:nil];
            }
        }];

        CABasicAnimation *slide = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
        slide.fromValue = @(fromTx);
        slide.toValue   = @(toTx);
        slide.duration  = kExpandDur;
        slide.timingFunction = ease;

        p.wipeContainer.transform = CATransform3DMakeTranslation(toTx, 0, 0);
        [p.wipeContainer addAnimation:slide forKey:@"trayhide.wipe"];
        [CATransaction commit];
    }
    [CATransaction flush];
}

- (void)updateCurtainsAnimated:(BOOL)animated {
    if (!self.isCollapsed || ![self useInstantCurtainMode]) {
        [self hideAllCurtainsAnimated:animated];
        return;
    }

    NSArray<NSScreen *> *screens = [NSScreen screens];
    if (screens.count == 0) {
        [self hideAllCurtainsAnimated:NO];
        return;
    }

    self.animGeneration += 1;

    CGFloat primaryH = screens.firstObject.frame.size.height;
    double toggleRightDist = [self toggleRightEdgeDistance];
    CGFloat rgb = [self solidMenuBarRGB];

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

    CAMediaTimingFunction *ease = [CAMediaTimingFunction functionWithControlPoints:0.22f :1.0f :0.36f :1.0f];
    NSUInteger panelIdx = 0;

    for (NSScreen *sc in screens) {
        CGFloat scLeft = sc.frame.origin.x;
        CGFloat scRight = NSMaxX(sc.frame);
        CGFloat cgScTop = primaryH - NSMaxY(sc.frame);
        CGFloat expectedToggleRightX = scRight - (CGFloat)toggleRightDist;

        BOOL foundToggle = NO;
        CGFloat bestDiff = 36.0;
        ItemRect toggleRect = {0, 0, 0, 0};

        for (NSUInteger i = 0; i < itemCount; i++) {
            ItemRect it = items[i];
            if (it.x < scLeft - 2.0 || (it.x + it.w) > scRight + 4.0) continue;
            if (fabs(it.y - cgScTop) > 8.0) continue;
            CGFloat diff = fabs((it.x + it.w) - expectedToggleRightX);
            if (diff < bestDiff) {
                bestDiff = diff;
                toggleRect = it;
                foundToggle = YES;
            }
        }

        if (!foundToggle) continue;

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
        BOOL wasVisible = p.isVisible;
        CGFloat prevTx = wasVisible ? [p currentTranslationX] : -(curtainW + kFeatherWidth);

        [p applySolidRGB:rgb];
        if (!NSEqualRects(p.frame, frame)) {
            [p setFrame:frame display:NO];
        }
        [p layoutWipeLayersForSize:frame.size];
        p.ignoresMouseEvents = NO;

        if (animated) {
            CGFloat fromTx = wasVisible ? prevTx : -(curtainW + kFeatherWidth);
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            p.wipeContainer.transform = CATransform3DMakeTranslation(fromTx, 0, 0);
            [CATransaction commit];

            [p orderFrontRegardless];

            [CATransaction begin];
            [CATransaction setAnimationDuration:kCollapseDur];
            [CATransaction setAnimationTimingFunction:ease];

            CABasicAnimation *slide = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
            slide.fromValue = @(fromTx);
            slide.toValue   = @(0.0);
            slide.duration  = kCollapseDur;
            slide.timingFunction = ease;

            p.wipeContainer.transform = CATransform3DIdentity;
            [p.wipeContainer addAnimation:slide forKey:@"trayhide.wipe"];
            [CATransaction commit];
            [CATransaction flush];
        } else {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [p.wipeContainer removeAllAnimations];
            p.wipeContainer.transform = CATransform3DIdentity;
            [CATransaction commit];
            [p orderFrontRegardless];
        }
    }

    for (NSUInteger i = panelIdx; i < self.curtainPanels.count; i++) {
        [self.curtainPanels[i] orderOut:nil];
    }

    if (!self.curtainSyncTimer) {
        self.curtainSyncTimer = [NSTimer scheduledTimerWithTimeInterval:1.5
                                                                repeats:YES
                                                                  block:^(NSTimer * _Nonnull timer) {
            [self updateCurtainsAnimated:NO];
        }];
    }
}

- (void)installHiddenSeparator {
    NSStatusBar *bar = [NSStatusBar systemStatusBar];
    if (self.separatorItem) {
        [bar removeStatusItem:self.separatorItem];
        self.separatorItem = nil;
    }

    double toggleDist = [self toggleRightEdgeDistance];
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
        [self updateCurtainsAnimated:NO];
    } else {
        [self hideAllCurtainsAnimated:NO];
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
        armAutohideNow:(BOOL)armAutohide
              animated:(BOOL)animated {
    BOOL stateChanged = (self.isCollapsed != collapsed);
    self.autohideSeconds = autohideSec;
    self.isCollapsed = collapsed;

    if (collapsed) {
        [self cancelAutohideTimer];
        if ([self useInstantCurtainMode]) {
            [self removeHiddenSeparator];
            [self updateCurtainsAnimated:(animated && stateChanged)];
        } else {
            [self hideAllCurtainsAnimated:NO];
            [self installHiddenSeparator];
        }
        [self animateChevronToCollapsed:YES animated:(animated && stateChanged)];
        self.miToggle.title = @"Show Hidden Icons";
    } else {
        [self hideAllCurtainsAnimated:(animated && stateChanged)];
        [self removeHiddenSeparator];
        [self animateChevronToCollapsed:NO animated:(animated && stateChanged)];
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
    [self hideAllCurtainsAnimated:NO];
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
                    armAutohideNow:YES
                          animated:YES];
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
