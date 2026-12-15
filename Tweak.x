#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMotion/CoreMotion.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>
#import <dlfcn.h>
#import <spawn.h>
#import <mach/mach.h>
#import <ifaddrs.h>
#import <sys/socket.h>
#import <net/if.h>
#import "LMCommon.h"

extern char **environ;

@interface SBDockView : UIView @end
@interface _UIStatusBarStringView : UILabel @end
@interface SBScreenshotManager : NSObject @end

@interface LMHandler : NSObject
- (void)doubleTap:(UITapGestureRecognizer *)g;
- (void)longPress:(UILongPressGestureRecognizer *)g;
- (void)brightPan:(UIPanGestureRecognizer *)g;
- (void)hudPan:(UIPanGestureRecognizer *)g;
- (void)dockPress:(UILongPressGestureRecognizer *)g;
- (void)cornerSwipe:(UISwipeGestureRecognizer *)g;
@end

// ------------------------------------------------------------------ состояние
static NSDictionary *gP;
static UIWindow *gWin;
static UIView *gRoot, *gStrip, *gBrL, *gBrR, *gToast;
static UIVisualEffectView *gHud;
static UILabel *gHudLabel;
static __weak UIView *gDock;
static BOOL gBlank, gSaverFired, gBooted;
static NSInteger gLastClip = -1;
static CMMotionManager *gMM;
static NSTimer *gHudT, *gClipT, *gBeatT;
static CFTimeInterval gLastShake, gLastNetT;
static uint64_t gLastIn, gLastOut;
static LMHandler *gH;
static UIDeviceBatteryState gLastBS;
static int gLockLast = -1, gRingerLast = -1;
static int gTokLock, gTokBlank, gTokRinger;
static char LMDockKey, LMGestKey, LMColKey;
static UIView *gCL, *gCR;
static CAEmitterLayer *gSnow;
static CAShapeLayer *gCorners;
static NSInteger gClipArmCount = -1;
static CFTimeInterval gClipArmAt, gLastShot;

static BOOL LB(NSString *k) { return [gP[@"enabled"] boolValue] && [gP[k] boolValue]; }
static CGFloat LF(NSString *k) { return [gP[k] doubleValue]; }
static NSString *LS(NSString *k) { return [gP[k] isKindOfClass:[NSString class]] ? gP[k] : @""; }

static void LMAfter(NSTimeInterval s, dispatch_block_t b) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(s * NSEC_PER_SEC)), dispatch_get_main_queue(), b);
}

static void LMApply(void);
static void LMShowMenu(void);
static void LMDoAction(NSString *a);

// ------------------------------------------------------------------ окно-оверлей
@interface LMWindow : UIWindow @end
@implementation LMWindow
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *v = [super hitTest:p withEvent:e];
    if (v == self || v == self.rootViewController.view) return nil;
    return v;
}
@end

static void LMEnsureWindow(void) {
    if (gWin) return;
    CGRect b = [UIScreen mainScreen].bounds;
    gWin = [[LMWindow alloc] initWithFrame:b];
    gWin.windowLevel = UIWindowLevelAlert + 2000;
    gWin.backgroundColor = [UIColor clearColor];
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = [UIColor clearColor];
    gWin.rootViewController = vc;
    gRoot = vc.view;
    gWin.hidden = NO;

    gStrip = [[UIView alloc] initWithFrame:CGRectMake((b.size.width - 120) / 2, 0, 120, 24)];
    gStrip.backgroundColor = [UIColor clearColor];
    UITapGestureRecognizer *t = [[UITapGestureRecognizer alloc] initWithTarget:gH action:@selector(doubleTap:)];
    t.numberOfTapsRequired = 2;
    UILongPressGestureRecognizer *l = [[UILongPressGestureRecognizer alloc] initWithTarget:gH action:@selector(longPress:)];
    l.minimumPressDuration = 0.6;
    [gStrip addGestureRecognizer:t];
    [gStrip addGestureRecognizer:l];
    gStrip.hidden = YES;
    [gRoot addSubview:gStrip];

    gBrL = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 88, 24)];
    gBrR = [[UIView alloc] initWithFrame:CGRectMake(b.size.width - 88, 0, 88, 24)];
    for (UIView *v in @[gBrL, gBrR]) {
        v.backgroundColor = [UIColor clearColor];
        UIPanGestureRecognizer *p = [[UIPanGestureRecognizer alloc] initWithTarget:gH action:@selector(brightPan:)];
        p.maximumNumberOfTouches = 1;
        [v addGestureRecognizer:p];
        v.hidden = YES;
        [gRoot addSubview:v];
    }
}

// ------------------------------------------------------------------ тактильный отклик
static UIImpactFeedbackStyle LMStrength(void) {
    NSString *s = LS(@"hapticStrength");
    if ([s isEqualToString:@"heavy"]) return UIImpactFeedbackStyleHeavy;
    if ([s isEqualToString:@"light"]) return UIImpactFeedbackStyleLight;
    return UIImpactFeedbackStyleMedium;
}
static void LMImpact(UIImpactFeedbackStyle st) {
    UIImpactFeedbackGenerator *g = [[UIImpactFeedbackGenerator alloc] initWithStyle:st];
    [g prepare];
    [g impactOccurred];
}
static void LMNotifHaptic(UINotificationFeedbackType t) {
    UINotificationFeedbackGenerator *g = [UINotificationFeedbackGenerator new];
    [g prepare];
    [g notificationOccurred:t];
}

