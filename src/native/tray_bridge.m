#import "bridge.h"
#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>

static NSString *const kLaunchAgentLabel  = @"com.trayhide.app";
static NSString *const kToggleAutosave    = @"TrayHideToggle";
static NSString *const kSeparatorAutosave = @"TrayHideSeparator";
static NSString *const kTogglePosKey      = @"NSStatusItem Preferred Position TrayHideToggle";
static NSString *const kSeparatorPosKey   = @"NSStatusItem Preferred Position TrayHideSeparator";

static const CGFloat kFeatherWidth        = 16.0;
static const CGFloat kLeftOverhang        = 80.0; // Prevents left-edge flicker during right spring overshoot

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

// Crisp Retina template chevron (single clean switch -> zero ControlCenter XPC stutter)
static NSImage *make_chevron_icon(BOOL pointLeft) {
    NSImage *img = [NSImage imageWithSize:NSMakeSize(16, 18) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor blackColor] setStroke];
        NSBezierPath *p = [NSBezierPath bezierPath];
        p.lineWidth = 1.75;
        p.lineCapStyle = NSLineCapStyleRound;
        p.lineJoinStyle = NSLineJoinStyleRound;
        if (pointLeft) {
            [p moveToPoint:NSMakePoint(10.5, 13.5)];
            [p lineToPoint:NSMakePoint(5.5, 9.0)];
            [p lineToPoint:NSMakePoint(10.5, 4.5)];
        } else {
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

// Warm GPU-resident menu bar curtain panel (layer 26 = above layer-25 icons, below popups).
// Stays mapped with opacity=0 & ignoresMouseEvents=YES when expanded so frame 0 renders at 120Hz with zero surface-mapping hitch.
@interface TrayHideCurtainPanel : NSPanel
@property (nonatomic, strong) CALayer *wipeContainer;
@property (nonatomic, strong) CALayer *solidLayer;
@property (nonatomic, strong) CAGradientLayer *featherLayer;
@property (nonatomic, strong) CALayer *edgePillLayer;
- (void)applyThemeDark:(BOOL)isDark;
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

        NSDictionary *noActions = @{
            @"position": [NSNull null],
            @"bounds": [NSNull null],
            @"frame": [NSNull null],
            @"transform": [NSNull null],
            @"opacity": [NSNull null],
        };

        self.wipeContainer = [CALayer layer];
        self.wipeContainer.actions = noActions;

        self.solidLayer = [CALayer layer];
        self.solidLayer.actions = noActions;

        self.featherLayer = [CAGradientLayer layer];
        self.featherLayer.actions = noActions;
        self.featherLayer.startPoint = CGPointMake(0.0, 0.5);
        self.featherLayer.endPoint   = CGPointMake(1.0, 0.5);

        // Subtle 2x14px rounded frosted edge accent — visible only during spring motion, fades to 0 at rest.
        self.edgePillLayer = [CALayer layer];
        self.edgePillLayer.actions = noActions;
        self.edgePillLayer.cornerRadius = 1.0;
        self.edgePillLayer.opacity = 0.0;

        [self.wipeContainer addSublayer:self.solidLayer];
        [self.wipeContainer addSublayer:self.featherLayer];
        [self.wipeContainer addSublayer:self.edgePillLayer];
        [cv.layer addSublayer:self.wipeContainer];
    }
    return self;
}

- (NSRect)constrainFrameRect:(NSRect)frameRect toScreen:(NSScreen *)screen {
    return frameRect;
}
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }

- (void)applyThemeDark:(BOOL)isDark {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGFloat rgb = isDark ? (32.0 / 255.0) : (246.0 / 255.0);
    CGFloat solidComp[4] = { rgb, rgb, rgb, 1.0 };
    CGFloat clearComp[4] = { rgb, rgb, rgb, 0.0 };
    CGFloat pillRGB   = isDark ? 1.0 : 0.0;
    CGFloat pillAlpha = isDark ? 0.34 : 0.24;
    CGFloat pillComp[4] = { pillRGB, pillRGB, pillRGB, pillAlpha };

    CGColorRef solid = CGColorCreate(cs, solidComp);
    CGColorRef clear = CGColorCreate(cs, clearComp);
    CGColorRef pill  = CGColorCreate(cs, pillComp);

    self.solidLayer.backgroundColor = solid;
    self.featherLayer.colors = @[ (__bridge id)solid, (__bridge id)clear ];
    self.edgePillLayer.backgroundColor = pill;

    CGColorRelease(solid);
    CGColorRelease(clear);
    CGColorRelease(pill);
    CGColorSpaceRelease(cs);
}

