#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "LMCommon.h"

@interface PSSpecifier : NSObject
- (id)propertyForKey:(NSString *)key;
@end

@interface PSViewController : UIViewController
@end

@interface PSListController : PSViewController <UITableViewDataSource, UITableViewDelegate> {
    NSMutableArray *_specifiers;
}
- (NSArray *)specifiers;
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (void)reloadSpecifiers;
- (UITableView *)table;
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)spec;
@end

@interface LMRootListController : PSListController {
    NSDictionary *_prefs;
    UIView *_banner;
    UIView *_card;
    CAGradientLayer *_grad;
    CAGradientLayer *_glow;
    UIImageView *_iconView;
    UILabel *_title;
    UILabel *_version;
    UIView *_badge;
    UILabel *_badgeLabel;
    UILabel *_sub;
    BOOL _animated;
}
@end

static NSArray *LMFeatureKeys(void) {
    return @[@"neonCharge", @"unlockPulse", @"statusAccent", @"neonDock", @"sbGestures", @"sbBrightness",
             @"homeMenu", @"hud", @"smartSaver", @"clipToast", @"shakeConfetti", @"tapticEvents", @"heartbeat",
             @"roundCorners", @"touchRipple", @"cornerGestures", @"screenshotFeedback", @"clipClear", @"chargeInfo", @"snow", @"ringerToast"];
}

static NSDictionary *LMAllFeatures(BOOL v) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (NSString *k in LMFeatureKeys()) d[k] = @(v);
    return d;
}

static void LMTintTree(UIView *v, UIColor *c) {
    for (UIView *s in v.subviews) {
        if ([s isKindOfClass:[UISwitch class]]) ((UISwitch *)s).onTintColor = c;
        else if ([s isKindOfClass:[UISlider class]]) {
            ((UISlider *)s).minimumTrackTintColor = c;
            ((UISlider *)s).thumbTintColor = c;
        } else if ([s isKindOfClass:[UITextField class]]) s.tintColor = c;
        LMTintTree(s, c);
    }
}

@implementation LMRootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"Root" target:self] mutableCopy];
    }
    return _specifiers;
}

- (void)loadPrefs { _prefs = LMLoadPrefs(); }
- (UIColor *)accent { return LMAccent(_prefs ?: LMDefaults()); }
- (NSString *)style {
    NSString *s = _prefs[@"menuStyle"];
    return [s isKindOfClass:[NSString class]] ? s : @"card";
}

- (void)tick:(UIImpactFeedbackStyle)st {
    UIImpactFeedbackGenerator *g = [[UIImpactFeedbackGenerator alloc] initWithStyle:st];
    [g prepare];
    [g impactOccurred];
}

#pragma mark - Банер

- (void)buildBanner {
    CGFloat W = [UIScreen mainScreen].bounds.size.width;
    _banner = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, 200)];
    _banner.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    _card = [[UIView alloc] initWithFrame:CGRectMake(16, 12, W - 32, 176)];
    _card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _card.alpha = 0;
    _card.layer.cornerRadius = 26;
    if (@available(iOS 13.0, *)) _card.layer.cornerCurve = kCACornerCurveContinuous;
    _card.layer.shadowOffset = CGSizeMake(0, 10);
    _card.layer.shadowRadius = 22;
    [_banner addSubview:_card];

    _grad = [CAGradientLayer layer];
    _grad.startPoint = CGPointMake(0, 0);
    _grad.endPoint = CGPointMake(1, 1);
    _grad.cornerRadius = 26;
    [_card.layer addSublayer:_grad];

    _glow = [CAGradientLayer layer];
    _glow.type = kCAGradientLayerRadial;
    _glow.startPoint = CGPointMake(0.85, 0.1);
    _glow.endPoint = CGPointMake(1.5, 0.9);
    _glow.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.38].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
    _glow.cornerRadius = 26;
    [_card.layer addSublayer:_glow];

    NSBundle *bundle = [NSBundle bundleForClass:[self class]];
    UIImage *ic = [UIImage imageNamed:@"icon" inBundle:bundle compatibleWithTraitCollection:nil];
    if (!ic) ic = [UIImage systemImageNamed:@"sparkles"];
    _iconView = [[UIImageView alloc] initWithImage:ic];
    _iconView.frame = CGRectMake(20, 22, 64, 64);
    _iconView.tintColor = [UIColor whiteColor];
    _iconView.layer.cornerRadius = 15;
    _iconView.clipsToBounds = YES;
    [_card addSubview:_iconView];

    _title = [[UILabel alloc] initWithFrame:CGRectMake(98, 24, 220, 40)];
    _title.text = @"Lumen";
    _title.textColor = [UIColor whiteColor];
    _title.font = [UIFont systemFontOfSize:34 weight:UIFontWeightHeavy];
    [_card addSubview:_title];

    NSString *ver = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"1.0.0";
    _version = [[UILabel alloc] initWithFrame:CGRectMake(98, 64, 220, 20)];
    _version.text = [@"v" stringByAppendingString:ver];
    _version.textColor = [UIColor colorWithWhite:1 alpha:0.85];
    _version.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightSemibold];
    [_card addSubview:_version];

    _badge = [[UIView alloc] initWithFrame:CGRectMake(20, 104, 170, 26)];
    _badge.backgroundColor = [UIColor colorWithWhite:1 alpha:0.22];
    _badge.layer.cornerRadius = 13;
    _badgeLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 0, 150, 26)];
    _badgeLabel.text = @"iOS 15.8.8+ Rootless";
    _badgeLabel.textColor = [UIColor whiteColor];
    _badgeLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    [_badge addSubview:_badgeLabel];
    [_card addSubview:_badge];

    _sub = [[UILabel alloc] initWithFrame:CGRectMake(20, 140, 300, 22)];
    _sub.text = @"21 функция: Eye Candy · Жесты · Утилиты · Fun";
    _sub.textColor = [UIColor colorWithWhite:1 alpha:0.9];
    _sub.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    _sub.adjustsFontSizeToFitWidth = YES;
    _sub.minimumScaleFactor = 0.7;
    [_card addSubview:_sub];
}

