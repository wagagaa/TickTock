#import <AppKit/AppKit.h>
#import <math.h>

// 可成为 key window 的浮窗：NSTextField 必须所在 window 是 key window 才能接收键盘输入。
// NonactivatingPanel 默认 canBecomeKeyWindow=NO，导致自定义加时输入框无法输入。
@interface InputPanel : NSPanel
@end
@implementation InputPanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

@class AppDelegate;
// 全局强引用：NSApplication.delegate 是 weak，必须有人持有 AppDelegate
static AppDelegate *gDelegate;

typedef NS_ENUM(NSInteger, AppState) {
    StateIdle = 0,     // 设置窗口（无浮窗）
    StateFocus,        // 专注倒计时中
    StateChoice,       // 第一次时间到：补时 / 结束
    StateExtend,       // 选择补时时长
    StateRating,       // 打分 1-5
    StateBreak         // 休息正计时中（从 0 往上计）
};

@interface AppDelegate : NSObject <NSApplicationDelegate>
// 窗口 / 浮窗
@property (nonatomic, strong) NSWindow *settingsWindow;
@property (nonatomic, strong) NSPanel *panel;
// 计时器与目标时间
@property (nonatomic, strong) NSTimer *focusTimer;
@property (nonatomic, strong) NSTimer *breakTimer;
@property (nonatomic, strong) NSDate *focusEndDate;
@property (nonatomic, strong) NSDate *breakStartDate; // 休息开始时间（正计时）
// 状态与配置
@property (nonatomic, assign) AppState state;
@property (nonatomic, assign) BOOL extraTimeUsed;   // 补时机会是否已用
@property (nonatomic, assign) double focusMinutes;
@property (nonatomic, assign) double focusTotalSeconds;
// 专注记录与统计
@property (nonatomic, assign) double focusAccumulatedSeconds; // 本轮专注累计秒数（初始时长 + 补时）
@property (nonatomic, assign) BOOL focusRecorded;             // 本轮是否已写入统计
@property (nonatomic, assign) BOOL statsExpanded;             // 休息态统计面板是否展开（默认收起）
// 菜单栏
@property (nonatomic, strong) NSStatusItem *statusItem;
// 浮窗控件
@property (nonatomic, strong) NSTextField *timeLabel;
@property (nonatomic, strong) NSView *progressFill;
@end

@implementation AppDelegate

#pragma mark - 生命周期
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [self setupMenuBar];
    [self buildSettingsWindow];
    [self openSettings];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    return NO; // 菜单栏常驻，关闭窗口不退出
}

#pragma mark - 菜单栏图标
- (void)setupMenuBar {
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    self.statusItem.button.title = @"⏱";
    NSMenu *menu = [[NSMenu alloc] init];
    NSMenuItem *settings = [[NSMenuItem alloc] initWithTitle:@"设置…"
                                                      action:@selector(backToSettings)
                                               keyEquivalent:@""];
    settings.target = self;
    [menu addItem:settings];
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"退出倒计时"
                                                  action:@selector(quitApp)
                                           keyEquivalent:@"q"];
    quit.target = self;
    [menu addItem:quit];
    self.statusItem.menu = menu;
}

- (void)quitApp {
    [[NSApplication sharedApplication] terminate:nil];
}

#pragma mark - 颜色
- (NSColor *)alertRed {
    return [NSColor colorWithCalibratedRed:0.91 green:0.27 blue:0.27 alpha:1.0];
}
- (NSColor *)accentBlue {
    return [NSColor colorWithCalibratedRed:0.23 green:0.51 blue:0.96 alpha:1.0];
}
- (NSColor *)accentGreen {
    return [NSColor colorWithCalibratedRed:0.30 green:0.72 blue:0.45 alpha:1.0];
}

#pragma mark - 通用控件工厂
- (NSTextField *)labelWithText:(NSString *)text
                         frame:(NSRect)frame
                          font:(NSFont *)font
                         color:(NSColor *)color {
    NSTextField *l = [[NSTextField alloc] initWithFrame:frame];
    l.stringValue = text;
    l.font = font;
    l.textColor = color;
    l.bezeled = NO;
    l.drawsBackground = NO;
    l.editable = NO;
    l.selectable = NO;
    return l;
}

