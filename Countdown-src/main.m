#import <AppKit/AppKit.h>
#import <math.h>

// 可成为 key window 的浮窗：NSTextField 必须所在 window 是 key window 才能接收键盘输入。
// NonactivatingPanel 默认 canBecomeKeyWindow=NO，导致自定义加时输入框无法输入。
@interface InputPanel : NSPanel
@end
@implementation InputPanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

// 统计折线图：自绘网格、平滑曲线、渐变填充、数据点、横轴标签与 hover tooltip（类似 ECharts 折线图）
@interface StatsChartView : NSView
@property (nonatomic, copy) NSArray<NSNumber *> *values;   // 各时间桶指标值（时长秒 / 次数 / 评分）
@property (nonatomic, copy) NSArray<NSString *> *labels;   // 横轴标签（空串表示不画）
@property (nonatomic, copy) NSArray<NSString *> *details;  // 各时间桶 hover 详情（多行文本）
@property (nonatomic, strong) NSColor *accent;             // 线条/填充主色
@property (nonatomic, copy) NSString *maxLabel;            // 纵轴顶端刻度文案
@property (nonatomic, assign) double yFloor;               // 纵轴最小量程（时长 60s / 次数 2 / 评分 5）
@property (nonatomic, assign) NSInteger hoverIndex;        // 当前 hover 的桶下标，-1 为无
@end

@implementation StatsChartView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _hoverIndex = -1;
        _yFloor = 60.0;
        NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:NSZeroRect
            options:(NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved |
                     NSTrackingActiveAlways | NSTrackingInVisibleRect)
              owner:self userInfo:nil];
        [self addTrackingArea:area];
    }
    return self;
}