// ------------------------------------------------------------------ визуальные эффекты
static void LMRing(UIColor *c, CGFloat w, NSTimeInterval draw, NSTimeInterval hold) {
    LMEnsureWindow();
    CGRect b = gRoot.bounds;
    if (w < 1) w = 1;
    CAShapeLayer *l = [CAShapeLayer layer];
    l.frame = b;
    l.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(b, w / 2, w / 2) cornerRadius:10].CGPath;
    l.fillColor = nil;
    l.strokeColor = c.CGColor;
    l.lineWidth = w;
    l.lineCap = kCALineCapRound;
    l.shadowColor = c.CGColor;
    l.shadowRadius = 10;
    l.shadowOpacity = 1;
    l.shadowOffset = CGSizeZero;
    [gRoot.layer addSublayer:l];
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"strokeEnd"];
    a.fromValue = @0; a.toValue = @1; a.duration = draw;
    a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [l addAnimation:a forKey:@"draw"];
    LMAfter(draw + hold, ^{
        [CATransaction begin];
        [CATransaction setAnimationDuration:0.5];
        [CATransaction setCompletionBlock:^{ [l removeFromSuperlayer]; }];
        l.opacity = 0;
        [CATransaction commit];
    });
}

static void LMPulse(UIColor *c) {
    LMEnsureWindow();
    CGRect b = gRoot.bounds;
    CGPoint ctr = CGPointMake(CGRectGetMidX(b), CGRectGetMaxY(b) - 36);
    CGFloat R = hypot(b.size.width, b.size.height);
    UIBezierPath *p0 = [UIBezierPath bezierPathWithArcCenter:ctr radius:8 startAngle:0 endAngle:2 * M_PI clockwise:YES];
    UIBezierPath *p1 = [UIBezierPath bezierPathWithArcCenter:ctr radius:R startAngle:0 endAngle:2 * M_PI clockwise:YES];
    CAShapeLayer *l = [CAShapeLayer layer];
    l.frame = b;
    l.path = p1.CGPath;
    l.fillColor = nil;
    l.strokeColor = c.CGColor;
    l.lineWidth = 3;
    l.shadowColor = c.CGColor; l.shadowRadius = 8; l.shadowOpacity = 1; l.shadowOffset = CGSizeZero;
    l.opacity = 0;
    [gRoot.layer addSublayer:l];
    CABasicAnimation *pa = [CABasicAnimation animationWithKeyPath:@"path"];
    pa.fromValue = (id)p0.CGPath; pa.toValue = (id)p1.CGPath;
    CABasicAnimation *oa = [CABasicAnimation animationWithKeyPath:@"opacity"];
    oa.fromValue = @0.9; oa.toValue = @0;
    CAAnimationGroup *g = [CAAnimationGroup animation];
    g.animations = @[pa, oa]; g.duration = 0.9;
    g.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [l addAnimation:g forKey:@"pulse"];
    LMAfter(1.0, ^{ [l removeFromSuperlayer]; });
}

static void LMToast(NSString *t) {
    LMEnsureWindow();
    if (gToast) { [gToast removeFromSuperview]; gToast = nil; }
    UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark]];
    UILabel *l = [UILabel new];
    l.text = t; l.textColor = [UIColor whiteColor];
    l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    CGFloat maxW = gRoot.bounds.size.width - 40;
    CGSize s = [l sizeThatFits:CGSizeMake(maxW - 24, 30)];
    CGFloat w = MIN(s.width + 24, maxW);
    v.frame = CGRectMake((gRoot.bounds.size.width - w) / 2, 44, w, 30);
    l.frame = CGRectMake(12, 0, w - 24, 30);
    l.lineBreakMode = NSLineBreakByTruncatingTail;
    [v.contentView addSubview:l];
    v.layer.cornerRadius = 15; v.clipsToBounds = YES;
    v.layer.borderWidth = 1; v.layer.borderColor = LMAccent(gP).CGColor;
    v.userInteractionEnabled = NO; v.alpha = 0;
    [gRoot addSubview:v];
    gToast = v;
    [UIView animateWithDuration:0.25 animations:^{ v.alpha = 1; }];
    LMAfter(2.2, ^{
        [UIView animateWithDuration:0.3 animations:^{ v.alpha = 0; } completion:^(BOOL f) {
            [v removeFromSuperview];
            if (gToast == v) gToast = nil;
        }];
    });
}

static UIImage *LMDot(UIColor *c) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(10, 6), NO, 0);
    [c setFill];
    UIRectFill(CGRectMake(0, 0, 10, 6));
    UIImage *i = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return i;
}

static void LMConfetti(void) {
    LMEnsureWindow();
    CGFloat w = gRoot.bounds.size.width;
    CAEmitterLayer *e = [CAEmitterLayer layer];
    e.frame = gRoot.bounds;
    e.emitterPosition = CGPointMake(w / 2, -10);
    e.emitterSize = CGSizeMake(w, 1);
    e.emitterShape = kCAEmitterLayerLine;
    UIColor *a = LMAccent(gP);
    NSArray *cols = @[a, LMSecondary(a), [UIColor systemYellowColor], [UIColor whiteColor],
                      [UIColor systemPinkColor], [UIColor systemTealColor]];
    NSMutableArray *cells = [NSMutableArray array];
    for (UIColor *c in cols) {
        CAEmitterCell *cell = [CAEmitterCell emitterCell];
        cell.contents = (id)LMDot(c).CGImage;
        cell.birthRate = 14;
        cell.lifetime = 4.5;
        cell.velocity = 220;
        cell.velocityRange = 90;
        cell.emissionLongitude = M_PI_2;
        cell.emissionRange = 0.7;
        cell.yAcceleration = 140;
        cell.spin = 2.5;
        cell.spinRange = 4;
        cell.scale = 1.2;
        cell.scaleRange = 0.6;
        [cells addObject:cell];
    }
    e.emitterCells = cells;
    [gRoot.layer addSublayer:e];
    LMAfter(1.3, ^{ e.birthRate = 0; });
    LMAfter(6.5, ^{ [e removeFromSuperlayer]; });
}

