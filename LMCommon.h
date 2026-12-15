#pragma once
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>

#define LM_DOMAIN   CFSTR("com.burmaldayac.lumen")
#define LM_NOTIFY   CFSTR("com.burmaldayac.lumen/prefschanged")
#define LM_RESPRING CFSTR("com.burmaldayac.lumen/respring")

static inline NSDictionary *LMDefaults(void) {
    return @{
        @"enabled": @YES, @"accent": @"purple", @"hexColor": @"#8B5CF6", @"menuStyle": @"card",
        @"neonCharge": @YES, @"ringWidth": @4.0,
        @"unlockPulse": @YES,
        @"statusAccent": @NO,
        @"neonDock": @YES, @"dockRadius": @28.0, @"dockBorder": @1.5,
        @"sbGestures": @YES, @"sbDoubleTap": @"lock", @"sbLongPress": @"torch",
        @"sbBrightness": @NO,
        @"homeMenu": @NO,
        @"hud": @NO, @"hudInterval": @2.0,
        @"smartSaver": @NO, @"saverThreshold": @25.0,
        @"clipToast": @NO,
        @"shakeConfetti": @NO, @"shakeForce": @2.2,
        @"tapticEvents": @YES, @"hapticStrength": @"medium",
        @"heartbeat": @NO, @"heartbeatLevel": @15.0,
        @"roundCorners": @NO, @"cornerSize": @28.0,
        @"touchRipple": @NO,
        @"cornerGestures": @NO, @"cornerLeft": @"torch", @"cornerRight": @"menu",
        @"screenshotFeedback": @YES,
        @"clipClear": @NO, @"clipClearSec": @30.0,
        @"chargeInfo": @YES,
        @"snow": @NO, @"snowAmount": @4.0,
        @"ringerToast": @NO
    };
}

static inline NSDictionary *LMLoadPrefs(void) {
    NSDictionary *defs = LMDefaults();
    NSMutableDictionary *d = [defs mutableCopy];
    CFPreferencesAppSynchronize(LM_DOMAIN);
    for (NSString *k in defs) {
        id v = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)k, LM_DOMAIN));
        if (!v) continue;
        id def = defs[k];
        BOOL bothNum = [def isKindOfClass:[NSNumber class]] && [v isKindOfClass:[NSNumber class]];
        BOOL bothStr = [def isKindOfClass:[NSString class]] && [v isKindOfClass:[NSString class]];
        if (bothNum || bothStr) d[k] = v;
    }
    return d;
}

static inline void LMPost(void) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), LM_NOTIFY, NULL, NULL, YES);
}

// NSNull в значении = удалить ключ (вернуть к умолчанию)
static inline void LMSetMany(NSDictionary *kv) {
    for (NSString *k in kv) {
        id v = kv[k];
        CFPropertyListRef val = [v isKindOfClass:[NSNull class]] ? NULL : (__bridge CFPropertyListRef)v;
        CFPreferencesSetValue((__bridge CFStringRef)k, val, LM_DOMAIN, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    }
    CFPreferencesAppSynchronize(LM_DOMAIN);
    LMPost();
}

static inline void LMSet(NSString *key, id value) {
    LMSetMany(@{key: value ?: [NSNull null]});
}

static inline UIColor *LMColorFromHex(NSString *hex, UIColor *fallback) {
    if (![hex isKindOfClass:[NSString class]]) return fallback;
    NSString *s = [[hex stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
                   stringByReplacingOccurrencesOfString:@"#" withString:@""];
    if (s.length != 6) return fallback;
    unsigned int v = 0;
    if (![[NSScanner scannerWithString:s] scanHexInt:&v]) return fallback;
    return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0 green:((v >> 8) & 0xFF) / 255.0
                            blue:(v & 0xFF) / 255.0 alpha:1.0];
}

static inline UIColor *LMAccent(NSDictionary *p) {
    NSString *k = [p[@"accent"] isKindOfClass:[NSString class]] ? p[@"accent"] : @"purple";
    NSDictionary *m = @{@"purple": @"#A855F7", @"blue": @"#00A3FF", @"emerald": @"#10B981",
                        @"sunset": @"#FF7A3D", @"mono": @"#9CA3AF"};
    UIColor *def = [UIColor colorWithRed:0.66 green:0.33 blue:0.97 alpha:1];
    if ([k isEqualToString:@"custom"]) return LMColorFromHex(p[@"hexColor"], def);
    return LMColorFromHex(m[k], def);
}

static inline UIColor *LMSecondary(UIColor *c) {
    CGFloat h = 0, s = 0, b = 0, a = 0;
    if (![c getHue:&h saturation:&s brightness:&b alpha:&a]) return c;
    h -= 0.08;
    if (h < 0) h += 1.0;
    return [UIColor colorWithHue:h saturation:MIN(1.0, s + 0.1) brightness:b * 0.55 alpha:1.0];
}