// 由鼠标位置换算最近的数据点下标
- (NSInteger)indexAtPoint:(NSPoint)p {
    NSUInteger n = MIN(self.values.count, (NSUInteger)64);
    if (n == 0) return -1;
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    NSRect plot = NSMakeRect(4, 16, w - 8, h - 32);
    if (p.x < NSMinX(plot) - 8 || p.x > NSMaxX(plot) + 8 ||
        p.y < NSMinY(plot) - 8 || p.y > NSMaxY(plot) + 8) return -1;
    if (n == 1) return 0;
    CGFloat step = plot.size.width / (CGFloat)(n - 1);
    NSInteger idx = (NSInteger)round((p.x - NSMinX(plot)) / step);
    return MAX(0, MIN((NSInteger)n - 1, idx));
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
    NSInteger idx = [self indexAtPoint:p];
    if (idx != self.hoverIndex) {
        self.hoverIndex = idx;
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseExited:(NSEvent *)event {
    if (self.hoverIndex != -1) {
        self.hoverIndex = -1;
        [self setNeedsDisplay:YES];
    }
}

// Catmull-Rom 样条转三次贝塞尔：曲线穿过每个数据点（与 ECharts smooth 折线一致）
static void StatsAddSmoothSegment(NSBezierPath *path, NSPoint p0, NSPoint p1, NSPoint p2, NSPoint p3,
                                  CGFloat minY, CGFloat maxY) {
    NSPoint c1 = NSMakePoint(p1.x + (p2.x - p0.x) / 6.0, p1.y + (p2.y - p0.y) / 6.0);
    NSPoint c2 = NSMakePoint(p2.x - (p3.x - p1.x) / 6.0, p2.y - (p3.y - p1.y) / 6.0);
    // 控制点纵坐标夹在绘图区内，避免样条在峰值/零值处过冲出上下边界
    c1.y = MAX(minY, MIN(maxY, c1.y));
    c2.y = MAX(minY, MIN(maxY, c2.y));
    [path curveToPoint:p2 controlPoint1:c1 controlPoint2:c2];
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSUInteger n = self.values.count;
    if (n == 0) return;
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    CGFloat padL = 4, padR = 4, padT = 16, padB = 16;
    NSRect plot = NSMakeRect(padL, padB, w - padL - padR, h - padT - padB);
    if (plot.size.width <= 4 || plot.size.height <= 4) return;

    double maxV = 0;
    for (NSNumber *v in self.values) maxV = MAX(maxV, v.doubleValue);
    // 顶部留 18% 余量，避免峰值贴边；按指标使用最小量程
    double floorV = self.yFloor > 0 ? self.yFloor : 60.0;
    double yMax = maxV > 0 ? maxV * 1.18 : floorV;
    if (yMax < floorV) yMax = floorV;

    // 横向网格线（中线、顶线，虚线）
    NSColor *grid = [[NSColor separatorColor] colorWithAlphaComponent:0.55];
    for (int k = 1; k <= 2; k++) {
        CGFloat gy = NSMinY(plot) + plot.size.height * k / 2.0;
        NSBezierPath *g = [NSBezierPath bezierPath];
        [g moveToPoint:NSMakePoint(NSMinX(plot), gy)];
        [g lineToPoint:NSMakePoint(NSMaxX(plot), gy)];
        g.lineWidth = 1;
        CGFloat dash[2] = {3, 3};
        [g setLineDash:dash count:2 phase:0];
        [grid setStroke];
        [g stroke];
    }
    // 基线
    NSBezierPath *base = [NSBezierPath bezierPath];
    [base moveToPoint:NSMakePoint(NSMinX(plot), NSMinY(plot))];
    [base lineToPoint:NSMakePoint(NSMaxX(plot), NSMinY(plot))];
    base.lineWidth = 1;
    [[NSColor separatorColor] setStroke];
    [base stroke];

    // 数据点坐标
    NSUInteger cnt = MIN(n, (NSUInteger)64);
    NSPoint pts[64];
    for (NSUInteger i = 0; i < cnt; i++) {
        CGFloat x = cnt == 1 ? NSMidX(plot)
                            : NSMinX(plot) + plot.size.width * (CGFloat)i / (CGFloat)(cnt - 1);
        double v = MIN(self.values[i].doubleValue, yMax);
        CGFloat y = NSMinY(plot) + plot.size.height * (CGFloat)(v / yMax);
        pts[i] = NSMakePoint(x, y);
    }

    // 平滑折线路径：相邻点中点做衔接，原始点做控制点
    if (cnt >= 2) {
        NSBezierPath *line = [NSBezierPath bezierPath];
        [line moveToPoint:pts[0]];
        for (NSUInteger i = 0; i + 1 < cnt; i++) {
            NSPoint p0 = (i == 0) ? pts[0] : pts[i - 1];
            NSPoint p1 = pts[i];
            NSPoint p2 = pts[i + 1];
            NSPoint p3 = (i + 2 < cnt) ? pts[i + 2] : pts[cnt - 1];
            StatsAddSmoothSegment(line, p0, p1, p2, p3, NSMinY(plot), NSMaxY(plot));
        }

        // 线下渐变填充
        NSBezierPath *fill = [line copy];
        [fill lineToPoint:NSMakePoint(pts[cnt-1].x, NSMinY(plot))];
        [fill lineToPoint:NSMakePoint(pts[0].x, NSMinY(plot))];
        [fill closePath];
        NSGradient *grad = [[NSGradient alloc]
            initWithStartingColor:[self.accent colorWithAlphaComponent:0.26]
                      endingColor:[self.accent colorWithAlphaComponent:0.02]];
        [grad drawInBezierPath:fill angle:-90];

        // 折线
        line.lineWidth = 2.0;
        line.lineJoinStyle = NSLineJoinStyleRound;
        line.lineCapStyle = NSLineCapStyleRound;
        [self.accent setStroke];
        [line stroke];
    }

    // 数据点：非零值画小圆点，峰值点加白圈放大（ECharts emphasis 风格）
    for (NSUInteger i = 0; i < cnt; i++) {
        double v = self.values[i].doubleValue;
        if (v <= 0) continue;
        if (maxV > 0 && v >= maxV - 0.001) {
            NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:
                NSMakeRect(pts[i].x - 5.0, pts[i].y - 5.0, 10.0, 10.0)];
            [[NSColor windowBackgroundColor] setFill];
            [ring fill];
            NSBezierPath *core = [NSBezierPath bezierPathWithOvalInRect:
                NSMakeRect(pts[i].x - 3.2, pts[i].y - 3.2, 6.4, 6.4)];
            [self.accent setFill];
            [core fill];
        } else {
            NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:
                NSMakeRect(pts[i].x - 2.2, pts[i].y - 2.2, 4.4, 4.4)];
            [self.accent setFill];
            [dot fill];
        }
    }

    // 纵轴顶端刻度
    if (self.maxLabel.length > 0) {
        NSDictionary *attrs = @{NSFontAttributeName: [NSFont systemFontOfSize:9 weight:NSFontWeightMedium],
                                NSForegroundColorAttributeName: [NSColor tertiaryLabelColor]};
        [self.maxLabel drawAtPoint:NSMakePoint(NSMinX(plot) + 1, NSMaxY(plot) + 1) withAttributes:attrs];
    }

    // 横轴标签
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.alignment = NSTextAlignmentCenter;
    NSDictionary *lattrs = @{NSFontAttributeName: [NSFont systemFontOfSize:9],
                             NSForegroundColorAttributeName: [NSColor tertiaryLabelColor],
                             NSParagraphStyleAttributeName: ps};
    for (NSUInteger i = 0; i < cnt && i < self.labels.count; i++) {
        NSString *s = self.labels[i];
        if (s.length == 0) continue;
        CGFloat cx = MAX(14.0, MIN(w - 14.0, pts[i].x));
        [s drawInRect:NSMakeRect(cx - 16.0, NSMinY(plot) - 14.0, 32.0, 12.0) withAttributes:lattrs];
    }

    // hover：竖向指示线 + 高亮数据点 + 详情气泡（类似 ECharts tooltip）
    if (self.hoverIndex >= 0 && (NSUInteger)self.hoverIndex < cnt) {
        NSUInteger hi = (NSUInteger)self.hoverIndex;
        NSPoint hp = pts[hi];
        NSBezierPath *vline = [NSBezierPath bezierPath];
        [vline moveToPoint:NSMakePoint(hp.x, NSMinY(plot))];
        [vline lineToPoint:NSMakePoint(hp.x, NSMaxY(plot))];
        vline.lineWidth = 1;
        CGFloat dash[2] = {3, 3};
        [vline setLineDash:dash count:2 phase:0];
        [[self.accent colorWithAlphaComponent:0.55] setStroke];
        [vline stroke];

        NSBezierPath *halo = [NSBezierPath bezierPathWithOvalInRect:
            NSMakeRect(hp.x - 6, hp.y - 6, 12, 12)];
        [[self.accent colorWithAlphaComponent:0.22] setFill];
        [halo fill];
        NSBezierPath *core = [NSBezierPath bezierPathWithOvalInRect:
            NSMakeRect(hp.x - 3.2, hp.y - 3.2, 6.4, 6.4)];
        [[NSColor windowBackgroundColor] setFill];
        [core fill];
        [self.accent setStroke];
        core.lineWidth = 2;
        [core stroke];

        if (hi < self.details.count) {
            NSArray<NSString *> *lines = [self.details[hi] componentsSeparatedByString:@"\n"];
            NSFont *titleFont = [NSFont systemFontOfSize:10 weight:NSFontWeightSemibold];
            NSFont *bodyFont = [NSFont systemFontOfSize:10];
            CGFloat lineH = 13.5, padX = 8, padY = 6;
            CGFloat maxTextW = 0;
            for (NSUInteger k = 0; k < lines.count; k++) {
                NSFont *f = (k == 0) ? titleFont : bodyFont;
                maxTextW = MAX(maxTextW, [lines[k] sizeWithAttributes:@{NSFontAttributeName: f}].width);
            }
            CGFloat boxW = MIN(w - 6, maxTextW + padX * 2);
            CGFloat boxH = lines.count * lineH + padY * 2 - 2;
            // 横向优先放右侧，越界则左侧；纵向优先放上方，越界则下方
            CGFloat bx = hp.x + 10;
            if (bx + boxW > w - 3) bx = hp.x - 10 - boxW;
            bx = MAX(3, MIN(w - boxW - 3, bx));
            CGFloat by = hp.y + 10;
            if (by + boxH > h - 3) by = hp.y - 10 - boxH;
            by = MAX(3, MIN(h - boxH - 3, by));
            NSRect box = NSMakeRect(bx, by, boxW, boxH);
            NSBezierPath *bubble = [NSBezierPath bezierPathWithRoundedRect:box xRadius:6 yRadius:6];
            [[[NSColor windowBackgroundColor] colorWithAlphaComponent:0.97] setFill];
            [bubble fill];
            [[NSColor separatorColor] setStroke];
            bubble.lineWidth = 1;
            [bubble stroke];
            for (NSUInteger k = 0; k < lines.count; k++) {
                NSDictionary *a = @{NSFontAttributeName: (k == 0) ? titleFont : bodyFont,
                                    NSForegroundColorAttributeName: (k == 0) ? [NSColor labelColor]
                                                                             : [NSColor secondaryLabelColor]};
                CGFloat ty = NSMaxY(box) - padY - (k + 1) * lineH + 1;
                [lines[k] drawAtPoint:NSMakePoint(box.origin.x + padX, ty) withAttributes:a];
            }
        }
    }
}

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
@property (nonatomic, assign) NSInteger statsTab;                 // 统计 tab：0 日 / 1 周 / 2 月
@property (nonatomic, assign) NSInteger statsMetric;              // 纵轴指标：0 时长 / 1 次数 / 2 评分
@property (nonatomic, strong) NSDate *statsAnchorDate;            // 统计筛选基准日期（默认今天）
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
    // 默认启动即显示休息中浮窗（正计时从 0 开始，统计默认收起）；
    // 无专注记录时按钮为「开始学习」，有过记录后为「重新学习」；
    // 点击按钮或菜单栏 ⏱ →「设置…」再开始一轮专注
    [NSApp activateIgnoringOtherApps:YES];
    [self startBreak];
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
        // 贴近屏幕右上角：距右边缘 24pt，距菜单栏下沿 24pt
        [p setFrameOrigin:NSMakePoint(NSMaxX(f) - 24 - NSWidth(p.frame),
                                      NSMaxY(f) - 24 - NSHeight(p.frame))];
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
    return [self panelRootWithTitle:title dotColor:dotColor width:260 height:height];
}

