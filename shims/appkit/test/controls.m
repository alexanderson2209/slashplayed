// The on-screen controls (spcontrols.m) in the real AppKit shim, with made-up touches and no game: test.sh
// runs it in a simulator. From the Slashplayed Enhanced fork's tests (see spcontrols.m).
#include "../../generated/libspAppKit.m"

@interface SPTestTouch : UITouch
@property (nonatomic) CGPoint at;  // in the window
@property (nonatomic) UITouchPhase testPhase;
@property (nonatomic) UITouchType testType;
@property (nonatomic, weak) UIView *target;
@end
@implementation SPTestTouch
- (CGPoint)locationInView:(UIView *)view { return [view convertPoint:self.at fromView:sp_window]; }
- (UIView *)view { return self.target; }
- (UITouchPhase)phase { return self.testPhase; }
- (UITouchType)type { return self.testType; }
- (CGFloat)majorRadiusTolerance { return 1; }  // a finger's, not AssistiveTouch's
@end

@interface SPTestEvent : UIEvent
@property (nonatomic) NSSet<UITouch *> *testTouches;
@end
@implementation SPTestEvent
- (NSSet<UITouch *> *)allTouches { return self.testTouches; }
- (UIEventType)type { return UIEventTypeTouches; }
- (UIEventButtonMask)buttonMask { return 0; }
@end

static int sp_checks;
static void check(BOOL ok, NSString *what) {
    if (!ok) @throw [NSException exceptionWithName:@"check" reason:what userInfo:nil];
    sp_checks++;
}

static SPInputView *view;
static SPControls *controls;

static SPTestTouch *touch_at(UIView *target, CGPoint at) {
    SPTestTouch *t = [[SPTestTouch alloc] init];
    t.target = target;
    t.at = at;
    t.testType = UITouchTypeDirect;
    return t;
}

static SPTestEvent *event_of(NSArray *touches) {
    SPTestEvent *e = [[SPTestEvent alloc] init];
    e.testTouches = [NSSet setWithArray:touches];
    return e;
}

static void send_in(SPTestTouch *t, UITouchPhase phase, UIEvent *e) {
    t.testPhase = phase;
    NSSet *s = [NSSet setWithObject:t];
    if (phase == UITouchPhaseBegan) [t.target touchesBegan:s withEvent:e];
    else if (phase == UITouchPhaseMoved) [t.target touchesMoved:s withEvent:e];
    else if (phase == UITouchPhaseEnded) [t.target touchesEnded:s withEvent:e];
    else [t.target touchesCancelled:s withEvent:e];
}

static void send(SPTestTouch *t, UITouchPhase phase) {
    send_in(t, phase, event_of(@[t]));
}

static void layout(void) {
    [view setNeedsLayout];
    [view layoutIfNeeded];
}