- (NSButton *)buttonWithTitle:(NSString *)title
                        frame:(NSRect)frame
                       action:(SEL)action
                          tag:(NSInteger)tag {
    NSButton *b = [[NSButton alloc] initWithFrame:frame];
    b.title = title;
    b.target = self;
    b.action = action;
    b.tag = tag;
    b.bezelStyle = NSBezelStyleRounded;
    return b;
}

// 主按钮：纯色实心圆角，去掉系统 bezel 避免"双层按钮"
- (void)stylePrimaryButton:(NSButton *)button {
    // 关键：去掉系统默认 bezel 与焦点环，否则会与 layer 蓝色背景叠加成"框里套块"的廉价感
    [[button cell] setBezeled:NO];
    [[button cell] setBordered:NO];
    [[button cell] setFocusRingType:NSFocusRingTypeNone];
    button.wantsLayer = YES;
    button.layer.cornerRadius = 8;
    button.layer.backgroundColor = [self accentBlue].CGColor;
    // 轻微投影提升质感
    button.layer.shadowColor = [NSColor colorWithCalibratedWhite:0.0 alpha:0.18].CGColor;
    button.layer.shadowOpacity = 0.18;
    button.layer.shadowOffset = CGSizeMake(0, -1.5);
    button.layer.shadowRadius = 4;
    // 白色标题、字号更协调
    NSAttributedString *a = [[NSAttributedString alloc] initWithString:button.title
        attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:14 weight:NSFontWeightMedium],
                     NSForegroundColorAttributeName: [NSColor whiteColor]}];
    button.attributedTitle = a;
}

// 次按钮：白底描边，与与主按钮同尺寸、同字号，视觉统一
- (void)styleSecondaryButton:(NSButton *)button {
    [[button cell] setBezeled:NO];
    [[button cell] setBordered:NO];
    [[button cell] setFocusRingType:NSFocusRingTypeNone];
    button.wantsLayer = YES;
    button.layer.cornerRadius = 8;
    button.layer.backgroundColor = [NSColor controlBackgroundColor].CGColor;
    button.layer.borderWidth = 1;
    button.layer.borderColor = [NSColor separatorColor].CGColor;
    NSAttributedString *a = [[NSAttributedString alloc] initWithString:button.title
        attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:14 weight:NSFontWeightMedium],
                     NSForegroundColorAttributeName: [NSColor labelColor]}];
    button.attributedTitle = a;
}

// 链接式小按钮：无边框无底色，只有浅色文字（用于「统计 ▾」展开标记、返回等）
- (void)styleLinkButton:(NSButton *)button {
    [[button cell] setBezeled:NO];
    [[button cell] setBordered:NO];
    [[button cell] setFocusRingType:NSFocusRingTypeNone];
    NSAttributedString *a = [[NSAttributedString alloc] initWithString:button.title
        attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
                     NSForegroundColorAttributeName: [NSColor secondaryLabelColor]}];
    button.attributedTitle = a;
}