- (void)layoutWipeLayersForSize:(NSSize)size {
    CGFloat totalW = size.width + kFeatherWidth;
    CGFloat pillH  = 14.0;
    CGFloat pillY  = floor((size.height - pillH) * 0.5);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.wipeContainer.anchorPoint = CGPointMake(0.0, 0.0);
    self.wipeContainer.bounds      = CGRectMake(0, 0, totalW, size.height);
    self.wipeContainer.position    = CGPointMake(0, 0);
    // Extend left by kLeftOverhang so spring overshoot (tx > 0) never exposes leftmost icon.
    self.solidLayer.frame          = CGRectMake(-kLeftOverhang, 0, size.width + kLeftOverhang, size.height);
    self.featherLayer.frame        = CGRectMake(size.width, 0, kFeatherWidth, size.height);
    self.edgePillLayer.frame       = CGRectMake(size.width - 2.5, pillY, 2.0, pillH);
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
    [self buildContextMenu];

    NSStatusBar *bar = [NSStatusBar systemStatusBar];

    self.toggleItem = [bar statusItemWithLength:22.0];
    self.toggleItem.autosaveName = kToggleAutosave;
    self.toggleItem.button.image = make_chevron_icon(NO);
    self.toggleItem.button.toolTip = @"TrayHide — Left-click: hide/show icons to the left · ⌘+drag to reposition · Right-click: settings";
    self.toggleItem.button.target = self;
    self.toggleItem.button.action = @selector(onToggleClicked:);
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

- (BOOL)isDarkMenuBar {
    NSAppearance *app = self.toggleItem.button.effectiveAppearance ?: NSApp.effectiveAppearance;
    NSAppearanceName best = [app bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]];
    return [best isEqualToString:NSAppearanceNameDarkAqua];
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

- (void)hideAllCurtainsAnimated:(BOOL)animated tearDown:(BOOL)tearDown {
    [self stopCurtainSyncTimer];
    self.animGeneration += 1;

    if (!animated) {
        for (TrayHideCurtainPanel *p in self.curtainPanels) {
            [p.wipeContainer removeAllAnimations];
            [p.edgePillLayer removeAllAnimations];
            p.ignoresMouseEvents = YES;
            p.wipeContainer.opacity = 0.0;
            p.edgePillLayer.opacity = 0.0;
            if (tearDown) {
                [p orderOut:nil];
            }
        }
        return;
    }

    // Keep panels mapped in WindowServer (opacity=0, ignoresMouseEvents=YES) so next collapse has ZERO surface-mapping hitch!
    for (TrayHideCurtainPanel *p in self.curtainPanels) {
        if (!p.isVisible) continue;
        p.ignoresMouseEvents = YES;

        CGFloat fromTx = [p currentTranslationX];
        CGFloat toTx   = -(p.frame.size.width + 6.0);

        CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"transform.translation.x"];
        spring.mass            = 1.0;
        spring.stiffness       = 360.0;
        spring.damping         = 17.5;
        spring.initialVelocity = 6.0;
        spring.fromValue       = @(fromTx);
        spring.toValue         = @(toTx);
        spring.duration        = MIN(spring.settlingDuration, 0.42);

        // Keep curtain opaque during the fast spring reveal & bounce, then dissolve cleanly at the end.
        CAKeyframeAnimation *fadeOut = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        fadeOut.values   = @[ @1.0, @1.0, @0.0 ];
        fadeOut.keyTimes = @[ @0.0, @0.68, @1.0 ];
        fadeOut.duration = spring.duration;

        CAKeyframeAnimation *pillGlow = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        pillGlow.values   = @[ @0.0, @1.0, @1.0, @0.0 ];
        pillGlow.keyTimes = @[ @0.0, @0.08, @0.65, @1.0 ];
        pillGlow.duration = spring.duration;

        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        p.wipeContainer.transform = CATransform3DMakeTranslation(toTx, 0, 0);
        p.wipeContainer.opacity   = 0.0;
        p.edgePillLayer.opacity   = 0.0;
        [p.wipeContainer addAnimation:spring   forKey:@"trayhide.spring"];
        [p.wipeContainer addAnimation:fadeOut  forKey:@"trayhide.fade"];
        [p.edgePillLayer addAnimation:pillGlow forKey:@"trayhide.pill"];
        [CATransaction commit];
    }
    [CATransaction flush];
}