static void set(NSString *key, id value) {
    if (value) [NSUserDefaults.standardUserDefaults setObject:value forKey:key];
    else [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
}

static BOOL near(CGPoint a, CGPoint b) {
    return hypot(a.x - b.x, a.y - b.y) < 0.03;
}

static SPEvent *last(void) {
    return sp_events.lastObject;
}

static CGRect usable(void) {
    return CGRectIntersection(UIEdgeInsetsInsetRect(view.bounds, view.safeAreaInsets), sp_game_rect());
}

static CGPoint game_point(void) {  // clear of every control
    CGRect r = usable();
    return CGPointMake(CGRectGetMidX(r), r.origin.y + r.size.height * 0.2);
}

static NSArray *key_names(void) {
    return @[@"ctrl", @"shift", @"alt", @"space"];
}

static void clear_settings(void) {
    for (NSString *k in @[sp_joystick_enabled_key, sp_joystick_position_key, sp_joystick_size_key, sp_keys_size_key]) set(k, nil);
    for (NSString *n in key_names()) {
        set([NSString stringWithFormat:@"sp_key_%@_enabled", n], nil);
        set([NSString stringWithFormat:@"sp_key_%@_position", n], nil);
    }
}

// ---- the key buttons

static void test_keys(void) {
    SPJoystick *stick = controls.joystick;
    check(controls.hidden, @"nothing shows before the game's first frame");
    atomic_store(&sp_game_presented, true);
    layout();
    BOOL phone = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
    check(!controls.hidden && stick.hidden == !phone, @"the joystick starts on for an iPhone, and off for an iPad");
    set(sp_joystick_enabled_key, @NO);
    layout();
    check(stick.hidden, @"turned off on an iPhone, it stays off");
    for (SPKeyButton *k in controls.keys) check(k.hidden, @"the buttons are off until they're turned on");
    check([view hitTest:game_point() withEvent:nil] == view, @"a touch between the controls is the game's");

    set(sp_joystick_enabled_key, @YES);
    for (NSString *n in key_names()) set([NSString stringWithFormat:@"sp_key_%@_enabled", n], @YES);
    layout();
    NSArray *all = [controls.keys arrayByAddingObject:(id)stick];
    for (UIView *a in all) {
        check(!a.hidden && CGRectContainsRect(usable(), a.frame), @"each control is inside the game and the safe area");
        for (UIView *b in all) check(a == b || !CGRectIntersectsRect(a.frame, b.frame), @"no two controls overlap where they start");
    }

    // An iPhone Duo open and folded, and the smallest iPhone; and the sliders' largest on the open Duo.
    const CGSize rooms[] = {{951, 635}, {594, 432}, {667, 375}, {951, 635}, {951, 635}, {951, 635}};
    const CGFloat sticks[] = {156, 156, 156, 260, 156, 260}, sizes[] = {76, 76, 76, 76, 152, 152};
    for (int i = 0; i < 6; i++) {
        CGRect room = {CGPointZero, rooms[i]};
        set(sp_joystick_size_key, @(sticks[i]));
        set(sp_keys_size_key, @(sizes[i]));
        [controls layoutInRect:room keyboard:NO];
        for (UIView *a in all) {
            check(!a.hidden && CGRectContainsRect(room, a.frame), [NSString stringWithFormat:@"a control is out of window %d", i]);
            for (UIView *b in all)
                check(a == b || !CGRectIntersectsRect(a.frame, b.frame), [NSString stringWithFormat:@"controls overlap in window %d", i]);
        }
    }
    set(sp_joystick_size_key, nil);
    set(sp_keys_size_key, nil);
    layout();
    CGPoint ctrl_start = controls.keys[0].center;

    const unsigned usages[] = {0xE0, 0xE1, 0xE2, 0x2C};
    const NSUInteger flags[] = {SPControl | SPDevLCtl, SPShift | SPDevLShift, SPOption | SPDevLAlt, 0};
    for (int i = 0; i < 4; i++) {
        SPKeyButton *k = controls.keys[i];
        check([view hitTest:k.center withEvent:nil] == k, @"a button takes its own touch");
        [sp_events removeAllObjects];
        SPTestTouch *t = touch_at(k, k.center);
        send(t, UITouchPhaseBegan);
        check(sp_events.count == 1 && last()->keyCode == sp_hid_to_mac[usages[i]] && k.highlighted, @"a button presses its key");
        check(last()->type == (i == 3 ? SPKeyDown : SPFlagsChanged) && sp_mod_flags == flags[i], @"a modifier's press is a flagsChanged");
        send(t, UITouchPhaseEnded);
        check(sp_events.count == 2 && !sp_mod_flags && !sp_repeat_key && !k.highlighted, @"lifting releases the key");

        // The same key on a hardware keyboard, held across each of the button's edges.
        [sp_events removeAllObjects];
        sp_key_input(usages[i], @" ", @" ", YES, NO);
        t = touch_at(k, k.center);
        send(t, UITouchPhaseBegan);
        sp_key_input(usages[i], @" ", @" ", NO, NO);
        check(sp_events.count == 1 && sp_mod_flags == flags[i], @"a hardware key's release leaves the button's hold");
        send(t, UITouchPhaseCancelled);
        check(sp_events.count == 2 && !sp_mod_flags, @"the last of the two to lift releases the key");
        t = touch_at(k, k.center);
        send(t, UITouchPhaseBegan);
        sp_key_input(usages[i], @" ", @" ", YES, NO);
        send(t, UITouchPhaseEnded);
        check(sp_events.count == 3 && sp_mod_flags == flags[i], @"the button's release leaves the hardware key's hold");
        sp_key_input(usages[i], @" ", @" ", NO, NO);
        check(sp_events.count == 4 && !sp_mod_flags, @"and the hardware key's release ends it");
    }

    // Landing together, the game's callback first.
    SPKeyButton *ctrl = controls.keys[0], *space = controls.keys[3];
    [sp_events removeAllObjects];
    SPTestTouch *held = touch_at(ctrl, ctrl.center), *tap = touch_at(view, game_point());
    SPTestEvent *both = event_of(@[held, tap]);
    held.testPhase = UITouchPhaseBegan;
    send_in(tap, UITouchPhaseBegan, both);
    send_in(held, UITouchPhaseBegan, both);
    check(sp_events.count == 1 && sp_mod_flags == flags[0], @"a button down with a tap is down before it, once");
    // Lifting together, the button's callback first, the tap still waiting out the chord window.
    send_in(held, UITouchPhaseEnded, both);
    send_in(tap, UITouchPhaseEnded, both);
    NSMutableArray *types = [NSMutableArray array];
    for (SPEvent *e in sp_events) {
        if (e->type == SPMouseMoved || e->type == SPLeftMouseDragged) continue;
        [types addObject:@(e->type)];
        if (e->type == SPLeftMouseDown) check((e->modifierFlags & flags[0]) == flags[0], @"a quick tap keeps its modifier");
    }
    check([types isEqual:@[@(SPFlagsChanged), @(SPLeftMouseDown), @(SPFlagsChanged), @(SPLeftMouseUp)]],
          @"a modified tap is a modified click");

    // The client moves its cursor to the middle while the joystick is held: each tap still clicks at the
    // finger, down and up, the second at the very point of the first too.
    for (int i = 0; i < 2; i++) {
        SPTestTouch *same = touch_at(view, game_point());
        send(same, UITouchPhaseBegan);
        [NSEvent sp_warpMouseTo:CGPointMake(11, 13)];
        [view sp_chord_resolve];
        CGPoint down = sp_mouse;
        [NSEvent sp_warpMouseTo:CGPointMake(11, 13)];
        send(same, UITouchPhaseEnded);
        CGPoint at = sp_from_uikit([view convertPoint:game_point() fromView:sp_window]);
        check(near(down, at) && near(sp_mouse, at), @"a tap clicks at the finger after the client moved the cursor");
        [NSEvent sp_warpMouseTo:CGPointMake(11, 13)];
    }

    // Space held through a drag moves the button and stays down.
    [sp_events removeAllObjects];
    CGPoint from = space.center;
    SPTestTouch *t = touch_at(space, from);
    send(t, UITouchPhaseBegan);
    t.at = CGPointMake(from.x - 10, from.y);
    send(t, UITouchPhaseMoved);
    check(CGPointEqualToPoint(space.center, from), @"a resting finger's drift doesn't move a button");
    t.at = CGPointMake(from.x - 30, from.y);
    send(t, UITouchPhaseMoved);
    check(CGPointEqualToPoint(space.center, from), @"a drag starts with no jump");
    t.at = CGPointMake(from.x - 90, from.y - 40);
    send(t, UITouchPhaseMoved);
    check(near(space.center, CGPointMake(from.x - 60, from.y - 40)), @"a drag moves the button");
    check(sp_events.count == 1 && sp_repeat_key, @"the key is still down while its button moves");
    send(t, UITouchPhaseEnded);
    CGPoint moved = space.center;
    layout();
    check(near(space.center, moved) && !sp_repeat_key, @"the button stays where it was dragged");
    t = touch_at(space, moved);
    send(t, UITouchPhaseBegan);
    t.at = CGPointMake(-2000, 3000);
    send(t, UITouchPhaseMoved);
    t.at = CGPointMake(-4000, 6000);
    send(t, UITouchPhaseMoved);
    send(t, UITouchPhaseEnded);
    check(CGRectContainsRect(usable(), space.frame), @"a button can't be dragged off the game");

    for (id bad in @[@"x", @[@1], @[@"a", @2], @[@(NAN), @0]]) {
        // Whatever is saved, the button is on screen.
        set(@"sp_key_ctrl_position", bad);
        layout();
        check(near(ctrl.center, ctrl_start), @"a bad position is the standard one");
    }
    set(@"sp_key_ctrl_position", @[@(-5), @9]);
    layout();
    check(CGRectContainsRect(usable(), ctrl.frame), @"an out-of-range position is on screen");
    set(@"sp_key_ctrl_position", nil);
    set(sp_keys_size_key, @1000);
    layout();
    check(ctrl.bounds.size.width == sp_keys_max_size, @"a size past the limit is the limit");
    set(sp_keys_size_key, @"x");
    layout();
    check(ctrl.bounds.size.width == sp_keys_default_size, @"a bad size is the standard one");

    t = touch_at(ctrl, ctrl.center);
    send(t, UITouchPhaseBegan);
    [controls layoutInRect:usable() keyboard:YES];
    check(controls.hidden && !sp_mod_flags, @"the keyboard hides the controls and releases their keys");
    send(t, UITouchPhaseMoved);
    send(t, UITouchPhaseEnded);
    check(!sp_mod_flags, @"and the finger still there does nothing more");
    layout();
    check(!controls.hidden, @"they're back once it's down");
}

// ---- waiting

static void fail_or(void (^done)(NSString *), dispatch_block_t body) {
    @try { body(); } @catch (NSException *e) { done(e.reason); }
}

// Polls for a state GameController brings about on its own time.
static void wait_for(BOOL (^state)(void), NSString *what, int tries, void (^done)(NSString *), dispatch_block_t then) {
    if (state()) { fail_or(done, ^{ sp_checks++; then(); }); return; }
    if (!tries) { done(what); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{
        wait_for(state, what, tries - 1, done, then);
    });
}

static void test_joystick(void (^done)(NSString *));
static void after(double s, void (^done)(NSString *), dispatch_block_t then) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(s * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ fail_or(done, then); });
}