// 可指定宽高的浮窗容器（展开统计时加宽）
- (NSView *)panelRootWithTitle:(NSString *)title
                       dotColor:(NSColor *)dotColor
                          width:(CGFloat)width
                         height:(CGFloat)height {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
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
                                     frame:NSMakeRect(34, height - 33, width - 120, 16)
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
            // 收起时 260x136；展开统计后加宽到 320、加高到 462（右上角锚定，向左侧/下方伸缩）
            CGFloat W = self.statsExpanded ? 320 : 260;
            CGFloat H = self.statsExpanded ? 462 : 136;
            root = [self panelRootWithTitle:@"休息中" dotColor:[self accentGreen] width:W height:H];

            // 右上角统计展开/收起标记（默认收起）
            NSButton *toggle = [self buttonWithTitle:(self.statsExpanded ? @"收起 ▴" : @"统计 ▾")
                                               frame:NSMakeRect(W - 60, H - 36, 46, 22)
                                              action:@selector(toggleStats)
                                                 tag:0];
            [self styleLinkButton:toggle];
            [root addSubview:toggle];

            NSTextField *t = [self labelWithText:@"00:00"
                                            frame:NSMakeRect(0, H - 90, W, 54)
                                             font:[NSFont monospacedDigitSystemFontOfSize:42
                                                                                   weight:NSFontWeightMedium]
                                            color:[NSColor labelColor]];
            t.alignment = NSTextAlignmentCenter;
            [root addSubview:t];
            self.timeLabel = t;

            // 首次启动（尚无专注记录）显示「开始学习」，有过专注记录后显示「重新学习」
            NSString *studyTitle = [self focusRecords].count > 0 ? @"重新学习" : @"开始学习";
            NSButton *again = [self buttonWithTitle:studyTitle
                                              frame:NSMakeRect((W - 140) / 2.0, H - 128, 140, 30)
                                             action:@selector(restartStudy)
                                                tag:0];
            [self stylePrimaryButton:again];
            [root addSubview:again];

            if (self.statsExpanded) {
                // 分隔线
                NSView *sep = [[NSView alloc] initWithFrame:NSMakeRect(22, H - 142, W - 44, 1)];
                sep.wantsLayer = YES;
                sep.layer.backgroundColor = [NSColor separatorColor].CGColor;
                [root addSubview:sep];

                // 汇总：当前筛选时间段与纵轴指标对应的汇总
                NSDictionary *d = [self statsDataForTab:self.statsTab metric:self.statsMetric];
                [root addSubview:[self labelWithText:d[@"periodTitle"]
                                               frame:NSMakeRect(22, H - 174, 140, 18)
                                                font:[NSFont systemFontOfSize:12]
                                               color:[NSColor secondaryLabelColor]]];
                NSTextField *val = [self labelWithText:d[@"summary"]
                                                 frame:NSMakeRect(W - 22 - 140, H - 178, 140, 22)
                                                  font:[NSFont monospacedDigitSystemFontOfSize:13
                                                                                        weight:NSFontWeightMedium]
                                                 color:[NSColor labelColor]];
                val.alignment = NSTextAlignmentRight;
                [root addSubview:val];

                // 日 / 周 / 月 切换 tab（聚合粒度）
                NSArray<NSString *> *tabTitles = @[@"日", @"周", @"月"];
                CGFloat tabY = H - 210;
                CGFloat segW = (W - 44 - 8) / 3.0;
                for (NSInteger i = 0; i < 3; i++) {
                    NSButton *tab = [self buttonWithTitle:tabTitles[i]
                                                    frame:NSMakeRect(22 + i * (segW + 4), tabY, segW, 26)
                                                   action:@selector(selectStatsTab:)
                                                      tag:i];
                    [self styleStatsTabButton:tab selected:(i == self.statsTab)];
                    [root addSubview:tab];
                }

                // 按年 / 月 / 日筛选时间段，并支持前后翻页与回到今天
                NSCalendar *fc = [[NSCalendar currentCalendar] copy];
                fc.firstWeekday = 2;
                NSDate *anchor = [self statsAnchorOrDefault];
                NSInteger curYear = [fc component:NSCalendarUnitYear fromDate:anchor];
                NSInteger curMonth = [fc component:NSCalendarUnitMonth fromDate:anchor];
                NSInteger curDay = [fc component:NSCalendarUnitDay fromDate:anchor];
                NSInteger daysInCurMonth = [fc rangeOfUnit:NSCalendarUnitDay
                                                   inUnit:NSCalendarUnitMonth
                                                  forDate:anchor].length;
                NSInteger nowYear = [fc component:NSCalendarUnitYear fromDate:[NSDate date]];
                NSInteger firstYear = nowYear - 5;
                for (NSDictionary *r in [self focusRecords]) {
                    NSInteger y = [fc component:NSCalendarUnitYear
                                       fromDate:[NSDate dateWithTimeIntervalSince1970:[r[@"t"] doubleValue]]];
                    if (y < firstYear) firstYear = y;
                }

                CGFloat filterY = H - 242;
                NSPopUpButton *yearPop = [self popupWithFrame:NSMakeRect(22, filterY, 60, 23)
                                                       action:@selector(selectStatsYear:)];
                for (NSInteger y = firstYear; y <= nowYear; y++) {
                    [yearPop addItemWithTitle:[NSString stringWithFormat:@"%ld", (long)y]];
                }
                [yearPop selectItemWithTitle:[NSString stringWithFormat:@"%ld", (long)curYear]];
                [root addSubview:yearPop];

                NSPopUpButton *monthPop = [self popupWithFrame:NSMakeRect(85, filterY, 58, 23)
                                                        action:@selector(selectStatsMonth:)];
                for (NSInteger m = 1; m <= 12; m++) {
                    [monthPop addItemWithTitle:[NSString stringWithFormat:@"%ld月", (long)m]];
                }
                [monthPop selectItemAtIndex:curMonth - 1];
                [root addSubview:monthPop];

                NSPopUpButton *dayPop = [self popupWithFrame:NSMakeRect(146, filterY, 58, 23)
                                                      action:@selector(selectStatsDay:)];
                for (NSInteger dd = 1; dd <= daysInCurMonth; dd++) {
                    [dayPop addItemWithTitle:[NSString stringWithFormat:@"%ld日", (long)dd]];
                }
                [dayPop selectItemAtIndex:MIN(curDay, daysInCurMonth) - 1];
                dayPop.enabled = (self.statsTab != 2); // 月视图按年+月筛选
                [root addSubview:dayPop];

                NSButton *prev = [self buttonWithTitle:@"‹"
                                                 frame:NSMakeRect(207, filterY, 22, 23)
                                                action:@selector(shiftStatsPeriod:)
                                                   tag:-1];
                [self styleStatsTabButton:prev selected:NO];
                [root addSubview:prev];

                NSDateComponents *ac = [fc components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay)
                                              fromDate:anchor];
                NSDateComponents *nc = [fc components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay)
                                              fromDate:[NSDate date]];
                BOOL isToday = (ac.year == nc.year && ac.month == nc.month && ac.day == nc.day);
                NSButton *today = [self buttonWithTitle:@"今天"
                                                  frame:NSMakeRect(232, filterY, 40, 23)
                                                 action:@selector(resetStatsAnchorToToday)
                                                    tag:0];
                [self styleStatsTabButton:today selected:isToday];
                [root addSubview:today];

                NSButton *next = [self buttonWithTitle:@"›"
                                                 frame:NSMakeRect(275, filterY, 22, 23)
                                                action:@selector(shiftStatsPeriod:)
                                                   tag:1];
                [self styleStatsTabButton:next selected:NO];
                [root addSubview:next];

                // 纵轴指标切换：时长 / 次数 / 评分
                NSArray<NSString *> *metricTitles = @[@"时长", @"次数", @"评分"];
                CGFloat metricY = H - 270;
                for (NSInteger i = 0; i < 3; i++) {
                    NSButton *m = [self buttonWithTitle:metricTitles[i]
                                                  frame:NSMakeRect(22 + i * (segW + 4), metricY, segW, 22)
                                                 action:@selector(selectStatsMetric:)
                                                    tag:i];
                    [self styleStatsTabButton:m selected:(i == self.statsMetric)];
                    [root addSubview:m];
                }

                // 折线图（hover 显示对应时间桶详情）
                StatsChartView *chart = [[StatsChartView alloc] initWithFrame:NSMakeRect(18, 46, W - 36, 136)];
                chart.values = d[@"values"];
                chart.labels = d[@"labels"];
                chart.details = d[@"details"];
                chart.accent = [self accentBlue];
                chart.maxLabel = d[@"maxLabel"];
                chart.yFloor = [d[@"yFloor"] doubleValue];
                [root addSubview:chart];

                // 底部峰值说明
                NSTextField *foot = [self labelWithText:d[@"peakText"]
                                                  frame:NSMakeRect(22, 22, W - 44, 14)
                                                   font:[NSFont systemFontOfSize:10.5]
                                                  color:[NSColor secondaryLabelColor]];
                foot.alignment = NSTextAlignmentCenter;
                [root addSubview:foot];
            }
            break;
        }
        case StateIdle:
            break;
    }

    if (root) {
        // 先按内容尺寸调整窗口（如休息态展开统计时加宽加高）：右上角锚定，向左侧/下方伸缩；
        // 再赋 contentView，因为 setContentView 会把内容视图 frame 改成窗口当前内容大小
        CGFloat targetW = root.frame.size.width;
        CGFloat targetH = root.frame.size.height;
        NSRect f = self.panel.frame;
        if (fabs(f.size.height - targetH) > 0.5 || fabs(f.size.width - targetW) > 0.5) {
            NSRect nf = NSMakeRect(NSMaxX(f) - targetW, NSMaxY(f) - targetH, targetW, targetH);
            [self.panel setFrame:nf display:NO];
        }
        self.panel.contentView = root;
        root.frame = NSMakeRect(0, 0, targetW, targetH);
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
    // 把评分关联到刚写入的那条专注记录（兼容旧记录：无 r 字段时按索引兜底）
    NSMutableArray *records = [NSMutableArray arrayWithArray:[self focusRecords]];
    for (NSInteger i = (NSInteger)records.count - 1; i >= 0; i--) {
        if (!records[(NSUInteger)i][@"r"]) {
            NSMutableDictionary *r = [NSMutableDictionary dictionaryWithDictionary:records[(NSUInteger)i]];
            r[@"r"] = @(score);
            records[(NSUInteger)i] = r;
            break;
        }
    }
    [[NSUserDefaults standardUserDefaults] setObject:records forKey:@"focus_records"];
    [self startBreak];
}