#pragma mark - 设置窗口
- (void)buildSettingsWindow {
    NSRect frame = NSMakeRect(0, 0, 340, 170);
    NSWindow *win = [[NSWindow alloc] initWithContentRect:frame
                                                styleMask:(NSWindowStyleMaskTitled |
                                                           NSWindowStyleMaskClosable |
                                                           NSWindowStyleMaskMiniaturizable)
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.title = @"倒计时";
    [win center];
    [win setReleasedWhenClosed:NO];
    NSView *c = win.contentView;

    NSTextField *title = [self labelWithText:@"设置倒计时"
                                        frame:NSMakeRect(24, 126, 280, 22)
                                         font:[NSFont boldSystemFontOfSize:16]
                                        color:[NSColor labelColor]];
    [c addSubview:title];

    [c addSubview:[self labelWithText:@"专注时长（分钟）："
                                 frame:NSMakeRect(24, 84, 130, 20)
                                  font:[NSFont systemFontOfSize:13]
                                 color:[NSColor labelColor]]];
    NSTextField *focusInput = [[NSTextField alloc] initWithFrame:NSMakeRect(160, 78, 80, 28)];
    focusInput.stringValue = @"45";
    focusInput.tag = 1;
    focusInput.font = [NSFont systemFontOfSize:16];
    focusInput.alignment = NSTextAlignmentCenter;
    [c addSubview:focusInput];

    [c addSubview:[self labelWithText:@"分钟"
                                 frame:NSMakeRect(246, 84, 40, 20)
                                  font:[NSFont systemFontOfSize:13]
                                 color:[NSColor labelColor]]];

    NSButton *start = [self buttonWithTitle:@"开始" frame:NSMakeRect(24, 26, 130, 34)
                                     action:@selector(startCountdown) tag:0];
    start.keyEquivalent = @"\r";
    [self stylePrimaryButton:start];
    [c addSubview:start];

    NSTextField *hint = [self labelWithText:@"到点可补时一次，然后打分与休息"
                                       frame:NSMakeRect(166, 30, 170, 30)
                                        font:[NSFont systemFontOfSize:11]
                                       color:[NSColor secondaryLabelColor]];
    [c addSubview:hint];

    self.settingsWindow = win;
}

- (void)openSettings {
    [NSApp activateIgnoringOtherApps:YES];
    [self.settingsWindow makeKeyAndOrderFront:nil];
}

- (void)backToSettings {
    // 到点后（选择补时 / 打分阶段）中途退出，也算完成一次专注，补记一条统计
    if (self.state == StateChoice || self.state == StateRating) {
        [self recordFocusSession];
    }
    [self.focusTimer invalidate]; self.focusTimer = nil;
    [self.breakTimer invalidate]; self.breakTimer = nil;
    self.focusEndDate = nil;
    self.breakStartDate = nil;
    [self.panel orderOut:nil];
    self.state = StateIdle;
    [self openSettings];
}

#pragma mark - 浮窗管理
- (void)ensurePanel {
    if (self.panel) return;
    InputPanel *p = [[InputPanel alloc] initWithContentRect:NSMakeRect(0, 0, 260, 136)
                                            styleMask:(NSWindowStyleMaskNonactivatingPanel |
                                                       NSWindowStyleMaskBorderless)
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
    p.level = NSFloatingWindowLevel;
    p.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                           NSWindowCollectionBehaviorFullScreenAuxiliary |
                           NSWindowCollectionBehaviorStationary;
    p.movableByWindowBackground = YES;
    p.opaque = NO;
    p.backgroundColor = [NSColor clearColor];
    p.hasShadow = YES;
    // 允许该浮窗在需要输入时成为 key window（补时输入框必需）
    [p setBecomesKeyOnlyIfNeeded:NO];
    NSScreen *screen = [NSScreen mainScreen];
    if (screen) {
        NSRect f = screen.visibleFrame;
        [p setFrameOrigin:NSMakePoint(NSMidX(f) - 130, NSMaxY(f) - NSHeight(f) * 0.35)];
    } else {
        [p center];
    }
    self.panel = p;
}

// 统一浮窗容器：圆角背景 + 状态圆点 + 标题（右上角不放关闭按钮，返回设置走菜单栏）
- (NSView *)panelRootWithTitle:(NSString *)title
                       dotColor:(NSColor *)dotColor {
    return [self panelRootWithTitle:title dotColor:dotColor height:136];
}

// 可指定高度的浮窗容器：圆点与标题锚定在顶部（距顶偏移与 136 高时一致）
- (NSView *)panelRootWithTitle:(NSString *)title
                       dotColor:(NSColor *)dotColor
                         height:(CGFloat)height {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 260, height)];
    root.wantsLayer = YES;
    root.layer.cornerRadius = 18;
    root.layer.masksToBounds = YES;
    root.layer.backgroundColor = [NSColor windowBackgroundColor].CGColor;
    root.layer.borderWidth = 1;
    root.layer.borderColor = [NSColor separatorColor].CGColor;

    // 状态指示圆点（左内边距 20，距顶 22）
    NSView *dot = [[NSView alloc] initWithFrame:NSMakeRect(20, height - 30, 8, 8)];
    dot.wantsLayer = YES;
    dot.layer.cornerRadius = 4;
    dot.layer.backgroundColor = dotColor.CGColor;
    [root addSubview:dot];

    // 标题（不贴边，距左 34，距顶 17）
    NSTextField *cap = [self labelWithText:title
                                     frame:NSMakeRect(34, height - 33, 206, 16)
                                      font:[NSFont systemFontOfSize:12 weight:NSFontWeightMedium]
                                     color:[NSColor secondaryLabelColor]];
    [root addSubview:cap];

    return root;
}