// ---- gestures, with the addon's answer made up

static SPTestTouch *gt, *gu;  // the fingers down

static void under(int kind, CGPoint at) {
    CGSize s = sp_game_rect().size;
    CGPoint p = sp_from_uikit(at);
    sp_under_set(kind, p.x / s.width * 64, p.y / s.height * 64);
}

static int count_of(NSUInteger type) {
    int n = 0;
    for (SPEvent *e in sp_events) n += e->type == type;
    return n;
}

static CGFloat wheel(void) {
    CGFloat y = 0;
    for (SPEvent *e in sp_events) if (e->type == SPScrollWheel) y += e->scrollingDeltaY;
    return y;
}

static void land(int kind, CGPoint at) {
    [sp_events removeAllObjects];
    under(kind, at);
    gt = touch_at(view, at);
    send(gt, UITouchPhaseBegan);
}

static void drag(SPTestTouch *t, CGFloat dx, CGFloat dy) {
    for (int i = 0; i < 5; i++) {
        t.at = CGPointMake(t.at.x + dx / 5, t.at.y + dy / 5);
        send(t, UITouchPhaseMoved);
    }
}

static void test_gestures(void (^done)(NSString *)) {
    CGPoint at = CGPointMake(CGRectGetMidX(view.bounds), CGRectGetMidY(view.bounds) - 60);
    int downs = SPLeftMouseDown, rights = SPRightMouseDown;
    land(SPH_WINDOW, at);
    check(!count_of(downs) && count_of(SPMouseMoved), @"a finger only moves the cursor there at first");
    send(gt, UITouchPhaseEnded);
    check(count_of(downs) == 1 && count_of(SPLeftMouseUp) == 1, @"a tap is a click");
    land(SPH_WORLD, at);
    after(0.2, done, ^{
        check(!count_of(downs), @"no press while it's undecided");
        drag(gt, 5, 60);
        check(count_of(downs) == 1 && count_of(SPLeftMouseDragged) && !count_of(SPScrollWheel), @"a drag on the world is the left button's");
        send(gt, UITouchPhaseEnded);
        check(count_of(SPLeftMouseUp) == 1 && !sp_mouse_buttons, @"until it lifts");
        land(SPH_LIST, at);
        after(0.1, done, ^{
            drag(gt, 5, -60);
            send(gt, UITouchPhaseEnded);
            check(!count_of(downs) && fabs(wheel() + 60 * SP_LIST_SPEED) < 1, @"a drag up a list is the wheel, all of it, and no press");
            land(SPH_LIST, at);
            after(0.1, done, ^{
                drag(gt, 60, 5);
                send(gt, UITouchPhaseEnded);
                check(count_of(downs) == 1 && !count_of(SPScrollWheel), @"sideways it drags");
                land(SPH_BUTTON, at);
                after(0.1, done, ^{
                    check(count_of(downs) == 1 && !count_of(SPLeftMouseUp), @"a button is pressed while the finger's down");
                    after(0.5, done, ^{
                        check(!count_of(rights), @"and held, it stays the left one");
                        send(gt, UITouchPhaseEnded);
                        land(SPH_WINDOW, at);
                        after(0.6, done, ^{
                            check(count_of(rights) == 1 && count_of(SPRightMouseUp) == 1 && !count_of(downs), @"a hold is one right click");
                            drag(gt, 40, 40);
                            send(gt, UITouchPhaseEnded);
                            check(!count_of(downs) && !sp_mouse_buttons, @"and then nothing more");
                            land(SPH_WINDOW, at);
                            under(SPH_MOVED, at);
                            send(gt, UITouchPhaseEnded);
                            check(!count_of(downs), @"a tap on an item that moved away clicks nothing");
                            land(SPH_WINDOW, at);
                            under(SPH_MOVED, at);
                            after(0.6, done, ^{
                                send(gt, UITouchPhaseEnded);
                                check(!count_of(rights) && !count_of(downs), @"nor does a hold");
                                land(SPH_WORLD, at);
                                under(SPH_WORLD, CGPointMake(at.x / 4, at.y));
                                after(0.25, done, ^{
                                    check(count_of(downs) == 1, @"with no answer for the spot, the left button as before");
                                    send(gt, UITouchPhaseEnded);
                                    land(SPH_WORLD, at);
                                    after(0.1, done, ^{
                                        gu = touch_at(view, CGPointMake(at.x + 100, at.y));
                                        send(gu, UITouchPhaseBegan);
                                        drag(gu, 80, 0);
                                        check(!count_of(rights) && !count_of(downs) && fabs(wheel() - 80 * SP_ZOOM_SPEED) < 1, @"two fingers spreading zoom in");
                                        drag(gt, 100, 0);
                                        check(fabs(wheel() + 20 * SP_ZOOM_SPEED) < 1, @"and closing, out");
                                        send(gu, UITouchPhaseEnded);
                                        drag(gt, 0, 50);
                                        send(gt, UITouchPhaseEnded);
                                        check(!count_of(downs) && !sp_mouse_buttons, @"the finger left does nothing");
                                        land(SPH_WORLD, at);
                                        gu = touch_at(view, CGPointMake(at.x + 100, at.y));
                                        send(gu, UITouchPhaseBegan);
                                        for (int i = 0; i < 6; i++) { drag(gt, 2, 5); drag(gu, 2, 5); }
                                        check(count_of(rights) == 1 && !count_of(SPScrollWheel), @"two fingers moving together are the right button");
                                        send(gt, UITouchPhaseEnded);
                                        send(gu, UITouchPhaseEnded);
                                        check(!sp_mouse_buttons, @"until they lift");
                                        set(@"sp_gestures_off", @YES);
                                        land(SPH_LIST, at);
                                        after(0.1, done, ^{
                                            check(count_of(downs) == 1, @"turned off, a finger is the left button");
                                            send(gt, UITouchPhaseEnded);
                                            set(@"sp_gestures_off", nil);
                                            sp_under_set(SPH_UNKNOWN, 0, 0);
                                            land(SPH_UNKNOWN, at);
                                            after(0.1, done, ^{
                                                check(count_of(downs) == 1, @"and with no addon");
                                                send(gt, UITouchPhaseEnded);
                                                test_joystick(done);
                                            });
                                        });
                                    });
                                });
                            });
                        });
                    });
                });
            });
        });
    });
}