// ------------------------------------------------------------------ вспомогательное: поиск view, окна
// ------------------------------------------------------------------ новые эффекты: углы, тап, снег, скриншот
static void LMCornersSet(void) {
    if (!LB(@"roundCorners")) {
        if (gCorners) gCorners.hidden = YES;
        return;
    }
    LMEnsureWindow();
    CGRect b = gRoot.bounds;
    if (!gCorners) {
        gCorners = [CAShapeLayer layer];
        gCorners.fillRule = kCAFillRuleEvenOdd;
        gCorners.fillColor = [UIColor blackColor].CGColor;
        gCorners.zPosition = 100000;
        [gRoot.layer addSublayer:gCorners];
    }
    gCorners.hidden = NO;
    gCorners.frame = b;
    UIBezierPath *p = [UIBezierPath bezierPathWithRect:b];
    [p appendPath:[UIBezierPath bezierPathWithRoundedRect:b cornerRadius:MAX(4, LF(@"cornerSize"))]];
    gCorners.path = p.CGPath;
}

static void LMRipple(CGPoint pt) {
    LMEnsureWindow();
    UIColor *c = LMAccent(gP);
    CGFloat R = 36;
    CAShapeLayer *l = [CAShapeLayer layer];
    l.frame = CGRectMake(pt.x - R, pt.y - R, R * 2, R * 2);
    l.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(l.bounds, 2, 2)].CGPath;
    l.fillColor = [c colorWithAlphaComponent:0.25].CGColor;
    l.strokeColor = c.CGColor;
    l.lineWidth = 2;
    l.opacity = 0;
    [gRoot.layer addSublayer:l];
    CABasicAnimation *s = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    s.fromValue = @0.25; s.toValue = @1.0;
    CABasicAnimation *o = [CABasicAnimation animationWithKeyPath:@"opacity"];
    o.fromValue = @0.9; o.toValue = @0;
    CAAnimationGroup *g = [CAAnimationGroup animation];
    g.animations = @[s, o]; g.duration = 0.45;
    g.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [l addAnimation:g forKey:@"ripple"];
    LMAfter(0.5, ^{ [l removeFromSuperlayer]; });
}

static UIImage *LMFlake(void) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(12, 12), NO, 0);
    [[UIColor whiteColor] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(1, 1, 10, 10)] fill];
    UIImage *i = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return i;
}

static void LMSnowSet(void) {
    BOOL on = LB(@"snow") && !gBlank;
    if (!on) {
        if (gSnow) { [gSnow removeFromSuperlayer]; gSnow = nil; }
        return;
    }
    LMEnsureWindow();
    CGFloat amt = MAX(1, MIN(10, LF(@"snowAmount")));
    CGFloat w = gRoot.bounds.size.width;
    if (!gSnow) {
        gSnow = [CAEmitterLayer layer];
        gSnow.emitterShape = kCAEmitterLayerLine;
        gSnow.zPosition = 90000;
        CAEmitterCell *c = [CAEmitterCell emitterCell];
        c.name = @"flake";
        c.contents = (id)LMFlake().CGImage;
        c.lifetime = 18;
        c.velocity = 40;
        c.velocityRange = 25;
        c.emissionLongitude = M_PI_2;
        c.emissionRange = 0.4;
        c.yAcceleration = 8;
        c.scale = 0.4;
        c.scaleRange = 0.3;
        c.spin = 0.3;
        c.spinRange = 0.6;
        c.alphaRange = 0.4;
        gSnow.emitterCells = @[c];
        [gRoot.layer addSublayer:gSnow];
    }
    gSnow.frame = gRoot.bounds;
    gSnow.emitterPosition = CGPointMake(w / 2, -10);
    gSnow.emitterSize = CGSizeMake(w, 1);
    [gSnow setValue:@(amt * 3.0) forKeyPath:@"emitterCells.flake.birthRate"];
}

static void LMCornerGesturesSet(void) {
    LMEnsureWindow();
    BOOL on = LB(@"cornerGestures") && gLockLast != 1;
    if (!gCL) {
        CGRect b = gRoot.bounds;
        CGFloat s = 44;
        gCL = [[UIView alloc] initWithFrame:CGRectMake(0, b.size.height - s, s, s)];
        gCR = [[UIView alloc] initWithFrame:CGRectMake(b.size.width - s, b.size.height - s, s, s)];
        for (UIView *v in @[gCL, gCR]) {
            v.backgroundColor = [UIColor clearColor];
            UISwipeGestureRecognizer *sw = [[UISwipeGestureRecognizer alloc] initWithTarget:gH action:@selector(cornerSwipe:)];
            sw.direction = UISwipeGestureRecognizerDirectionUp;
            [v addGestureRecognizer:sw];
            [gRoot addSubview:v];
        }
    }
    gCL.hidden = gCR.hidden = !on;
}

static void LMShotFlash(void) {
    CFTimeInterval now = CACurrentMediaTime();
    if (now - gLastShot < 1.0) return;
    gLastShot = now;
    if (!LB(@"screenshotFeedback")) return;
    LMRing(LMAccent(gP), 6, 0.3, 0.1);
    LMImpact(UIImpactFeedbackStyleMedium);
    LMToast(@"Скриншот сохранён");
}

static NSArray *LMAllWindows(void) {
    NSMutableArray *w = [NSMutableArray array];
    Class wc = [UIWindow class];
    SEL s = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
    if ([wc respondsToSelector:s]) {
        id a = ((id (*)(id, SEL, BOOL, BOOL))objc_msgSend)(wc, s, YES, NO);
        if ([a isKindOfClass:[NSArray class]]) [w addObjectsFromArray:a];
    }
    for (UIWindow *x in [UIApplication sharedApplication].windows) {
        if (![w containsObject:x]) [w addObject:x];
    }
    return w;
}