// 根据状态重建浮窗内容（保持浮窗位置不变）
- (void)applyState:(AppState)state {
    self.state = state;
    [self ensurePanel];
    NSView *root = nil;

    switch (state) {
        case StateFocus: {
            root = [self panelRootWithTitle:@"专注中" dotColor:[self accentBlue]];
            NSTextField *t = [self labelWithText:@"--:--"
                                            frame:NSMakeRect(0, 46, 260, 54)
                                             font:[NSFont monospacedDigitSystemFontOfSize:42
                                                                                   weight:NSFontWeightMedium]
                                            color:[NSColor labelColor]];
            t.alignment = NSTextAlignmentCenter;
            [root addSubview:t];
            self.timeLabel = t;
            // 进度条：轨道 + 填充
            NSView *track = [[NSView alloc] initWithFrame:NSMakeRect(22, 28, 216, 4)];
            track.wantsLayer = YES;
            track.layer.cornerRadius = 2;
            track.layer.backgroundColor = [NSColor separatorColor].CGColor;
            [root addSubview:track];
            NSView *fill = [[NSView alloc] initWithFrame:NSMakeRect(22, 28, 0, 4)];
            fill.wantsLayer = YES;
            fill.layer.cornerRadius = 2;
            fill.layer.backgroundColor = [self accentBlue].CGColor;
            [root addSubview:fill];
            self.progressFill = fill;
            break;
        }
        case StateChoice: {
            root = [self panelRootWithTitle:@"时间到" dotColor:[self alertRed]];
            NSTextField *t = [self labelWithText:@"00:00"
                                            frame:NSMakeRect(0, 48, 260, 48)
                                             font:[NSFont monospacedDigitSystemFontOfSize:38
                                                                                   weight:NSFontWeightMedium]
                                            color:[self alertRed]];
            t.alignment = NSTextAlignmentCenter;
            [root addSubview:t];
            self.timeLabel = t;
            NSButton *ext = [self buttonWithTitle:@"补时" frame:NSMakeRect(24, 14, 100, 34)
                                            action:@selector(chooseExtend) tag:0];
            [self stylePrimaryButton:ext];
            [root addSubview:ext];
            NSButton *end = [self buttonWithTitle:@"结束" frame:NSMakeRect(136, 14, 100, 34)
                                            action:@selector(goRating) tag:0];
            [self styleSecondaryButton:end];
            [root addSubview:end];
            break;
        }
        case StateExtend: {
            root = [self panelRootWithTitle:@"补时多久？" dotColor:[self accentBlue]];
            NSTextField *hint = [self labelWithText:@"补时机会仅有一次"
                                              frame:NSMakeRect(0, 88, 260, 12)
                                               font:[NSFont systemFontOfSize:10]
                                              color:[NSColor secondaryLabelColor]];
            hint.alignment = NSTextAlignmentCenter;
            [root addSubview:hint];
            NSButton *b5 = [self buttonWithTitle:@"+5 分" frame:NSMakeRect(20, 54, 68, 30)
                                          action:@selector(extendFromSender:) tag:5];
            NSButton *b10 = [self buttonWithTitle:@"+10 分" frame:NSMakeRect(96, 54, 68, 30)
                                          action:@selector(extendFromSender:) tag:10];
            NSButton *b15 = [self buttonWithTitle:@"+15 分" frame:NSMakeRect(172, 54, 68, 30)
                                          action:@selector(extendFromSender:) tag:15];
            [self styleSecondaryButton:b5];
            [self styleSecondaryButton:b10];
            [self styleSecondaryButton:b15];
            [root addSubview:b5];
            [root addSubview:b10];
            [root addSubview:b15];
            // 自定义加时输入框（可编辑、带边框，明确可输入）
            NSTextField *custom = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 14, 62, 28)];
            custom.placeholderString = @"自定";
            custom.font = [NSFont systemFontOfSize:13];
            custom.alignment = NSTextAlignmentCenter;
            custom.bezeled = YES;
            custom.drawsBackground = YES;
            custom.backgroundColor = [NSColor controlBackgroundColor];
            custom.tag = 9;
            [root addSubview:custom];
            [root addSubview:[self labelWithText:@"分钟"
                                           frame:NSMakeRect(85, 18, 36, 18)
                                            font:[NSFont systemFontOfSize:11]
                                           color:[NSColor secondaryLabelColor]]];
            NSButton *add = [self buttonWithTitle:@"加时" frame:NSMakeRect(126, 14, 114, 28)
                                           action:@selector(extendCustom) tag:0];
            [self stylePrimaryButton:add];
            [root addSubview:add];
            // 返回选择界面（小字按钮，放右上）
            NSButton *back = [self buttonWithTitle:@"返回" frame:NSMakeRect(204, 86, 44, 18)
                                            action:@selector(cancelExtend) tag:0];
            [[back cell] setBezeled:NO];
            [[back cell] setBordered:NO];
            [[back cell] setFocusRingType:NSFocusRingTypeNone];
            NSAttributedString *backTitle = [[NSAttributedString alloc] initWithString:@"返回"
                attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:10],
                             NSForegroundColorAttributeName: [NSColor secondaryLabelColor]}];
            back.attributedTitle = backTitle;
            [root addSubview:back];
            break;
        }
        case StateRating: {
            root = [self panelRootWithTitle:@"给本次专注打分" dotColor:[self accentBlue]];
            // 副标题下移，与标题拉开距离，不再重叠
            NSTextField *sub = [self labelWithText:@"1 = 很不专注    5 = 非常专注"
                                             frame:NSMakeRect(0, 84, 260, 14)
                                              font:[NSFont systemFontOfSize:11]
                                             color:[NSColor secondaryLabelColor]];
            sub.alignment = NSTextAlignmentCenter;
            [root addSubview:sub];
            for (int i = 1; i <= 5; i++) {
                NSButton *b = [self buttonWithTitle:[NSString stringWithFormat:@"%d", i]
                                              frame:NSMakeRect(16 + (i - 1) * 46, 26, 38, 38)
                                             action:@selector(rateFromSender:) tag:i];
                [self styleSecondaryButton:b];
                NSAttributedString *num = [[NSAttributedString alloc] initWithString:@(i).stringValue
                    attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:17 weight:NSFontWeightMedium],
                                 NSForegroundColorAttributeName: [NSColor labelColor]}];
                b.attributedTitle = num;
                [root addSubview:b];
            }
            break;
        }
        case StateBreak: {
            // 收起时 260x136；展开统计后向下延伸（顶部位置保持不变）
            CGFloat H = self.statsExpanded ? 268 : 136;
            root = [self panelRootWithTitle:@"休息中" dotColor:[self accentGreen] height:H];

            // 右上角统计展开/收起标记（默认收起）
            NSButton *toggle = [self buttonWithTitle:(self.statsExpanded ? @"收起 ▴" : @"统计 ▾")
                                               frame:NSMakeRect(200, H - 36, 46, 22)
                                              action:@selector(toggleStats)
                                                 tag:0];
            [self styleLinkButton:toggle];
            [root addSubview:toggle];

            NSTextField *t = [self labelWithText:@"00:00"
                                            frame:NSMakeRect(0, H - 90, 260, 54)
                                             font:[NSFont monospacedDigitSystemFontOfSize:42
                                                                                   weight:NSFontWeightMedium]
                                            color:[NSColor labelColor]];
            t.alignment = NSTextAlignmentCenter;
            [root addSubview:t];
            self.timeLabel = t;

            NSButton *again = [self buttonWithTitle:@"重新学习"
                                              frame:NSMakeRect(60, H - 128, 140, 30)
                                             action:@selector(restartStudy)
                                                tag:0];
            [self stylePrimaryButton:again];
            [root addSubview:again];

            if (self.statsExpanded) {
                // 分隔线
                NSView *sep = [[NSView alloc] initWithFrame:NSMakeRect(22, H - 142, 216, 1)];
                sep.wantsLayer = YES;
                sep.layer.backgroundColor = [NSColor separatorColor].CGColor;
                [root addSubview:sep];

                // 今日 / 本周 / 本月专注时长（含次数）
                NSArray<NSString *> *titles = @[@"今日专注", @"本周专注", @"本月专注"];
                NSArray<NSString *> *values = [self statsRowValues];
                for (NSUInteger i = 0; i < titles.count; i++) {
                    CGFloat y = H - 172 - (CGFloat)i * 34;
                    NSTextField *name = [self labelWithText:titles[i]
                                                      frame:NSMakeRect(22, y + 4, 74, 18)
                                                       font:[NSFont systemFontOfSize:12]
                                                      color:[NSColor secondaryLabelColor]];
                    [root addSubview:name];
                    NSTextField *val = [self labelWithText:values[i]
                                                     frame:NSMakeRect(98, y, 140, 24)
                                                      font:[NSFont monospacedDigitSystemFontOfSize:13
                                                                                            weight:NSFontWeightMedium]
                                                     color:[NSColor labelColor]];
                    val.alignment = NSTextAlignmentRight;
                    [root addSubview:val];
                }
            }
            break;
        }
        case StateIdle:
            break;
    }

    if (root) {
        // 先按内容高度调整窗口尺寸（如休息态展开统计）：顶部位置固定，向下伸缩；
        // 再赋 contentView，因为 setContentView 会把内容视图 frame 改成窗口当前内容大小
        CGFloat targetH = root.frame.size.height;
        NSRect f = self.panel.frame;
        if (fabs(f.size.height - targetH) > 0.5 || fabs(f.size.width - 260.0) > 0.5) {
            NSRect nf = NSMakeRect(f.origin.x, NSMaxY(f) - targetH, 260, targetH);
            [self.panel setFrame:nf display:NO];
        }
        self.panel.contentView = root;
        root.frame = NSMakeRect(0, 0, 260, targetH);
        [self.panel orderFrontRegardless];
        // 补时界面：让浮窗成为 key window 并把键盘焦点交给输入框，否则无法输入。
        // 次按钮样式统一后，其他状态不主动抢焦点。
        if (state == StateExtend) {
            [NSApp activateIgnoringOtherApps:YES];
            [self.panel makeKeyWindow];
            // 延迟一帧设置焦点，等 app 激活完成后再抢，更可靠
            [self performSelector:@selector(focusCustomInput) withObject:nil afterDelay:0.05];
        }
    }
}