// ---- the joystick, through a real virtual controller

static CGPoint axes(void) {
    GCControllerDirectionPad *s = controls.joystick.controller.extendedGamepad.leftThumbstick;
    return CGPointMake(s.xAxis.value, s.yAxis.value);
}

static void test_hold(void (^done)(NSString *)) {
    SPJoystick *stick = controls.joystick;
    SPJoystickHandle *handle = nil;
    for (UIView *v in stick.subviews) if ([v isKindOfClass:SPJoystickHandle.class]) handle = (SPJoystickHandle *)v;
    CGPoint from = stick.center, grip = [handle convertPoint:CGPointMake(22, 22) toView:nil];
    check([view hitTest:grip withEvent:nil] == handle, @"the handle takes its own touch");
    SPTestTouch *t = touch_at(handle, grip);
    send(t, UITouchPhaseBegan);
    t.at = CGPointMake(grip.x + 60, grip.y - 60);
    send(t, UITouchPhaseMoved);
    send(t, UITouchPhaseEnded);
    check(CGPointEqualToPoint(stick.center, from), @"a drag with no hold doesn't move the joystick");
    SPTestTouch *h = touch_at(handle, grip);
    send(h, UITouchPhaseBegan);
    after(1, done, ^{
        check(!handle.highlighted, @"one second isn't enough of a hold");
        after(1.5, done, ^{
            check(handle.highlighted && CGPointEqualToPoint(stick.center, from), @"two seconds is, with no jump");
            h.at = CGPointMake(grip.x + 50, grip.y - 50);
            send(h, UITouchPhaseMoved);
            check(near(stick.center, CGPointMake(from.x + 50, from.y - 50)), @"then the joystick moves with the finger");
            send(h, UITouchPhaseEnded);
            layout();
            check(!handle.highlighted && near(stick.center, CGPointMake(from.x + 50, from.y - 50)), @"and stays there");
            check(CGPointEqualToPoint(stick.value, CGPointZero), @"moving it isn't walking");
            done(nil);
        });
    });
}