#pragma mark - 休息流程（正计时：从 0 开始往上计）
- (void)startBreak {
    [self.breakTimer invalidate];
    // 每次进入休息，统计回到今天的日视图（面板保持原有展开/收起状态）
    self.statsTab = 0;
    self.statsAnchorDate = [NSDate date];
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

// 休息态「开始学习 / 重新学习」：打开时长设置界面重新选时长；
// 休息正计时与浮窗继续保持显示，直到用户点「开始」进入下一轮倒计时（startCountdown 会重置休息计时）
- (void)restartStudy {
    [self openSettings];
}

#pragma mark - 统计（专注时长：日 / 周 / 月折线图）
// 休息态右上角「统计 ▾ / 收起 ▴」切换
- (void)toggleStats {
    self.statsExpanded = !self.statsExpanded;
    [self applyState:StateBreak];
    [self updateBreak]; // 重建浮窗后立即刷新一次时间，避免短暂显示 00:00
}

// 日 / 周 / 月 tab 切换
- (void)selectStatsTab:(NSButton *)sender {
    if (sender.tag == self.statsTab) return;
    self.statsTab = sender.tag;
    [self applyState:StateBreak];
    [self updateBreak];
}

// 纵轴指标切换：时长 / 次数 / 评分
- (void)selectStatsMetric:(NSButton *)sender {
    if (sender.tag == self.statsMetric) return;
    self.statsMetric = sender.tag;
    [self applyState:StateBreak];
    [self updateBreak];
}

#pragma mark - 统计时间段筛选（年 / 月 / 日）

- (NSDate *)statsAnchorOrDefault {
    return self.statsAnchorDate ?: [NSDate date];
}

// 紧凑下拉框样式
- (NSPopUpButton *)popupWithFrame:(NSRect)frame action:(SEL)action {
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:frame pullsDown:NO];
    p.target = self;
    p.action = action;
    p.controlSize = NSControlSizeSmall;
    p.font = [NSFont systemFontOfSize:10.5];
    return p;
}