#pragma mark - 专注流程
- (void)startCountdown {
    // 下一次开始：休息时间重置
    [self resetBreak];

    NSTextField *fi = (NSTextField *)[self.settingsWindow.contentView viewWithTag:1];
    double fm = fi.stringValue.doubleValue;
    self.focusMinutes = fm > 0 ? fm : 45;
    self.focusTotalSeconds = self.focusMinutes * 60.0;
    self.extraTimeUsed = NO;
    // 本轮专注累计秒数：初始时长，补时会再往上加
    self.focusAccumulatedSeconds = self.focusTotalSeconds;
    self.focusRecorded = NO;

    self.focusEndDate = [NSDate dateWithTimeIntervalSinceNow:self.focusTotalSeconds];
    [self.settingsWindow orderOut:nil];
    [self applyState:StateFocus];
    [self updateFocus];

    [self.focusTimer invalidate];
    self.focusTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                       target:self
                                                     selector:@selector(updateFocus)
                                                     userInfo:nil
                                                      repeats:YES];
}

- (void)updateFocus {
    if (!self.focusEndDate) return;
    NSTimeInterval remaining = [self.focusEndDate timeIntervalSinceNow];
    if (remaining <= 0) {
        [self focusTimeUp];
        return;
    }
    int total = (int)ceil(remaining);
    self.timeLabel.stringValue = [NSString stringWithFormat:@"%02d:%02d", total / 60, total % 60];
    // 进度条
    if (self.progressFill && self.focusTotalSeconds > 0) {
        double ratio = (self.focusTotalSeconds - remaining) / self.focusTotalSeconds;
        if (ratio < 0) ratio = 0;
        if (ratio > 1) ratio = 1;
        NSRect f = self.progressFill.frame;
        f.size.width = 216.0 * ratio;
        [self.progressFill setFrame:f];
    }
}