// The gamepad the simulator always lists stands in for the player's own, coming and going with the
// notifications a real one brings. (A second virtual controller can't: only one connects at a time.)
static void plug(BOOL in) {
    sp_simulator_gamepad = in;
    [NSNotificationCenter.defaultCenter postNotificationName:in ? GCControllerDidConnectNotification : GCControllerDidDisconnectNotification
                                                      object:nil];
}

static void test_gamepad(void (^done)(NSString *)) {
    SPJoystick *stick = controls.joystick;
    SPKeyButton *ctrl = controls.keys[0];
    check(!controls.hidden && stick.controller, @"the joystick's own controller doesn't hide it");
    SPTestTouch *t = touch_at(ctrl, ctrl.center);
    send(t, UITouchPhaseBegan);
    check(sp_mod_flags != 0, @"Ctrl is held as the gamepad connects");
    plug(YES);
    wait_for(^{ return controls.hidden; }, @"a gamepad doesn't hide the controls", 120, done, ^{
        check(!sp_mod_flags, @"a gamepad releases the keys held");
        check(!stick.controller, @"a gamepad disconnects the joystick's controller");
        [controls sceneActive:[NSNotification notificationWithName:@"" object:view.window.windowScene]];
        layout();
        check(controls.hidden && !stick.controller, @"coming back to the app leaves them hidden");
        plug(NO);
        wait_for(^{ return (BOOL)(!controls.hidden && stick.controller != nil); }, @"the controls don't come back without the gamepad", 120, done, ^{
            after(1, done, ^{
                check(!controls.hidden && stick.controller, @"and they stay");
                test_hold(done);
            });
        });
    });
}