static UIView *LMFind(UIView *v, Class c) {
    if ([v isKindOfClass:c]) return v;
    for (UIView *s in [v.subviews copy]) {
        UIView *r = LMFind(s, c);
        if (r) return r;
    }
    return nil;
}

static void LMEach(UIView *v, Class c, void (^b)(UIView *)) {
    if ([v isKindOfClass:c]) b(v);
    for (UIView *s in [v.subviews copy]) LMEach(s, c, b);
}

// ------------------------------------------------------------------ неоновый док + быстрое меню дока
static void LMAttachDock(UIView *d) {
    if (!gH || objc_getAssociatedObject(d, &LMGestKey)) return;
    UILongPressGestureRecognizer *l = [[UILongPressGestureRecognizer alloc] initWithTarget:gH action:@selector(dockPress:)];
    l.minimumPressDuration = 0.7;
    l.cancelsTouchesInView = NO;
    [d addGestureRecognizer:l];
    objc_setAssociatedObject(d, &LMGestKey, l, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void LMStyleDock(UIView *dock) {
    UIView *glow = objc_getAssociatedObject(dock, &LMDockKey);
    if (!LB(@"neonDock")) {
        if (glow) glow.hidden = YES;
        return;
    }
    if (!glow) {
        glow = [UIView new];
        glow.userInteractionEnabled = NO;
        glow.backgroundColor = [UIColor clearColor];
        objc_setAssociatedObject(dock, &LMDockKey, glow, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glow.superview != dock) [dock addSubview:glow];
    else if (dock.subviews.lastObject != glow) [dock bringSubviewToFront:glow];
    glow.hidden = NO;

    CGRect f = CGRectInset(dock.bounds, 6, 4);
    @try {
        id bg = [dock valueForKey:@"backgroundView"];
        if ([bg isKindOfClass:[UIView class]] && ((UIView *)bg).superview == dock && !CGRectIsEmpty(((UIView *)bg).frame)) {
            f = ((UIView *)bg).frame;
        }
    } @catch (__unused NSException *ex) {}
    UIColor *a = LMAccent(gP);
    glow.frame = f;
    glow.layer.cornerRadius = LF(@"dockRadius");
    glow.layer.borderWidth = LF(@"dockBorder");
    glow.layer.borderColor = a.CGColor;
    glow.layer.shadowColor = a.CGColor;
    glow.layer.shadowOpacity = 0.85;
    glow.layer.shadowRadius = 10;
    glow.layer.shadowOffset = CGSizeZero;
}

static void LMRefreshDock(void) {
    if (!gDock) {
        Class c = NSClassFromString(@"SBDockView");
        if (c) {
            for (UIWindow *w in LMAllWindows()) {
                UIView *d = LMFind(w, c);
                if (d) { gDock = d; break; }
            }
        }
    }
    if (gDock) {
        LMAttachDock(gDock);
        LMStyleDock(gDock);
    }
}

// ------------------------------------------------------------------ акцентный статус-бар
static void LMRefreshStatus(void) {
    Class sc = NSClassFromString(@"_UIStatusBarStringView");
    if (!sc) return;
    for (UIWindow *w in LMAllWindows()) {
        LMEach(w, sc, ^(UIView *v) {
            UILabel *l = (UILabel *)v;
            UIColor *o = objc_getAssociatedObject(l, &LMColKey);
            if (!o && !LB(@"statusAccent")) return;
            if (!o) o = l.textColor;
            if (o) [l setTextColor:o];
        });
    }
}

// ------------------------------------------------------------------ действия
static void LMTorch(void) {
    AVCaptureDevice *d = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    if (!d || ![d hasTorch]) return;
    NSError *e = nil;
    if (![d lockForConfiguration:&e]) return;
    d.torchMode = (d.torchMode == AVCaptureTorchModeOn) ? AVCaptureTorchModeOff : AVCaptureTorchModeOn;
    [d unlockForConfiguration];
}

static void LMLock(void) {
    Class c = NSClassFromString(@"SBLockScreenManager");
    id m = nil;
    if (c && [c respondsToSelector:@selector(sharedInstance)]) {
        m = ((id (*)(id, SEL))objc_msgSend)(c, @selector(sharedInstance));
    }
    SEL s = NSSelectorFromString(@"lockUIFromSource:withOptions:");
    if (m && [m respondsToSelector:s]) {
        ((void (*)(id, SEL, int, id))objc_msgSend)(m, s, 1, nil);
        return;
    }
    UIApplication *app = [UIApplication sharedApplication];
    SEL s2 = NSSelectorFromString(@"_simulateLockButtonPress");
    if ([app respondsToSelector:s2]) ((void (*)(id, SEL))objc_msgSend)(app, s2);
}

static BOOL LMSetLowPower(BOOL on) {
    dlopen("/System/Library/PrivateFrameworks/CoreDuet.framework/CoreDuet", RTLD_LAZY);
    Class c = NSClassFromString(@"_CDBatterySaver");
    id bs = nil;
    if (c && [c respondsToSelector:@selector(batterySaver)]) {
        bs = ((id (*)(id, SEL))objc_msgSend)(c, @selector(batterySaver));
    }
    if (!bs) return NO;
    SEL s1 = NSSelectorFromString(@"setPowerMode:error:");
    if ([bs respondsToSelector:s1]) {
        ((BOOL (*)(id, SEL, long long, id))objc_msgSend)(bs, s1, on ? 1 : 0, nil);
        return YES;
    }
    SEL s2 = NSSelectorFromString(@"setMode:");
    if ([bs respondsToSelector:s2]) {
        ((void (*)(id, SEL, long long))objc_msgSend)(bs, s2, on ? 1 : 0);
        return YES;
    }
    return NO;
}

static void LMRespring(void) {
    UIApplication *app = [UIApplication sharedApplication];
    SEL s = NSSelectorFromString(@"_relaunchSpringBoardNow");
    if ([app respondsToSelector:s]) {
        ((void (*)(id, SEL))objc_msgSend)(app, s);
        return;
    }
    const char *tools[] = { "/var/jb/usr/bin/sbreload", "/var/jb/usr/bin/killall", "/usr/bin/killall" };
    for (int i = 0; i < 3; i++) {
        if (access(tools[i], X_OK) != 0) continue;
        pid_t pid;
        char *args1[] = { (char *)tools[i], NULL };
        char *args2[] = { (char *)tools[i], (char *)"-9", (char *)"SpringBoard", NULL };
        posix_spawn(&pid, tools[i], NULL, NULL, i == 0 ? args1 : args2, environ);
        return;
    }
}

static void LMDoAction(NSString *a) {
    if ([a isEqualToString:@"lock"]) LMLock();
    else if ([a isEqualToString:@"torch"]) LMTorch();
    else if ([a isEqualToString:@"menu"]) LMShowMenu();
    else if ([a isEqualToString:@"respring"]) LMRespring();
}

static void LMShowMenu(void) {
    LMEnsureWindow();
    UIViewController *vc = gWin.rootViewController;
    if (!vc || vc.presentedViewController) return;
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"Lumen" message:@"Быстрое меню"
                                                         preferredStyle:UIAlertControllerStyleActionSheet];
    al.view.tintColor = LMAccent(gP);
    [al addAction:[UIAlertAction actionWithTitle:@"Фонарик" style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *x) { LMTorch(); }]];
    [al addAction:[UIAlertAction actionWithTitle:@"Заблокировать" style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *x) { LMLock(); }]];
    [al addAction:[UIAlertAction actionWithTitle:@"Режим энергосбережения" style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *x) {
        if (LMSetLowPower(YES)) LMToast(@"Энергосбережение включено");
        else LMToast(@"Не удалось включить энергосбережение");
    }]];
    [al addAction:[UIAlertAction actionWithTitle:(LB(@"hud") ? @"Выключить HUD" : @"Включить HUD")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *x) { LMSet(@"hud", @(!LB(@"hud"))); }]];
    [al addAction:[UIAlertAction actionWithTitle:@"Respring" style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *x) { LMRespring(); }]];
    [al addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *pp = al.popoverPresentationController;
    if (pp) {
        pp.sourceView = vc.view;
        pp.sourceRect = CGRectMake(CGRectGetMidX(vc.view.bounds), CGRectGetMaxY(vc.view.bounds) - 2, 1, 1);
    }
    [vc presentViewController:al animated:YES completion:nil];
}