- (void)applyAccent {
    UIColor *a = [self accent];
    UIColor *b = LMSecondary(a);
    NSString *st = [self style];

    _grad.colors = @[(id)a.CGColor, (id)b.CGColor];
    _card.layer.shadowColor = a.CGColor;

    BOOL compact = [st isEqualToString:@"compact"];
    BOOL contrast = [st isEqualToString:@"contrast"];
    _card.layer.shadowOpacity = compact ? 0 : (contrast ? 0.0 : 0.55);
    _card.layer.borderWidth = contrast ? 1.5 : 0;
    _card.layer.borderColor = a.CGColor;
    CGFloat h = compact ? 128 : 200;
    CGRect f = _banner.frame;
    if (fabs(f.size.height - h) > 0.5) {
        f.size.height = h;
        _banner.frame = f;
        _card.frame = CGRectMake(16, 12, f.size.width - 32, h - 24);
        _sub.hidden = compact;
        _badge.frame = CGRectMake(20, compact ? 82 : 104, 170, 26);
        [[self table] setTableHeaderView:_banner];
    }
    _sub.hidden = compact;
    _iconView.layer.shadowColor = [UIColor blackColor].CGColor;
    _iconView.layer.shadowOpacity = 0.25;

    self.view.tintColor = a;
    self.navigationController.navigationBar.tintColor = a;
    UITableView *t = [self table];
    t.backgroundColor = contrast ? [UIColor blackColor] : [UIColor systemGroupedBackgroundColor];
    t.separatorColor = contrast ? [a colorWithAlphaComponent:0.35] : nil;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _grad.frame = _card.bounds;
    _glow.frame = _card.bounds;
    [CATransaction commit];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self loadPrefs];
    [self buildBanner];
    [[self table] setTableHeaderView:_banner];
    UIImage *pw = [UIImage systemImageNamed:@"power"];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:pw
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(respringTapped)];
    [self applyAccent];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self loadPrefs];
    [self applyAccent];
    [[self table] reloadData];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_animated) return;
    _animated = YES;
    _card.transform = CGAffineTransformMakeScale(0.92, 0.92);
    [UIView animateWithDuration:0.75 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0.4
                        options:0 animations:^{
        self->_card.alpha = 1;
        self->_card.transform = CGAffineTransformIdentity;
    } completion:nil];
    CABasicAnimation *p = [CABasicAnimation animationWithKeyPath:@"opacity"];
    p.fromValue = @0.45; p.toValue = @1.0; p.duration = 2.4;
    p.autoreverses = YES; p.repeatCount = HUGE_VALF;
    p.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [_glow addAnimation:p forKey:@"breath"];
}

#pragma mark - Ячейки

- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)ip {
    SEL sel = @selector(tableView:willDisplayCell:forRowAtIndexPath:);
    if ([[self superclass] instancesRespondToSelector:sel]) {
        [super tableView:tv willDisplayCell:cell forRowAtIndexPath:ip];
    }
    UIColor *a = [self accent];
    PSSpecifier *spec = nil;
    if ([cell respondsToSelector:@selector(specifier)]) {
        spec = ((PSSpecifier *(*)(id, SEL))objc_msgSend)(cell, @selector(specifier));
    }
    NSString *sym = [spec propertyForKey:@"sfSymbol"];
    if ([sym isKindOfClass:[NSString class]] && sym.length) {
        UIImage *img = [UIImage systemImageNamed:sym];
        if (!img) img = [UIImage systemImageNamed:@"circle.fill"];
        cell.imageView.image = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        cell.imageView.tintColor = a;
    }
    LMTintTree(cell, a);
    BOOL contrast = [[self style] isEqualToString:@"contrast"];
    if (contrast) {
        cell.backgroundColor = [UIColor colorWithWhite:0.09 alpha:1];
        cell.textLabel.textColor = [UIColor whiteColor];
        cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.7 alpha:1];
    } else {
        cell.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        cell.textLabel.textColor = [UIColor labelColor];
    }
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)spec {
    [super setPreferenceValue:value specifier:spec];
    NSString *key = [spec propertyForKey:@"key"];
    id def = [key isKindOfClass:[NSString class]] ? LMDefaults()[key] : nil;
    if ([def isKindOfClass:[NSNumber class]] && strcmp([def objCType], "c") == 0) {
        [self tick:UIImpactFeedbackStyleMedium];
    }
    [self loadPrefs];
    if ([key isEqualToString:@"hexColor"] || [key isEqualToString:@"accent"] || [key isEqualToString:@"menuStyle"]) {
        [self applyAccent];
        [[self table] reloadData];
    }
    LMPost();
}

#pragma mark - Кнопки

- (void)flash:(NSString *)t {
    _sub.hidden = NO;
    NSString *old = @"21 функция: Eye Candy · Жесты · Утилиты · Fun";
    _sub.text = t;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self->_sub.text = old;
        [self applyAccent];
    });
}

- (void)applyPreset:(NSDictionary *)d title:(NSString *)t {
    [self tick:UIImpactFeedbackStyleHeavy];
    LMSetMany(d);
    [self loadPrefs];
    [self reloadSpecifiers];
    [self applyAccent];
    [self flash:t];
}

- (void)presetBeauty {
    NSMutableDictionary *d = [LMAllFeatures(NO) mutableCopy];
    for (NSString *k in @[@"neonCharge", @"unlockPulse", @"statusAccent", @"neonDock", @"tapticEvents", @"roundCorners", @"chargeInfo"]) d[k] = @YES;
    d[@"ringWidth"] = @5.0; d[@"dockRadius"] = @30.0; d[@"dockBorder"] = @2.0;
    [self applyPreset:d title:@"Пресет: Максимум красоты"];
}

- (void)presetSaver {
    NSMutableDictionary *d = [LMAllFeatures(NO) mutableCopy];
    d[@"smartSaver"] = @YES; d[@"heartbeat"] = @YES;
    d[@"saverThreshold"] = @30.0; d[@"heartbeatLevel"] = @15.0;
    [self applyPreset:d title:@"Пресет: Экономия батареи"];
}

- (void)presetAll {
    [self applyPreset:LMAllFeatures(YES) title:@"Пресет: Всё сразу"];
}

- (void)confirmTitle:(NSString *)title message:(NSString *)msg button:(NSString *)btn handler:(void (^)(void))h {
    [self tick:UIImpactFeedbackStyleLight];
    UIAlertController *al = [UIAlertController alertControllerWithTitle:title message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    [al addAction:[UIAlertAction actionWithTitle:btn style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { h(); }]];
    al.view.tintColor = [self accent];
    [self presentViewController:al animated:YES completion:nil];
}

- (void)resetAll {
    [self confirmTitle:@"Сбросить настройки?" message:@"Все значения Lumen вернутся к стандартным."
                button:@"Сбросить" handler:^{
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        for (NSString *k in LMDefaults()) d[k] = [NSNull null];
        [self applyPreset:d title:@"Настройки сброшены"];
    }];
}

- (void)respringTapped {
    [self confirmTitle:@"Респринг?" message:@"SpringBoard перезапустится. Обычно это не нужно: настройки применяются сразу."
                button:@"Respring" handler:^{
        [self tick:UIImpactFeedbackStyleHeavy];
        UIView *w = self.view.window ?: self.view;
        [UIView animateWithDuration:0.35 animations:^{ w.alpha = 0; } completion:^(BOOL f) {
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), LM_RESPRING, NULL, NULL, YES);
        }];
    }];
}

@end