static void test_joystick(void (^done)(NSString *)) {
    SPJoystick *stick = controls.joystick;
    CGFloat size = stick.bounds.size.width, r = size / 2;
    [sp_events removeAllObjects];
    CGPoint beside = CGPointMake(stick.center.x, stick.center.y - r - 20);
    UIView *margin = [view hitTest:beside withEvent:nil];
    check([margin isKindOfClass:SPJoystickShield.class], @"a near miss is the margin's");
    SPTestTouch *miss = touch_at(margin, beside);
    send(miss, UITouchPhaseBegan);
    miss.at = stick.center;
    send(miss, UITouchPhaseMoved);
    send(miss, UITouchPhaseEnded);
    check(!sp_events.count && CGPointEqualToPoint(stick.value, CGPointZero), @"and does nothing, even drifting onto the stick");
    SPTestTouch *mouse = touch_at(view, beside);
    mouse.testType = UITouchTypeIndirectPointer;
    mouse.testPhase = UITouchPhaseBegan;
    check([view hitTest:beside withEvent:event_of(@[mouse])] == view, @"a mouse's click there is the game's");
    check(!stick.controller, @"no controller before the joystick is touched");

    SPTestTouch *t = touch_at(stick, CGPointMake(stick.center.x + size, stick.center.y));
    send(t, UITouchPhaseBegan);
    wait_for(^{ return near(axes(), CGPointMake(1, 0)); }, @"the touch that connects the controller never reached it", 120, done, ^{
        CGFloat travel = size * 0.30;
        t.at = CGPointMake(stick.center.x, stick.center.y - travel * 0.56);
        send(t, UITouchPhaseMoved);
        wait_for(^{ return near(axes(), CGPointMake(0, 0.5)); }, @"half a push up isn't half the axis", 20, done, ^{
            t.at = CGPointMake(stick.center.x + travel * 0.1, stick.center.y);
            send(t, UITouchPhaseMoved);
            wait_for(^{ return near(axes(), CGPointZero); }, @"the dead zone moves the stick", 20, done, ^{
                t.at = CGPointMake(stick.center.x - size, stick.center.y + size);
                send(t, UITouchPhaseMoved);
                check(!sp_events.count, @"the joystick never clicks or moves the mouse");
                wait_for(^{ return near(axes(), CGPointMake(-M_SQRT1_2, -M_SQRT1_2)); }, @"a diagonal isn't on the circle", 20, done, ^{
                    GCController *c = stick.controller;
                    // The keyboard coming up lets go of the stick but keeps the gamepad.
                    [controls layoutInRect:usable() keyboard:YES];
                    check(stick.controller == c, @"the keyboard doesn't disconnect the controller");
                    wait_for(^{ return near(axes(), CGPointZero); }, @"the keyboard leaves the stick held", 20, done, ^{
                        layout();
                        [controls sceneInactive:[NSNotification notificationWithName:@"" object:view.window.windowScene]];
                        check(!stick.controller, @"leaving the app disconnects the controller");
                        [controls sceneActive:[NSNotification notificationWithName:@"" object:view.window.windowScene]];
                        wait_for(^{ return (BOOL)(stick.controller != nil); }, @"coming back doesn't reconnect it", 120, done, ^{
                            set(sp_joystick_enabled_key, @NO);
                            layout();
                            check(stick.hidden && !stick.controller, @"turned off, it's gone");
                            set(sp_joystick_enabled_key, @YES);
                            layout();
                            wait_for(^{ return (BOOL)(stick.controller != nil); }, @"turned on again, it doesn't connect", 120, done, ^{
                                test_gamepad(done);
                            });
                        });
                    });
                });
            });
        });
    });
}

