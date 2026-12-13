#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "SXController.h"

// SpringBoard private classes (iOS 6/7). Declared here only so Logos can hook them.
@interface SBAssistantController : NSObject @end
@interface SBVoiceControlController : NSObject @end

// The home-button hold arrives as a "button down" and a later "button up".
// If we took the down event we must also swallow the matching up event,
// otherwise Siri would see an up without a down.
static BOOL gSwallowUp = NO;

static BOOL SXTakeDown(void) {
    gSwallowUp = [[SXController shared] activate];
    return gSwallowUp;
}
static BOOL SXTakeUp(void) {
    BOOL s = gSwallowUp; gSwallowUp = NO; return s;
}

%hook SBAssistantController
// iOS 6 and early iOS 7
- (void)handleSiriButtonDownEventFromSource:(int)source {
    if (!SXTakeDown()) %orig;
}
- (void)handleSiriButtonUpEventFromSource:(int)source {
    if (!SXTakeUp()) %orig;
}
// later iOS 7 builds
- (void)handleSiriButtonDownEventFromSource:(int)source activationEvent:(int)event {
    if (!SXTakeDown()) %orig;
}
- (void)handleSiriButtonUpEventFromSource:(int)source activationEvent:(int)event {
    if (!SXTakeUp()) %orig;
}
%end

// Devices without Siri (iPhone 4, iPad 2/3, iPod touch) open Voice Control on a home hold.
%hook SBVoiceControlController
- (void)handleHomeButtonHeld {
    if (![[SXController shared] activate]) %orig;
}
%end

// Logs the real selector names on this firmware, so a mismatch is easy to diagnose
// (syslog / Console: grep Sirix).
static void SXDumpMethods(const char *clsName) {
    Class c = objc_getClass(clsName);
    if (!c) { NSLog(@"[Sirix] class %s not present", clsName); return; }
    unsigned n = 0;
    Method *ms = class_copyMethodList(c, &n);
    for (unsigned i = 0; i < n; i++) {
        NSString *name = NSStringFromSelector(method_getName(ms[i]));
        if ([name rangeOfString:@"Siri" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [name rangeOfString:@"HomeButton" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [name rangeOfString:@"ButtonDown" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            NSLog(@"[Sirix] %s %@", clsName, name);
        }
    }
    free(ms);
}

%ctor {
    @autoreleasepool {
        NSLog(@"[Sirix] loaded on iOS %@", [[UIDevice currentDevice] systemVersion]);
        SXDumpMethods("SBAssistantController");
        SXDumpMethods("SBVoiceControlController");
    }
}
