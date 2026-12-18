#import "bridge.h"
#import <Cocoa/Cocoa.h>

static NSString *const kLaunchAgentLabel = @"com.trayhide.app";
static const CGFloat kHiddenSeparatorWidth = 10000.0;
static const CGFloat kVisibleSeparatorWidth = 14.0;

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

// Crisp Retina template icons (auto-adapt to Light & Dark macOS menu bars)
static NSImage *make_chevron_icon(BOOL pointLeft) {
    NSImage *img = [NSImage imageWithSize:NSMakeSize(16, 18) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor blackColor] setStroke];
        NSBezierPath *p = [NSBezierPath bezierPath];
        p.lineWidth = 1.75;
        p.lineCapStyle = NSLineCapStyleRound;
        p.lineJoinStyle = NSLineJoinStyleRound;
        if (pointLeft) {
            // ‹ (collapsed: click to expand hidden icons to the left)
            [p moveToPoint:NSMakePoint(10.5, 13.5)];
            [p lineToPoint:NSMakePoint(5.5, 9.0)];
            [p lineToPoint:NSMakePoint(10.5, 4.5)];
        } else {
            // › (expanded: click to collapse icons back to the left)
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

static NSImage *make_separator_icon(void) {
    NSImage *img = [NSImage imageWithSize:NSMakeSize(10, 18) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [[NSColor colorWithWhite:0.0 alpha:0.55] setStroke];
        NSBezierPath *line = [NSBezierPath bezierPath];
        line.lineWidth = 1.4;
        line.lineCapStyle = NSLineCapStyleRound;
        [line moveToPoint:NSMakePoint(5.0, 4.0)];
        [line lineToPoint:NSMakePoint(5.0, 14.0)];
        [line stroke];
        return YES;
    }];
    img.template = YES;
    return img;
}

@interface TrayHideAppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSStatusItem *toggleItem;
@property (nonatomic, strong) NSStatusItem *separatorItem;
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

    NSMenuItem *miHint = [[NSMenuItem alloc] initWithTitle:@"Hold ⌘ and drag icons left of `|` to hide" action:nil keyEquivalent:@""];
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
    [self buildContextMenu];

    NSStatusBar *bar = [NSStatusBar systemStatusBar];

    // Create toggleItem FIRST (stays on right), then separatorItem SECOND (placed immediately to its LEFT!).
    self.toggleItem = [bar statusItemWithLength:20.0];
    self.toggleItem.autosaveName = @"TrayHideToggle";
    self.toggleItem.button.image = make_chevron_icon(NO);
    self.toggleItem.button.toolTip = @"TrayHide — Left-click: toggle icons · Right-click: settings";
    self.toggleItem.button.target = self;
    self.toggleItem.button.action = @selector(onToggleClicked:);
    [self.toggleItem.button sendActionOn:(NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp)];

    self.separatorItem = [bar statusItemWithLength:kVisibleSeparatorWidth];
    self.separatorItem.autosaveName = @"TrayHideSeparator";
    self.separatorItem.button.image = make_separator_icon();
    self.separatorItem.button.toolTip = @"Hold ⌘ and drag menu bar icons to the LEFT of this bar to hide them";
    self.separatorItem.button.target = self;
    self.separatorItem.button.action = @selector(onSeparatorClicked:);
    [self.separatorItem.button sendActionOn:(NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp)];

    // Let macOS finish restoring autosaveName frames before applying initial collapsed state.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self applyCollapsed:(self.initialCollapsed != 0)
                    autohide:self.initialAutohide
              startCollapsed:(self.initialStartCollapsed != 0)
                       login:(self.initialLogin != 0)
              armAutohideNow:NO];
    });
}

- (BOOL)separatorIsLeftOfToggle {
    NSWindow *sepWin = self.separatorItem.button.window;
    NSWindow *togWin = self.toggleItem.button.window;
    if (!sepWin || !togWin) return YES;
    return sepWin.frame.origin.x < togWin.frame.origin.x;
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

    // Safety check: NEVER expand separatorItem to 10000pt if user accidentally dragged `|` to the RIGHT of `›`!
    if (collapsed && !self.isCollapsed && ![self separatorIsLeftOfToggle]) {
        collapsed = NO;
    }

    self.isCollapsed = collapsed;

    if (collapsed) {
        [self cancelAutohideTimer];
        self.separatorItem.button.image = nil;
        self.separatorItem.button.toolTip = nil;
        self.separatorItem.button.enabled = NO;
        self.separatorItem.length = kHiddenSeparatorWidth;
        self.toggleItem.button.image = make_chevron_icon(YES); // ‹
        self.miToggle.title = @"Show Hidden Icons";
    } else {
        self.separatorItem.length = kVisibleSeparatorWidth;
        self.separatorItem.button.enabled = YES;
        self.separatorItem.button.image = make_separator_icon();
        self.separatorItem.button.toolTip = @"Hold ⌘ and drag menu bar icons to the LEFT of this bar to hide them";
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
    BOOL rightClick = (ev.type == NSEventTypeRightMouseUp) ||
                      ((ev.modifierFlags & NSEventModifierFlagOption) != 0);
    if (rightClick) {
        [self showContextMenuFromButton:self.toggleItem.button];
        return;
    }
    trayhide_rust_on_action(TRAYHIDE_ACT_TOGGLE, self.isCollapsed ? 0 : 1);
}

- (void)onSeparatorClicked:(id)sender {
    NSEvent *ev = [NSApp currentEvent];
    if (ev.type == NSEventTypeRightMouseUp) {
        [self showContextMenuFromButton:self.separatorItem.button];
    } else {
        trayhide_rust_on_action(TRAYHIDE_ACT_TOGGLE, 1);
    }
}

- (void)onMenuToggle:(id)s           { trayhide_rust_on_action(TRAYHIDE_ACT_TOGGLE, self.isCollapsed ? 0 : 1); }
- (void)onAutoOff:(id)s              { trayhide_rust_on_action(TRAYHIDE_ACT_SET_AUTOHIDE, 0); }
- (void)onAuto5:(id)s                { trayhide_rust_on_action(TRAYHIDE_ACT_SET_AUTOHIDE, 5); }
- (void)onAuto10:(id)s               { trayhide_rust_on_action(TRAYHIDE_ACT_SET_AUTOHIDE, 10); }
- (void)onAuto30:(id)s               { trayhide_rust_on_action(TRAYHIDE_ACT_SET_AUTOHIDE, 30); }
- (void)onToggleStartCollapsed:(id)s { trayhide_rust_on_action(TRAYHIDE_ACT_TOGGLE_START_HID, 0); }
- (void)onToggleLogin:(id)s          { trayhide_rust_on_action(TRAYHIDE_ACT_TOGGLE_LOGIN, 0); }
- (void)onQuit:(id)s {
    self.separatorItem.length = kVisibleSeparatorWidth;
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