// 按年月日设置筛选基准日期（自动把日 clamp 到目标月最大天数）
- (void)setStatsAnchorYear:(NSInteger)y month:(NSInteger)m day:(NSInteger)d {
    NSCalendar *cal = [[NSCalendar currentCalendar] copy];
    cal.firstWeekday = 2;
    NSDateComponents *probe = [[NSDateComponents alloc] init];
    probe.calendar = cal;
    probe.year = y;
    probe.month = m;
    probe.day = 1;
    probe.hour = 12;
    NSDate *first = [cal dateFromComponents:probe];
    if (!first) return;
    NSInteger maxDay = [cal rangeOfUnit:NSCalendarUnitDay
                                inUnit:NSCalendarUnitMonth
                               forDate:first].length;
    NSDateComponents *c = [[NSDateComponents alloc] init];
    c.calendar = cal;
    c.year = y;
    c.month = m;
    c.day = MAX(1, MIN(d, maxDay));
    c.hour = 12;
    self.statsAnchorDate = [cal dateFromComponents:c];
    [self applyState:StateBreak];
    [self updateBreak];
}

- (void)selectStatsYear:(NSPopUpButton *)sender {
    NSCalendar *cal = [[NSCalendar currentCalendar] copy];
    cal.firstWeekday = 2;
    NSDate *a = [self statsAnchorOrDefault];
    [self setStatsAnchorYear:sender.selectedItem.title.integerValue
                       month:[cal component:NSCalendarUnitMonth fromDate:a]
                         day:[cal component:NSCalendarUnitDay fromDate:a]];
}