- (void)updateCurtainsAnimated:(BOOL)animated {
    if (!self.isCollapsed || ![self useInstantCurtainMode]) {
        [self hideAllCurtainsAnimated:animated tearDown:![self useInstantCurtainMode]];
        return;
    }

    NSArray<NSScreen *> *screens = [NSScreen screens];
    if (screens.count == 0) {
        [self hideAllCurtainsAnimated:NO tearDown:YES];
        return;
    }

    self.animGeneration += 1;

    CGFloat primaryH = screens.firstObject.frame.size.height;
    double toggleRightDist = [self toggleRightEdgeDistance];
    BOOL dark = [self isDarkMenuBar];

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
        BOOL wasWarm = p.isVisible;
        CALayer *pres = p.wipeContainer.presentationLayer ?: p.wipeContainer;
        BOOL inFlight = wasWarm && (pres.opacity > 0.05f);
        CGFloat startTx = (animated && inFlight) ? [p currentTranslationX] : -(curtainW + kFeatherWidth);

        [p applyThemeDark:dark];
        if (!NSEqualRects(p.frame, frame)) {
            [p setFrame:frame display:NO];
        }
        [p layoutWipeLayersForSize:frame.size];
        p.ignoresMouseEvents = NO;

        if (!wasWarm) {
            [p orderFrontRegardless];
        }

        if (animated) {
            CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"transform.translation.x"];
            spring.mass            = 1.0;
            spring.stiffness       = 350.0;
            spring.damping         = 16.5; // Snappy physical bounce against ‹ then clean settle!
            spring.initialVelocity = 6.0;
            spring.fromValue       = @(startTx);
            spring.toValue         = @(0.0);
            spring.duration        = MIN(spring.settlingDuration, 0.44);

            CAKeyframeAnimation *pillGlow = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
            pillGlow.values   = @[ @0.0, @1.0, @1.0, @0.0 ];
            pillGlow.keyTimes = @[ @0.0, @0.08, @0.62, @1.0 ];
            pillGlow.duration = spring.duration;

            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [p.wipeContainer removeAnimationForKey:@"trayhide.fade"];
            p.wipeContainer.opacity   = 1.0;
            p.wipeContainer.transform = CATransform3DIdentity;
            p.edgePillLayer.opacity   = 0.0;
            [p.wipeContainer addAnimation:spring   forKey:@"trayhide.spring"];
            [p.edgePillLayer addAnimation:pillGlow forKey:@"trayhide.pill"];
            [CATransaction commit];
        } else {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [p.wipeContainer removeAllAnimations];
            [p.edgePillLayer removeAllAnimations];
            p.wipeContainer.opacity   = 1.0;
            p.wipeContainer.transform = CATransform3DIdentity;
            p.edgePillLayer.opacity   = 0.0;
            [CATransaction commit];
        }
    }

    if (animated) {
        [CATransaction flush];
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
    if (!self.isCollapsed) {
        // Tear down parked curtains if display layout or transparency changed while expanded.
        if (![self useInstantCurtainMode]) {
            [self hideAllCurtainsAnimated:NO tearDown:YES];
        }
        return;
    }
    if ([self useInstantCurtainMode]) {
        [self removeHiddenSeparator];
        [self updateCurtainsAnimated:NO];
    } else {
        [self hideAllCurtainsAnimated:NO tearDown:YES];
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
            [self hideAllCurtainsAnimated:NO tearDown:YES];
            [self installHiddenSeparator];
        }
        self.toggleItem.button.image = make_chevron_icon(YES);
        self.miToggle.title = @"Show Hidden Icons";
    } else {
        [self hideAllCurtainsAnimated:(animated && stateChanged) tearDown:NO];
        [self removeHiddenSeparator];
        self.toggleItem.button.image = make_chevron_icon(NO);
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
    [self hideAllCurtainsAnimated:NO tearDown:YES];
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