// ------------------------------------------------------------------ телеметрия
typedef mach_port_t LMIOObj;
typedef kern_return_t (*LMPropsFn)(LMIOObj, CFMutableDictionaryRef *, CFAllocatorRef, uint32_t);
typedef CFMutableDictionaryRef (*LMMatchFn)(const char *);
typedef LMIOObj (*LMGetSvcFn)(mach_port_t, CFDictionaryRef);
typedef kern_return_t (*LMRelFn)(LMIOObj);

static NSDictionary *LMBatteryInfo(void) {
    static void *h;
    static LMPropsFn props;
    static LMMatchFn match;
    static LMGetSvcFn getSvc;
    static LMRelFn rel;
    if (!h) {
        h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        if (!h) return nil;
        props = (LMPropsFn)dlsym(h, "IORegistryEntryCreateCFProperties");
        match = (LMMatchFn)dlsym(h, "IOServiceMatching");
        getSvc = (LMGetSvcFn)dlsym(h, "IOServiceGetMatchingService");
        rel = (LMRelFn)dlsym(h, "IOObjectRelease");
    }
    if (!props || !match || !getSvc || !rel) return nil;
    CFMutableDictionaryRef m = match("AppleSmartBattery");
    if (!m) return nil;
    LMIOObj svc = getSvc(0, m);
    if (!svc) return nil;
    CFMutableDictionaryRef out = NULL;
    NSDictionary *r = nil;
    if (props(svc, &out, kCFAllocatorDefault, 0) == KERN_SUCCESS && out) {
        r = CFBridgingRelease(out);
    }
    rel(svc);
    return r;
}

static void LMNetBytes(uint64_t *in, uint64_t *out) {
    struct ifaddrs *list = NULL;
    uint64_t i = 0, o = 0;
    if (getifaddrs(&list) == 0) {
        for (struct ifaddrs *a = list; a; a = a->ifa_next) {
            if (!a->ifa_addr || a->ifa_addr->sa_family != AF_LINK || !a->ifa_data) continue;
            if (!(a->ifa_flags & IFF_UP)) continue;
            if (strncmp(a->ifa_name, "en", 2) != 0 && strncmp(a->ifa_name, "pdp_ip", 6) != 0) continue;
            struct if_data *d = (struct if_data *)a->ifa_data;
            i += d->ifi_ibytes;
            o += d->ifi_obytes;
        }
        freeifaddrs(list);
    }
    *in = i;
    *out = o;
}

static NSString *LMSpeed(double bps) {
    if (bps >= 1048576.0) return [NSString stringWithFormat:@"%.1f MB/s", bps / 1048576.0];
    return [NSString stringWithFormat:@"%.0f KB/s", bps / 1024.0];
}