- (void)selectStatsMonth:(NSPopUpButton *)sender {
    NSCalendar *cal = [[NSCalendar currentCalendar] copy];
    cal.firstWeekday = 2;
    NSDate *a = [self statsAnchorOrDefault];
    [self setStatsAnchorYear:[cal component:NSCalendarUnitYear fromDate:a]
                       month:[sender indexOfSelectedItem] + 1
                         day:[cal component:NSCalendarUnitDay fromDate:a]];
}

- (void)selectStatsDay:(NSPopUpButton *)sender {
    NSCalendar *cal = [[NSCalendar currentCalendar] copy];
    cal.firstWeekday = 2;
    NSDate *a = [self statsAnchorOrDefault];
    [self setStatsAnchorYear:[cal component:NSCalendarUnitYear fromDate:a]
                       month:[cal component:NSCalendarUnitMonth fromDate:a]
                         day:[sender indexOfSelectedItem] + 1];
}

// 按当前 tab 粒度前后翻页：日 ±1 天 / 周 ±1 周 / 月 ±1 月
- (void)shiftStatsPeriod:(NSButton *)sender {
    NSCalendar *cal = [[NSCalendar currentCalendar] copy];
    cal.firstWeekday = 2;
    NSDate *a = [self statsAnchorOrDefault];
    NSInteger delta = sender.tag;
    if (self.statsTab == 2) {
        NSInteger y = [cal component:NSCalendarUnitYear fromDate:a];
        NSInteger m = [cal component:NSCalendarUnitMonth fromDate:a] + delta;
        while (m < 1) { m += 12; y--; }
        while (m > 12) { m -= 12; y++; }
        [self setStatsAnchorYear:y month:m day:[cal component:NSCalendarUnitDay fromDate:a]];
        return;
    }
    NSInteger days = (self.statsTab == 1) ? delta * 7 : delta;
    self.statsAnchorDate = [cal dateByAddingUnit:NSCalendarUnitDay
                                           value:days
                                          toDate:a
                                         options:0];
    [self applyState:StateBreak];
    [self updateBreak];
}

- (void)resetStatsAnchorToToday {
    self.statsAnchorDate = [NSDate date];
    [self applyState:StateBreak];
    [self updateBreak];
}

// tab 按钮样式：选中为实心主色 + 白字，未选中为透明底 + 次级文字
- (void)styleStatsTabButton:(NSButton *)button selected:(BOOL)selected {
    [[button cell] setBezeled:NO];
    [[button cell] setBordered:NO];
    [[button cell] setFocusRingType:NSFocusRingTypeNone];
    button.wantsLayer = YES;
    button.layer.cornerRadius = 7;
    button.layer.backgroundColor = selected ? [self accentBlue].CGColor : [NSColor clearColor].CGColor;
    NSAttributedString *a = [[NSAttributedString alloc] initWithString:button.title
        attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12
                                            weight:(selected ? NSFontWeightSemibold : NSFontWeightRegular)],
                     NSForegroundColorAttributeName: selected ? [NSColor whiteColor]
                                                              : [NSColor secondaryLabelColor]}];
    button.attributedTitle = a;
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