// ---- the app

@interface SPTestScene : UIResponder <UIWindowSceneDelegate>
@end
@implementation SPTestScene
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    sp_window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    sp_window.rootViewController = sp_make_root_view_controller();
    view = (SPInputView *)sp_window.rootViewController.view;
    view.backgroundColor = UIColor.darkGrayColor;
    [sp_window makeKeyAndVisible];
    for (UIView *v in view.subviews) if ([v isKindOfClass:SPControls.class]) controls = (SPControls *)v;
    void (^done)(NSString *) = ^(NSString *error) {
        NSString *line = error ? [@"FAIL: " stringByAppendingString:error] : [NSString stringWithFormat:@"PASS: %d checks", sp_checks];
        set(sp_joystick_position_key, nil);
        set(@"sp_key_space_position", nil);
        layout();  // for the screenshot: every control, where it starts
        [line writeToFile:[NSHomeDirectory() stringByAppendingPathComponent:@"Documents/result.txt"] atomically:YES
                 encoding:NSUTF8StringEncoding error:nil];
    };
    after(1, done, ^{
        clear_settings();
        sp_events = [NSMutableArray array];
        test_keys();
        test_gestures(done);
    });
}
@end

@interface SPTestDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation SPTestDelegate
- (UISceneConfiguration *)application:(UIApplication *)app configurationForConnectingSceneSession:(UISceneSession *)session
                              options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *c = [[UISceneConfiguration alloc] initWithName:nil sessionRole:session.role];
    c.delegateClass = SPTestScene.class;
    return c;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"SPTestDelegate"); }
}