- (void)focusTimeUp {
    [self.focusTimer invalidate];
    self.focusTimer = nil;
    self.focusEndDate = nil;
    // 休息从"倒计时归零"这一刻开始算：之后用户在选择/打分界面停留的时间也计入休息。
    // 若随后补时，extendByMinutes 会清空这个起点，专注继续。
    self.breakStartDate = [NSDate date];
    [[NSSound soundNamed:@"Glass"] play];
    if (!self.extraTimeUsed) {
        [self applyState:StateChoice];   // 第一次到点：补时 / 结束
    } else {
        [self goRating];              // 补时已用：直接打分
    }
}

- (void)chooseExtend {
    [self applyState:StateExtend];
}

// 补时界面：把键盘焦点交给自定义输入框
- (void)focusCustomInput {
    if (self.state != StateExtend) return;
    [NSApp activateIgnoringOtherApps:YES];
    [self.panel makeKeyWindow];
    NSTextField *tf = (NSTextField *)[self.panel.contentView viewWithTag:9];
    if (tf) {
        [self.panel makeFirstResponder:tf];
        [tf selectText:nil];
    }
}

- (void)cancelExtend {
    [self applyState:StateChoice];
}

- (void)extendFromSender:(NSButton *)sender {
    [self extendByMinutes:sender.tag];
}