static void LMEnsureHud(void) {
    if (gHud) return;
    LMEnsureWindow();
    gHud = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark]];
    gHud.frame = CGRectMake(10, 96, 172, 64);
    gHud.layer.cornerRadius = 14;
    gHud.clipsToBounds = YES;
    gHud.layer.borderWidth = 1;
    gHudLabel = [[UILabel alloc] initWithFrame:CGRectMake(10, 6, 152, 52)];
    gHudLabel.numberOfLines = 3;
    gHudLabel.textColor = [UIColor whiteColor];
    gHudLabel.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightMedium];
    [gHud.contentView addSubview:gHudLabel];
    UIPanGestureRecognizer *p = [[UIPanGestureRecognizer alloc] initWithTarget:gH action:@selector(hudPan:)];
    [gHud addGestureRecognizer:p];
    [gRoot addSubview:gHud];
}

static void LMHudUpdate(void) {
    if (!gHud) return;
    gHud.layer.borderColor = LMAccent(gP).CGColor;
    NSDictionary *b = LMBatteryInfo();
    NSString *l1 = @"BAT  --";
    if (b) {
        double temp = [b[@"Temperature"] doubleValue] / 100.0;
        double volt = [b[@"Voltage"] doubleValue];
        id ampObj = b[@"InstantAmperage"] ?: b[@"Amperage"];
        double amp = (double)[ampObj longLongValue];
        double watts = fabs(amp * volt) / 1000000.0;
        l1 = [NSString stringWithFormat:@"BAT  %.1f°C  %.1f W", temp, watts];
    }
    double freeMB = 0;
    vm_statistics64_data_t vm;
    mach_msg_type_number_t cnt = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vm, &cnt) == KERN_SUCCESS) {
        freeMB = ((double)vm.free_count + (double)vm.inactive_count) * (double)vm_page_size / 1048576.0;
    }
    uint64_t ni = 0, no = 0;
    LMNetBytes(&ni, &no);
    CFTimeInterval now = CACurrentMediaTime();
    double rin = 0, rout = 0;
    if (gLastNetT > 0 && now > gLastNetT) {
        double dt = now - gLastNetT;
        rin = (ni >= gLastIn ? (double)(ni - gLastIn) : 0) / dt;
        rout = (no >= gLastOut ? (double)(no - gLastOut) : 0) / dt;
    }
    gLastNetT = now; gLastIn = ni; gLastOut = no;
    gHudLabel.text = [NSString stringWithFormat:@"%@\nRAM  %.0f MB free\nNET  ↓%@ ↑%@", l1, freeMB, LMSpeed(rin), LMSpeed(rout)];
}

static void LMHudSet(void) {
    [gHudT invalidate];
    gHudT = nil;
    if (!LB(@"hud")) {
        if (gHud) gHud.hidden = YES;
        return;
    }
    LMEnsureHud();
    gHud.hidden = NO;
    gLastNetT = 0;
    LMHudUpdate();
    NSTimeInterval iv = MAX(1.0, LF(@"hudInterval"));
    gHudT = [NSTimer scheduledTimerWithTimeInterval:iv repeats:YES block:^(NSTimer *t) { LMHudUpdate(); }];
}

// ------------------------------------------------------------------ умная экономия, буфер, тряска, сердцебиение
static void LMCheckSaver(void) {
    if (!LB(@"smartSaver")) { gSaverFired = NO; return; }
    UIDevice *d = [UIDevice currentDevice];
    float lvl = d.batteryLevel * 100.0f;
    if (lvl < 0) return;
    BOOL unplugged = (d.batteryState == UIDeviceBatteryStateUnplugged);
    CGFloat th = LF(@"saverThreshold");
    if (unplugged && lvl <= th && !gSaverFired) {
        gSaverFired = YES;
        if (![NSProcessInfo processInfo].lowPowerModeEnabled) {
            if (LMSetLowPower(YES)) LMToast([NSString stringWithFormat:@"Заряд %.0f%%: включена экономия", lvl]);
        }
    }
    if (!unplugged || lvl > th + 5) gSaverFired = NO;
}

static void LMClipSet(void) {
    [gClipT invalidate];
    gClipT = nil;
    gClipArmCount = -1;
    if (!LB(@"clipToast") && !LB(@"clipClear")) return;
    gLastClip = [UIPasteboard generalPasteboard].changeCount;
    gClipT = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
        UIPasteboard *pb = [UIPasteboard generalPasteboard];
        NSInteger c = pb.changeCount;
        if (LB(@"clipClear") && gClipArmCount == c && CACurrentMediaTime() - gClipArmAt >= MAX(5.0, LF(@"clipClearSec"))) {
            gClipArmCount = -1;
            pb.items = @[];
            gLastClip = pb.changeCount;
            LMToast(@"Буфер обмена очищен");
            return;
        }
        if (c == gLastClip) return;
        gLastClip = c;
        if (LB(@"clipClear")) { gClipArmCount = c; gClipArmAt = CACurrentMediaTime(); }
        if (!LB(@"clipToast")) return;
        NSString *s = nil;
        if ([pb hasStrings]) s = pb.string;
        if (s.length) {
            s = [[s stringByReplacingOccurrencesOfString:@"\n" withString:@" "] copy];
            if (s.length > 40) s = [[s substringToIndex:40] stringByAppendingString:@"…"];
            LMToast([@"Скопировано: " stringByAppendingString:s]);
        } else {
            LMToast(@"Скопировано");
        }
    }];
}

