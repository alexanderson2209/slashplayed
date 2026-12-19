// Test only: the AppKit shim plus touches played from a file, so a script can use the game on a real iPhone or
// iPad. phone.py builds it in place of libspAppKit.dylib in a throwaway copy of the companion. Nothing in the repo's
// own builds includes it, and no build with it is ever released.
//
// phone.py copies Documents/sptouch.txt in. Its lines, with x and y as fractions of the game's window:
//   down <id> <x> <y> | move <id> <x> <y> | up <id> | wait <ms> | key esc|return | type <text, _ for a space>
// and last, `end <n>`, which is logged as "[sp:play] end <n>" once every line before it has played.
#include "libspAppKit.m"

@interface SPPlayTouch : UITouch
@property (nonatomic) CGPoint at;
@property (nonatomic) UITouchPhase ph;
@property (nonatomic, strong) UIView *target;
@end
@implementation SPPlayTouch
- (CGPoint)locationInView:(UIView *)v { return v ? [v convertPoint:self.at fromView:sp_window] : self.at; }
- (CGPoint)preciseLocationInView:(UIView *)v { return [self locationInView:v]; }
- (CGPoint)previousLocationInView:(UIView *)v { return [self locationInView:v]; }
- (UIView *)view { return self.target; }
- (UIWindow *)window { return sp_window; }
- (UITouchPhase)phase { return self.ph; }
- (UITouchType)type { return UITouchTypeDirect; }
- (NSTimeInterval)timestamp { return NSProcessInfo.processInfo.systemUptime; }
- (NSUInteger)tapCount { return 1; }
- (CGFloat)majorRadius { return 20; }
- (CGFloat)majorRadiusTolerance { return 1; }  // not zero, which is AssistiveTouch's (sp_finger)
@end

@interface SPPlayEvent : UIEvent
@property (nonatomic) NSSet<UITouch *> *all;
@end
@implementation SPPlayEvent
- (NSSet<UITouch *> *)allTouches { return self.all; }
- (NSSet<UITouch *> *)touchesForView:(UIView *)v {
    return [self.all objectsPassingTest:^BOOL(UITouch *t, BOOL *stop) { return t.view == v; }];
}
- (UIEventType)type { return UIEventTypeTouches; }
- (UIEventButtonMask)buttonMask { return 0; }
- (NSTimeInterval)timestamp { return NSProcessInfo.processInfo.systemUptime; }
@end

static NSMutableDictionary<NSString *, SPPlayTouch *> *sp_play;

static void sp_play_key(unsigned usage, NSString *s) {
    sp_key_input(usage, s, s, YES, NO);
    sp_key_input(usage, s, s, NO, NO);
}

// Lowercase letters, digits, spaces, and slashes: enough for a slash command. The shim logs these keys, so this is
// never for a password or anyone's chat.
static void sp_play_type(NSString *text) {
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (c == '_') c = ' ';
        unsigned usage = c >= 'a' && c <= 'z' ? 0x04 + c - 'a' : c >= '1' && c <= '9' ? 0x1e + c - '1'
                       : c == '0' ? 0x27 : c == ' ' ? 0x2c : c == '/' ? 0x38 : 0;
        if (usage) sp_play_key(usage, [NSString stringWithCharacters:&c length:1]);
    }
}

static void sp_play_touch(NSArray<NSString *> *p) {
    NSString *op = p[0];
    BOOL down = [op isEqual:@"down"], move = [op isEqual:@"move"];
    if (!down && !move && ![op isEqual:@"up"]) return;
    if ((down || move) && p.count < 4) return;
    SPPlayTouch *t = sp_play[p[1]];
    if (down && t) sp_play_touch(@[@"up", p[1]]);
    if (down) sp_play[p[1]] = t = [[SPPlayTouch alloc] init];
    if (!t) return;
    CGSize size = sp_window.bounds.size;
    if (down || move) t.at = CGPointMake(p[2].doubleValue * size.width, p[3].doubleValue * size.height);
    t.ph = down ? UITouchPhaseBegan : move ? UITouchPhaseMoved : UITouchPhaseEnded;
    SPPlayEvent *e = [[SPPlayEvent alloc] init];
    e.all = [NSSet setWithArray:sp_play.allValues];
    if (down) t.target = [sp_window hitTest:t.at withEvent:e];
    NSSet *one = [NSSet setWithObject:t];
    if (down) [t.target touchesBegan:one withEvent:e];
    else if (move) [t.target touchesMoved:one withEvent:e];
    else {
        [t.target touchesEnded:one withEvent:e];
        [sp_play removeObjectForKey:p[1]];
    }
    for (SPPlayTouch *o in sp_play.allValues) o.ph = UITouchPhaseStationary;
    if (!move) fprintf(stderr, "[sp:play] %s -> %s\n", [p componentsJoinedByString:@" "].UTF8String, object_getClassName(t.target));
}

static void sp_play_lines(NSArray<NSString *> *lines, NSUInteger i) {
    for (; i < lines.count; i++) {
        NSArray<NSString *> *p = [lines[i] componentsSeparatedByString:@" "];
        if (p.count < 2) continue;
        if ([p[0] isEqual:@"wait"]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, p[1].longLongValue * NSEC_PER_MSEC), dispatch_get_main_queue(),
                           ^{ sp_play_lines(lines, i + 1); });
            return;
        }
        if ([p[0] isEqual:@"end"]) {
            // A finger left down would make every later touch one of two.
            for (NSString *finger in sp_play.allKeys) sp_play_touch(@[@"up", finger]);
            fprintf(stderr, "[sp:play] end %s\n", p[1].UTF8String);
        }
        else if (!sp_window) continue;
        else if ([p[0] isEqual:@"key"]) [p[1] isEqual:@"esc"] ? sp_play_key(0x29, @"\x1b") : sp_play_key(0x28, @"\r");
        else if ([p[0] isEqual:@"type"]) sp_play_type(p[1]);
        else sp_play_touch(p);
    }
}

__attribute__((constructor)) static void sp_play_start(void) {
    sp_play = [NSMutableDictionary dictionary];
    // A clipboard of its own, so a test never reads or changes the person's.
    static UIPasteboard *mine;
    mine = [UIPasteboard pasteboardWithUniqueName];
    method_setImplementation(class_getClassMethod(UIPasteboard.class, @selector(generalPasteboard)),
                             imp_implementationWithBlock(^(id c) { return mine; }));
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/sptouch.txt"];
    [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    static dispatch_source_t timer;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC, 10 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
        if (![text containsString:@"\nend "] || ![text hasSuffix:@"\n"]) return;  // none, or half copied
        [NSFileManager.defaultManager removeItemAtPath:path error:nil];
        NSArray *lines = [text componentsSeparatedByString:@"\n"];
        dispatch_async(dispatch_get_main_queue(), ^{ sp_play_lines(lines, 0); });
    });
    dispatch_resume(timer);
}