// 自定义加时：读取输入框的分钟数
- (void)extendCustom {
    NSTextField *tf = (NSTextField *)[self.panel.contentView viewWithTag:9];
    double minutes = tf ? tf.stringValue.doubleValue : 0;
    if (minutes <= 0) minutes = 5;   // 非法输入回退到 5 分钟
    [self extendByMinutes:(NSInteger)minutes];
}

// 加时公共逻辑
- (void)extendByMinutes:(NSInteger)minutes {
    if (minutes <= 0) minutes = 5;
    self.extraTimeUsed = YES;
    // 补时 = 专注继续，作废刚才到点时记录的休息起点
    self.breakStartDate = nil;
    self.focusTotalSeconds = minutes * 60.0;
    self.focusAccumulatedSeconds += minutes * 60.0;
    self.focusEndDate = [NSDate dateWithTimeIntervalSinceNow:self.focusTotalSeconds];
    [self applyState:StateFocus];
    [self updateFocus];
    [self.focusTimer invalidate];
    self.focusTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                       target:self
                                                     selector:@selector(updateFocus)
                                                     userInfo:nil
                                                      repeats:YES];
}

#pragma mark - 打分
- (void)goRating {
    // 本轮专注到此结束，写入统计（同一轮只记一次）
    [self recordFocusSession];
    [self.focusTimer invalidate]; self.focusTimer = nil;
    self.focusEndDate = nil;
    [self applyState:StateRating];
}

- (void)rateFromSender:(NSButton *)sender {
    NSInteger score = sender.tag;
    NSMutableArray *ratings = [NSMutableArray arrayWithArray:
        [[NSUserDefaults standardUserDefaults] arrayForKey:@"countdown_ratings"]];
    [ratings addObject:@(score)];
    [[NSUserDefaults standardUserDefaults] setObject:ratings forKey:@"countdown_ratings"];
    [self startBreak];
}

#pragma mark - 休息流程（正计时：从 0 开始往上计）
- (void)startBreak {
    [self.breakTimer invalidate];
    // 每次进入休息，统计面板默认收起
    self.statsExpanded = NO;
    // 起点已在专注到点时记录；这里仅兜底（正常流程不会触发）
    if (!self.breakStartDate) self.breakStartDate = [NSDate date];
    [self applyState:StateBreak];
    [self updateBreak];
    self.breakTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                       target:self
                                                     selector:@selector(updateBreak)
                                                     userInfo:nil
                                                      repeats:YES];
}

// 休息时长格式化：默认分秒，满 1 小时显示时分秒，满 1 天显示“N天 HH:MM:SS”
- (NSString *)formatElapsed:(int)total {
    int days = total / 86400;
    int hours = (total % 86400) / 3600;
    int mins = (total % 3600) / 60;
    int secs = total % 60;
    if (days > 0) {
        return [NSString stringWithFormat:@"%d天 %02d:%02d:%02d", days, hours, mins, secs];
    } else if (hours > 0) {
        return [NSString stringWithFormat:@"%02d:%02d:%02d", hours, mins, secs];
    } else {
        return [NSString stringWithFormat:@"%02d:%02d", mins, secs];
    }
}

- (void)updateBreak {
    if (!self.breakStartDate) return;
    NSTimeInterval elapsed = -[self.breakStartDate timeIntervalSinceNow];
    if (elapsed < 0) elapsed = 0;
    int total = (int)floor(elapsed);
    NSString *text = [self formatElapsed:total];
    // 文本越长字号越小，避免超出浮窗宽度
    CGFloat size = 42;
    if (text.length > 10) size = 26;       // N天 HH:MM:SS
    else if (text.length > 8) size = 30;   // H:MM:SS
    else if (text.length > 5) size = 36;   // HH:MM:SS
    self.timeLabel.font = [NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightMedium];
    self.timeLabel.stringValue = text;
}