static void LMMotionSet(void) {
    BOOL want = LB(@"shakeConfetti") && !gBlank;
    if (!want) {
        if (gMM && gMM.accelerometerActive) [gMM stopAccelerometerUpdates];
        return;
    }
    if (!gMM) gMM = [CMMotionManager new];
    if (!gMM.accelerometerAvailable || gMM.accelerometerActive) return;
    gMM.accelerometerUpdateInterval = 0.05;
    [gMM startAccelerometerUpdatesToQueue:[NSOperationQueue mainQueue] withHandler:^(CMAccelerometerData *d, NSError *e) {
        if (!d) return;
        double x = d.acceleration.x, y = d.acceleration.y, z = d.acceleration.z;
        double m = sqrt(x * x + y * y + z * z);
        CFTimeInterval now = CACurrentMediaTime();
        if (m > LF(@"shakeForce") && now - gLastShake > 3.0) {
            gLastShake = now;
            LMConfetti();
            LMImpact(LMStrength());
        }
    }];
}

static void LMBeat(void) {
    if (!LB(@"heartbeat") || gBlank) return;
    UIDevice *d = [UIDevice currentDevice];
    float lvl = d.batteryLevel * 100.0f;
    if (lvl < 0 || lvl > LF(@"heartbeatLevel") || d.batteryState != UIDeviceBatteryStateUnplugged) return;
    LMImpact(UIImpactFeedbackStyleHeavy);
    LMAfter(0.18, ^{ LMImpact(UIImpactFeedbackStyleMedium); });
    LMRing([UIColor systemRedColor], 3, 0.35, 0.15);
}

static void LMBeatSet(void) {
    [gBeatT invalidate];
    gBeatT = nil;
    if (!LB(@"heartbeat")) return;
    gBeatT = [NSTimer scheduledTimerWithTimeInterval:6.0 repeats:YES block:^(NSTimer *t) { LMBeat(); }];
}

// ------------------------------------------------------------------ обработчики жестов
@implementation LMHandler
- (void)doubleTap:(UITapGestureRecognizer *)g {
    if (!LB(@"sbGestures")) return;
    LMImpact(UIImpactFeedbackStyleLight);
    LMDoAction(LS(@"sbDoubleTap"));
}
- (void)longPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || !LB(@"sbGestures")) return;
    LMImpact(UIImpactFeedbackStyleMedium);
    LMDoAction(LS(@"sbLongPress"));
}
- (void)brightPan:(UIPanGestureRecognizer *)g {
    if (!LB(@"sbBrightness")) return;
    CGPoint t = [g translationInView:g.view];
    [g setTranslation:CGPointZero inView:g.view];
    CGFloat W = [UIScreen mainScreen].bounds.size.width;
    CGFloat nb = [UIScreen mainScreen].brightness + t.x / (W * 0.7);
    nb = MAX(0.01, MIN(1.0, nb));
    [UIScreen mainScreen].brightness = nb;
    if (g.state == UIGestureRecognizerStateEnded) {
        LMImpact(UIImpactFeedbackStyleLight);
        LMToast([NSString stringWithFormat:@"Яркость %.0f%%", nb * 100]);
    }
}
- (void)hudPan:(UIPanGestureRecognizer *)g {
    if (!gHud) return;
    CGPoint t = [g translationInView:gRoot];
    gHud.center = CGPointMake(gHud.center.x + t.x, gHud.center.y + t.y);
    [g setTranslation:CGPointZero inView:gRoot];
}
- (void)dockPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || !LB(@"homeMenu")) return;
    UIView *d = g.view;
    UIView *hit = [d hitTest:[g locationInView:d] withEvent:nil];
    NSString *cn = hit ? NSStringFromClass([hit class]) : @"";
    if ([cn rangeOfString:@"Icon"].location != NSNotFound) return;
    LMImpact(UIImpactFeedbackStyleMedium);
    LMShowMenu();
}
- (void)cornerSwipe:(UISwipeGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded || !LB(@"cornerGestures")) return;
    LMImpact(UIImpactFeedbackStyleLight);
    LMDoAction(LS(g.view == gCL ? @"cornerLeft" : @"cornerRight"));
}
@end

// ------------------------------------------------------------------ применение настроек
static void LMApply(void) {
    LMEnsureWindow();
    gWin.hidden = ![gP[@"enabled"] boolValue];
    gStrip.hidden = !LB(@"sbGestures");
    gBrL.hidden = gBrR.hidden = !LB(@"sbBrightness");
    LMRefreshDock();
    LMRefreshStatus();
    LMHudSet();
    LMMotionSet();
    LMClipSet();
    LMBeatSet();
    LMCornersSet();
    LMSnowSet();
    LMCornerGesturesSet();
    LMCheckSaver();
}

static void LMReload(void) {
    gP = LMLoadPrefs();
    LMApply();
}

static void LMPrefsCB(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef ui) {
    dispatch_async(dispatch_get_main_queue(), ^{ LMReload(); });
}

static void LMRespringCB(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef ui) {
    dispatch_async(dispatch_get_main_queue(), ^{ LMRespring(); });
}

static void LMChargeToast(void) {
    if (!LB(@"chargeInfo")) return;
    UIDevice *d = [UIDevice currentDevice];
    if (d.batteryState != UIDeviceBatteryStateCharging && d.batteryState != UIDeviceBatteryStateFull) return;
    double lvl = d.batteryLevel * 100.0;
    double watts = 0, temp = 0;
    NSDictionary *b = LMBatteryInfo();
    if (b) {
        temp = [b[@"Temperature"] doubleValue] / 100.0;
        double volt = [b[@"Voltage"] doubleValue];
        id ampObj = b[@"InstantAmperage"] ?: b[@"Amperage"];
        watts = fabs((double)[ampObj longLongValue] * volt) / 1000000.0;
    }
    LMToast([NSString stringWithFormat:@"Зарядка %.0f%% · %.1f W · %.1f°C", lvl, watts, temp]);
}