// 统计图数据：按筛选的时间段与 tab 粒度把专注记录归入时间桶，按 metric 生成纵轴序列与 hover 详情
// 日：所选日期 24 小时（每小时一桶）；周：所选日期所在周 7 天；月：所选日期所在月每天
// metric：0 时长（秒）/ 1 次数 / 2 平均评分
// 返回 @{ periodTitle, values, labels, details, total, count, peak, peakText, summary, maxLabel, yFloor }
- (NSDictionary *)statsDataForTab:(NSInteger)tab metric:(NSInteger)metric {
    NSCalendar *cal = [[NSCalendar currentCalendar] copy];
    cal.firstWeekday = 2; // 周一作为一周的第一天
    NSDate *anchor = [self statsAnchorOrDefault];
    NSDate *dayStart = [cal startOfDayForDate:anchor];
    NSDate *weekStart = nil;
    NSDate *monthStart = nil;
    [cal rangeOfUnit:NSCalendarUnitWeekOfYear startDate:&weekStart interval:NULL forDate:anchor];
    [cal rangeOfUnit:NSCalendarUnitMonth startDate:&monthStart interval:NULL forDate:anchor];
    NSDate *dayEnd = [cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:dayStart options:0];
    NSDate *weekEnd = [cal dateByAddingUnit:NSCalendarUnitDay value:7 toDate:weekStart options:0];
    NSDate *monthEnd = [cal dateByAddingUnit:NSCalendarUnitMonth value:1 toDate:monthStart options:0];
    NSInteger daysInMonth = [cal rangeOfUnit:NSCalendarUnitDay
                                      inUnit:NSCalendarUnitMonth
                                     forDate:anchor].length;
    NSInteger monthNum = [cal component:NSCalendarUnitMonth fromDate:anchor];
    NSInteger yearNum = [cal component:NSCalendarUnitYear fromDate:anchor];

    NSDateFormatter *dfDay = [[NSDateFormatter alloc] init];
    dfDay.dateFormat = @"yyyy-MM-dd";
    NSDateFormatter *dfMD = [[NSDateFormatter alloc] init];
    dfMD.dateFormat = @"M/d";
    NSDateFormatter *hm = [[NSDateFormatter alloc] init];
    hm.dateFormat = @"HH:mm";
    NSArray<NSString *> *weekFull = @[@"周一", @"周二", @"周三", @"周四", @"周五", @"周六", @"周日"];

    NSInteger buckets = 24;
    if (tab == 1) buckets = 7;
    else if (tab == 2) buckets = daysInMonth;

    NSArray *records = [self focusRecords];
    NSArray *ratings = [[NSUserDefaults standardUserDefaults] arrayForKey:@"countdown_ratings"] ?: @[];
    BOOL alignByIndex = (records.count == ratings.count); // 旧记录无 r 字段时按索引兜底

    NSMutableArray<NSMutableArray<NSDictionary *> *> *items =
        [NSMutableArray arrayWithCapacity:buckets];
    for (NSInteger i = 0; i < buckets; i++) [items addObject:[NSMutableArray array]];

    double totalSec = 0;
    double totalRating = 0;
    NSInteger totalCount = 0;
    NSInteger ratedCount = 0;

    for (NSUInteger ri = 0; ri < records.count; ri++) {
        NSDictionary *r = records[ri];
        double sec = [r[@"s"] doubleValue];
        if (sec <= 0) continue;
        NSDate *d = [NSDate dateWithTimeIntervalSince1970:[r[@"t"] doubleValue]];
        NSInteger idx = -1;
        if (tab == 0) {
            if ([d compare:dayStart] != NSOrderedAscending && [d compare:dayEnd] == NSOrderedAscending) {
                idx = [cal component:NSCalendarUnitHour fromDate:d];
            }
        } else if (tab == 1) {
            if ([d compare:weekStart] != NSOrderedAscending && [d compare:weekEnd] == NSOrderedAscending) {
                NSInteger wd = [cal component:NSCalendarUnitWeekday fromDate:d]; // 1=周日 … 7=周六
                idx = (wd + 5) % 7;                                               // 周一=0 … 周日=6
            }
        } else {
            if ([d compare:monthStart] != NSOrderedAscending && [d compare:monthEnd] == NSOrderedAscending) {
                idx = [cal component:NSCalendarUnitDay fromDate:d] - 1;
            }
        }
        if (idx < 0 || idx >= buckets) continue;

        NSNumber *score = r[@"r"];
        if (!score && alignByIndex && ri < ratings.count) score = ratings[ri];
        NSMutableDictionary *item = [NSMutableDictionary dictionaryWithDictionary:r];
        if (score) { item[@"r"] = score; totalRating += score.doubleValue; ratedCount++; }
        [items[(NSUInteger)idx] addObject:item];
        totalSec += sec;
        totalCount++;
    }

    NSMutableArray<NSNumber *> *vals = [NSMutableArray arrayWithCapacity:buckets];
    NSMutableArray<NSString *> *details = [NSMutableArray arrayWithCapacity:buckets];
    for (NSInteger i = 0; i < buckets; i++) {
        NSArray<NSDictionary *> *list = items[(NSUInteger)i];
        double secSum = 0, rateSum = 0;
        NSInteger nRate = 0;
        for (NSDictionary *it in list) {
            secSum += [it[@"s"] doubleValue];
            if (it[@"r"]) { rateSum += [it[@"r"] doubleValue]; nRate++; }
        }
        double v = 0;
        if (metric == 0) v = secSum;
        else if (metric == 1) v = list.count;
        else v = nRate > 0 ? rateSum / nRate : 0;
        [vals addObject:@(v)];

        NSString *title;
        if (tab == 0) {
            title = [NSString stringWithFormat:@"%@ %02ld:00–%02ld:00",
                     [dfDay stringFromDate:dayStart], (long)i, (long)((i + 1) % 24)];
        } else if (tab == 1) {
            NSDate *bd = [cal dateByAddingUnit:NSCalendarUnitDay value:i toDate:weekStart options:0];
            title = [NSString stringWithFormat:@"%@ %@", [dfMD stringFromDate:bd], weekFull[(NSUInteger)i]];
        } else {
            title = [NSString stringWithFormat:@"%ld 月 %ld 日", (long)monthNum, (long)i + 1];
        }
        NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithObject:title];
        if (list.count == 0) {
            [lines addObject:@"无专注记录"];
        } else if (tab == 0) {
            // 日：按开始时间排序，每条记录显示「几点到几点 · 时长 · 评分」
            NSArray<NSDictionary *> *sorted = [list sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                double sa = [a[@"t"] doubleValue] - [a[@"s"] doubleValue];
                double sb = [b[@"t"] doubleValue] - [b[@"s"] doubleValue];
                return sa < sb ? NSOrderedAscending : (sa > sb ? NSOrderedDescending : NSOrderedSame);
            }];
            NSUInteger show = MIN(sorted.count, (NSUInteger)4);
            for (NSUInteger k = 0; k < show; k++) {
                NSDictionary *it = sorted[k];
                NSDate *end = [NSDate dateWithTimeIntervalSince1970:[it[@"t"] doubleValue]];
                NSDate *start = [end dateByAddingTimeInterval:-[it[@"s"] doubleValue]];
                NSString *rate = it[@"r"]
                    ? [NSString stringWithFormat:@"★%g", [it[@"r"] doubleValue]] : @"★—";
                [lines addObject:[NSString stringWithFormat:@"%@–%@ · %@ · %@",
                                  [hm stringFromDate:start], [hm stringFromDate:end],
                                  [self formatDurationShort:[it[@"s"] doubleValue]], rate]];
            }
            if (list.count > show) {
                [lines addObject:[NSString stringWithFormat:@"… 共 %lu 条", (unsigned long)list.count]];
            }
        } else {
            // 周 / 月：按天汇总时长、评分（平均）、次数
            NSString *rateAvg = nRate > 0 ? [NSString stringWithFormat:@"%.1f 分", rateSum / nRate] : @"—";
            [lines addObject:[NSString stringWithFormat:@"时长 %@", [self formatDurationShort:secSum]]];
            [lines addObject:[NSString stringWithFormat:@"评分 %@", rateAvg]];
            [lines addObject:[NSString stringWithFormat:@"次数 %lu 次", (unsigned long)list.count]];
        }
        [details addObject:[lines componentsJoinedByString:@"\n"]];
    }

    double peak = 0;
    NSInteger peakIdx = 0;
    for (NSInteger i = 0; i < buckets; i++) {
        double v = vals[(NSUInteger)i].doubleValue;
        if (v > peak) { peak = v; peakIdx = i; }
    }

    NSMutableArray<NSString *> *labels = [NSMutableArray arrayWithCapacity:buckets];
    if (tab == 0) {
        for (NSInteger i = 0; i < 24; i++) {
            if (i == 0 || i == 6 || i == 12 || i == 18 || i == 23) {
                [labels addObject:[NSString stringWithFormat:@"%ld时", (long)i]];
            } else {
                [labels addObject:@""];
            }
        }
    } else if (tab == 1) {
        [labels addObjectsFromArray:@[@"一", @"二", @"三", @"四", @"五", @"六", @"日"]];
    } else {
        for (NSInteger i = 1; i <= daysInMonth; i++) {
            if (i == 1 || i == 8 || i == 15 || i == 22 || i == daysInMonth) {
                [labels addObject:[NSString stringWithFormat:@"%ld", (long)i]];
            } else {
                [labels addObject:@""];
            }
        }
    }

    NSString *periodTitle;
    if (tab == 0) {
        periodTitle = [dfDay stringFromDate:dayStart];
    } else if (tab == 1) {
        NSDate *lastDay = [cal dateByAddingUnit:NSCalendarUnitDay value:-1 toDate:weekEnd options:0];
        periodTitle = [NSString stringWithFormat:@"%@ ~ %@",
                       [dfMD stringFromDate:weekStart], [dfMD stringFromDate:lastDay]];
    } else {
        periodTitle = [NSString stringWithFormat:@"%04ld-%02ld", (long)yearNum, (long)monthNum];
    }

    NSString *bucketName;
    if (tab == 0) {
        bucketName = [NSString stringWithFormat:@"%ld时", (long)peakIdx];
    } else if (tab == 1) {
        NSDate *pd = [cal dateByAddingUnit:NSCalendarUnitDay value:peakIdx toDate:weekStart options:0];
        bucketName = [NSString stringWithFormat:@"%@ %@", [dfMD stringFromDate:pd], weekFull[(NSUInteger)peakIdx]];
    } else {
        bucketName = [NSString stringWithFormat:@"%ld 月 %ld 日", (long)monthNum, (long)peakIdx + 1];
    }
    NSString *peakText = @"暂无专注记录";
    NSString *maxLabel = @"0";
    double yFloor = 60.0;
    if (metric == 1) yFloor = 2.0;
    else if (metric == 2) yFloor = 5.0;

    if (totalCount > 0) {
        if (metric == 0) {
            peakText = [NSString stringWithFormat:@"峰值 %@ · %@", bucketName,
                        [self formatDurationShort:peak]];
            maxLabel = [self formatDurationShort:peak];
        } else if (metric == 1) {
            peakText = [NSString stringWithFormat:@"峰值 %@ · %ld 次", bucketName, (long)peak];
            maxLabel = [NSString stringWithFormat:@"%ld 次", (long)peak];
        } else {
            peakText = peak > 0 ? [NSString stringWithFormat:@"最高 %@ · %.1f 分", bucketName, peak]
                                : @"暂无评分";
            maxLabel = @"5 分";
        }
    }

    NSString *summary;
    if (metric == 1) {
        summary = [NSString stringWithFormat:@"共 %ld 次", (long)totalCount];
    } else if (metric == 2) {
        summary = ratedCount > 0
            ? [NSString stringWithFormat:@"平均 %.1f 分 · %ld 次", totalRating / ratedCount, (long)totalCount]
            : [NSString stringWithFormat:@"暂无评分 · %ld 次", (long)totalCount];
    } else {
        summary = [NSString stringWithFormat:@"%@ · %ld 次",
                   [self formatDurationShort:totalSec], (long)totalCount];
    }

    return @{@"periodTitle": periodTitle,
             @"values": vals,
             @"labels": labels,
             @"details": details,
             @"total": @(totalSec),
             @"count": @(totalCount),
             @"peak": @(peak),
             @"peakText": peakText,
             @"summary": summary,
             @"maxLabel": maxLabel,
             @"yFloor": @(yFloor)};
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