// 休息态「重新学习」：打开时长设置界面重新选时长；
// 休息正计时与浮窗继续保持显示，直到用户点「开始」进入下一轮倒计时（startCountdown 会重置休息计时）
- (void)restartStudy {
    [self openSettings];
}

#pragma mark - 统计（专注时长：天 / 周 / 月）
// 休息态右上角「统计 ▾ / 收起 ▴」切换
- (void)toggleStats {
    self.statsExpanded = !self.statsExpanded;
    [self applyState:StateBreak];
    [self updateBreak]; // 重建浮窗后立即刷新一次时间，避免短暂显示 00:00
}

// 读取已保存的专注记录：[{ t: 结束时间戳, s: 专注秒数 }]
- (NSArray<NSDictionary *> *)focusRecords {
    NSArray *a = [[NSUserDefaults standardUserDefaults] arrayForKey:@"focus_records"];
    return a ?: @[];
}

// 写入一条专注记录（同一轮只记一次；不足 1 分钟的不计入）
- (void)recordFocusSession {
    if (self.focusRecorded) return;
    if (self.focusAccumulatedSeconds < 60) return;
    self.focusRecorded = YES;
    NSMutableArray *arr = [NSMutableArray arrayWithArray:[self focusRecords]];
    [arr addObject:@{@"t": @([[NSDate date] timeIntervalSince1970]),
                     @"s": @(self.focusAccumulatedSeconds)}];
    [[NSUserDefaults standardUserDefaults] setObject:arr forKey:@"focus_records"];
}

// 时长简写：1h 25m / 45m / <1m
- (NSString *)formatDurationShort:(double)seconds {
    if (seconds <= 0) return @"0m";
    long totalMin = (long)(seconds / 60.0);
    if (totalMin < 1) return @"<1m";
    long h = totalMin / 60;
    long m = totalMin % 60;
    if (h > 0) return [NSString stringWithFormat:@"%ldh %02ldm", h, m];
    return [NSString stringWithFormat:@"%ldm", m];
}

// 今日 / 本周 / 本月 三行文案（专注时长 + 次数）；一周从周一开始
- (NSArray<NSString *> *)statsRowValues {
    NSDate *now = [NSDate date];
    NSCalendar *cal = [[NSCalendar currentCalendar] copy];
    cal.firstWeekday = 2; // 周一作为一周的第一天
    NSDate *dayStart = [cal startOfDayForDate:now];
    NSDate *weekStart = nil;
    NSDate *monthStart = nil;
    [cal rangeOfUnit:NSCalendarUnitWeekOfYear startDate:&weekStart interval:NULL forDate:now];
    [cal rangeOfUnit:NSCalendarUnitMonth startDate:&monthStart interval:NULL forDate:now];

    double daySec = 0, weekSec = 0, monthSec = 0;
    NSInteger dayCnt = 0, weekCnt = 0, monthCnt = 0;
    for (NSDictionary *r in [self focusRecords]) {
        double sec = [r[@"s"] doubleValue];
        if (sec <= 0) continue;
        NSDate *d = [NSDate dateWithTimeIntervalSince1970:[r[@"t"] doubleValue]];
        if ([d compare:dayStart] != NSOrderedAscending)   { daySec += sec;   dayCnt++; }
        if ([d compare:weekStart] != NSOrderedAscending)  { weekSec += sec;  weekCnt++; }
        if ([d compare:monthStart] != NSOrderedAscending) { monthSec += sec; monthCnt++; }
    }
    return @[
        [NSString stringWithFormat:@"%@ · %ld 次", [self formatDurationShort:daySec], (long)dayCnt],
        [NSString stringWithFormat:@"%@ · %ld 次", [self formatDurationShort:weekSec], (long)weekCnt],
        [NSString stringWithFormat:@"%@ · %ld 次", [self formatDurationShort:monthSec], (long)monthCnt]
    ];
}

// 下一次开始时调用：休息计时重置为 0
- (void)resetBreak {
    [self.breakTimer invalidate];
    self.breakTimer = nil;
    self.breakStartDate = nil;
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        gDelegate = [[AppDelegate alloc] init];
        [app setDelegate:gDelegate];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        [app run];
    }
    return 0;
}