static void LMBatteryChanged(void) {
    UIDeviceBatteryState st = [UIDevice currentDevice].batteryState;
    BOOL wasPlug = (gLastBS == UIDeviceBatteryStateCharging || gLastBS == UIDeviceBatteryStateFull);
    BOOL isPlug = (st == UIDeviceBatteryStateCharging || st == UIDeviceBatteryStateFull);
    if (isPlug && !wasPlug) {
        if (LB(@"neonCharge")) LMRing(LMAccent(gP), LF(@"ringWidth"), 1.2, 0.8);
        LMAfter(1.6, ^{ LMChargeToast(); });
        if (LB(@"tapticEvents")) LMImpact(LMStrength());
    } else if (!isPlug && wasPlug) {
        if (LB(@"tapticEvents")) LMImpact(UIImpactFeedbackStyleLight);
    }
    gLastBS = st;
    LMCheckSaver();
}

static void LMLockChanged(int tok) {
    uint64_t s = 0;
    notify_get_state(tok, &s);
    int v = s ? 1 : 0;
    int prev = gLockLast;
    gLockLast = v;
    LMCornerGesturesSet();
    if (prev < 0 || prev == v) return;
    if (v == 0) {
        if (LB(@"unlockPulse")) LMPulse(LMAccent(gP));
        if (LB(@"tapticEvents")) LMImpact(LMStrength());
    } else {
        if (LB(@"tapticEvents")) LMImpact(UIImpactFeedbackStyleLight);
    }
}

// ------------------------------------------------------------------ хуки (только при наличии классов)
%group GDock
%hook SBDockView
- (void)layoutSubviews {
    %orig;
    UIView *v = (UIView *)self;
    gDock = v;
    LMAttachDock(v);
    LMStyleDock(v);
}
%end
%end

%group GTouch
%hook UIWindow
- (void)sendEvent:(UIEvent *)e {
    %orig;
    if (!LB(@"touchRipple") || !gRoot || (UIWindow *)self == gWin) return;
    if (e.type != UIEventTypeTouches) return;
    static NSTimeInterval lastT = 0;
    for (UITouch *t in [e allTouches]) {
        if (t.phase == UITouchPhaseBegan && t.timestamp != lastT) {
            lastT = t.timestamp;
            LMRipple([t locationInView:nil]);
        }
    }
}
%end
%end

%group GShot
%hook SBScreenshotManager
- (void)saveScreenshotsWithCompletion:(id)c {
    %orig;
    LMShotFlash();
}
%end
%end

%group GStatus
%hook _UIStatusBarStringView
- (void)setTextColor:(UIColor *)c {
    objc_setAssociatedObject(self, &LMColKey, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig(LB(@"statusAccent") ? LMAccent(gP) : c);
}
%end
%end

// ------------------------------------------------------------------ запуск
static void LMBoot(int tries) {
    if (gBooted) return;
    if (![UIApplication sharedApplication]) {
        if (tries < 10) LMAfter(2.0, ^{ LMBoot(tries + 1); });
        return;
    }
    gBooted = YES;
    gP = LMLoadPrefs();
    gH = [LMHandler new];

    @try {
        if (NSClassFromString(@"SBDockView")) { %init(GDock); }
        if (NSClassFromString(@"_UIStatusBarStringView")) { %init(GStatus); }
        %init(GTouch);
        Class shotC = NSClassFromString(@"SBScreenshotManager");
        if (shotC && class_getInstanceMethod(shotC, NSSelectorFromString(@"saveScreenshotsWithCompletion:"))) { %init(GShot); }
    } @catch (__unused NSException *ex) {}

    CFNotificationCenterRef dc = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterAddObserver(dc, NULL, LMPrefsCB, LM_NOTIFY, NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(dc, NULL, LMRespringCB, LM_RESPRING, NULL, CFNotificationSuspensionBehaviorDeliverImmediately);

    UIDevice *dev = [UIDevice currentDevice];
    dev.batteryMonitoringEnabled = YES;
    gLastBS = dev.batteryState;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UIDeviceBatteryStateDidChangeNotification object:nil queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *n) { LMBatteryChanged(); }];
    [nc addObserverForName:UIDeviceBatteryLevelDidChangeNotification object:nil queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *n) { LMCheckSaver(); }];

    notify_register_dispatch("com.apple.springboard.lockstate", &gTokLock, dispatch_get_main_queue(), ^(int t) { LMLockChanged(t); });
    uint64_t st = 0;
    notify_get_state(gTokLock, &st);
    gLockLast = st ? 1 : 0;

    notify_register_dispatch("com.apple.springboard.hasBlankedScreen", &gTokBlank, dispatch_get_main_queue(), ^(int t) {
        uint64_t s = 0;
        notify_get_state(t, &s);
        gBlank = (s != 0);
        LMMotionSet();
        LMSnowSet();
    });

    notify_register_dispatch("com.apple.springboard.ringerstate", &gTokRinger, dispatch_get_main_queue(), ^(int t) {
        uint64_t s = 0;
        notify_get_state(t, &s);
        int v = s ? 1 : 0;
        int prev = gRingerLast;
        gRingerLast = v;
        if (prev < 0 || prev == v) return;
        if (LB(@"ringerToast")) LMToast(v == 0 ? @"Беззвучный режим" : @"Звук включён");
        if (!LB(@"tapticEvents")) return;
        if (v == 0) LMNotifHaptic(UINotificationFeedbackTypeWarning);
        else LMImpact(LMStrength());
    });
    uint64_t rs = 0;
    notify_get_state(gTokRinger, &rs);
    gRingerLast = rs ? 1 : 0;

    [nc addObserverForName:UIApplicationUserDidTakeScreenshotNotification object:nil queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *n) { LMShotFlash(); }];

    LMApply();
}

%ctor {
    @autoreleasepool {
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        if (![bid isEqualToString:@"com.apple.springboard"]) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            LMAfter(3.0, ^{ LMBoot(0); });
        });
    }
}
