// On-screen controls (iPhone and iPad): a left joystick, and Ctrl, Shift, Alt, and Space buttons, so a
// player with no keyboard or gamepad can walk with one thumb and modify a tap with another finger. Ported
// from the Slashplayed Enhanced fork (github.com/rollarz/slashplayed-enhanced, MIT, the same copyright).
// #included by spevent.m, before its input view, which hosts them; they press keys through its
// sp_touch_key.
//
// Each is its own UIKit view, so its touch never joins the input view's: holding one can't steer the
// camera, join a finger chord, or move the mouse. An iPhone starts with the joystick; the rest are off until turned on in the start screen's
// Settings > On-Screen Controls (apps/client/spsettings.swift has the same NSUserDefaults keys and limits),
// which can't be open while a game runs, so they're read when the controls are laid out.
//
// The joystick is a GameController virtual controller with only a left stick, its own UI hidden: the client
// reads it as it reads any gamepad, so walking is analog, and the game's own gamepad support has to be on.

static NSString *const sp_joystick_enabled_key = @"sp_joystick_enabled";
static NSString *const sp_joystick_position_key = @"sp_joystick_position";
static NSString *const sp_joystick_size_key = @"sp_joystick_size";
static NSString *const sp_keys_size_key = @"sp_keys_size";
static const CGFloat sp_joystick_default_size = 156, sp_joystick_min_size = 100, sp_joystick_max_size = 260;
static const CGPoint sp_joystick_default_position = {0.12, 1};
static const CGFloat sp_keys_default_size = 76, sp_keys_min_size = 44, sp_keys_max_size = 152;
// Around the stick: a thumb that just misses it mustn't click the world. Points, whatever the stick's size.
static const CGFloat sp_joystick_touch_margin = 52;
static const NSTimeInterval sp_joystick_move_hold = 2;
// How far a key's finger goes before it's moving the button rather than resting on it.
static const CGFloat sp_keys_drag_slop = 20;

#if TARGET_OS_SIMULATOR
// The simulator always lists a gamepad of its own, which counts only when the controls' test (appkit/test)
// has it stand in for the player's.
static BOOL sp_simulator_gamepad;
#endif

// The client has presented a frame (sploading.m sets it, on the client's thread).
static atomic_bool sp_game_presented;

static void sp_touch_key(unsigned usage, BOOL down);  // spevent.m
static void sp_controls_flush_chord(void);            // spevent.m: a chord still waiting presses its button

static UIColor *sp_controls_gold(CGFloat alpha) {
    return [UIColor colorWithRed:0.78 green:0.73 blue:0.59 alpha:alpha];
}

static UIColor *sp_controls_dark(CGFloat alpha) {
    return [UIColor colorWithWhite:0.06 alpha:alpha];
}

// What's on before anyone has chosen: the joystick on an iPhone, which rarely has a keyboard to walk with, and
// nothing on an iPad, which often does. The launcher calls it too, before its settings (same process, so the same defaults).
__attribute__((visibility("default"))) void sp_controls_defaults(void) {
    BOOL phone = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
    [NSUserDefaults.standardUserDefaults registerDefaults:@{sp_joystick_enabled_key: @(phone)}];
}

// ---- saved sizes and positions
//
// A position is the control's center as fractions of where its center can go, so it stays on screen after
// the window is resized or the phone turned over. Anything saved that isn't two numbers is the default.

static CGFloat sp_controls_size(NSString *key, CGFloat standard, CGFloat min, CGFloat max) {
    id saved = [NSUserDefaults.standardUserDefaults objectForKey:key];
    double size = [saved isKindOfClass:NSNumber.class] ? [saved doubleValue] : standard;
    return isfinite(size) ? MAX(min, MIN(max, size)) : standard;
}

static CGPoint sp_controls_position(NSString *key, CGPoint standard) {
    NSArray *saved = [NSUserDefaults.standardUserDefaults arrayForKey:key];
    if (saved.count != 2 || ![saved[0] isKindOfClass:NSNumber.class] || ![saved[1] isKindOfClass:NSNumber.class])
        return standard;
    double x = [saved[0] doubleValue], y = [saved[1] doubleValue];
    if (!isfinite(x) || !isfinite(y)) return standard;
    return CGPointMake(MAX(0, MIN(1, x)), MAX(0, MIN(1, y)));
}

// Where the center of a control of this size can go in rect, 8 pt in from its edges; CGRectNull when even
// the smallest one doesn't fit. A narrow window shrinks *size for now, not the saved one.
static CGRect sp_controls_centers(CGRect rect, CGFloat min, CGFloat *size) {
    if (CGRectIsNull(rect) || MIN(rect.size.width, rect.size.height) < min + 16) return CGRectNull;
    *size = MIN(*size, MIN(rect.size.width, rect.size.height) - 16);
    return CGRectInset(rect, *size / 2 + 8, *size / 2 + 8);
}

static CGPoint sp_controls_center(CGRect centers, CGPoint position) {
    return CGPointMake(centers.origin.x + centers.size.width * position.x,
                       centers.origin.y + centers.size.height * position.y);
}

// A drag's move: the view at center, kept in centers, and what to save for it.
static void sp_controls_move(UIView *v, CGRect centers, CGPoint center, NSString *key) {
    center.x = MAX(CGRectGetMinX(centers), MIN(CGRectGetMaxX(centers), center.x));
    center.y = MAX(CGRectGetMinY(centers), MIN(CGRectGetMaxY(centers), center.y));
    v.center = center;
    double x = centers.size.width > 0 ? (center.x - centers.origin.x) / centers.size.width : 0;
    double y = centers.size.height > 0 ? (center.y - centers.origin.y) / centers.size.height : 0;
    [NSUserDefaults.standardUserDefaults setObject:@[@(x), @(y)] forKey:key];
}

// ---- the joystick

@class SPJoystick;

// Takes the touches that begin in the margin, until they lift: one that drifts onto the stick or the game
// does nothing, and none goes up the responder chain to the input view.
@interface SPJoystickShield : UIView
@property (nonatomic, weak) SPJoystick *joystick;
@end

// Moves the stick once it's been held for sp_joystick_move_hold, its border filling meanwhile. A thumb
// reaching for the stick lands here now and then, and mustn't move it.
@interface SPJoystickHandle : UIControl
@property (nonatomic, weak) SPJoystick *joystick;
- (void)cancelTouch;
@end

@interface SPJoystick : UIView
@property (nonatomic, readonly) CGPoint value;
@property (nonatomic, readonly) GCController *controller;  // nil until it's connected
- (void)layoutInRect:(CGRect)rect;
- (void)cancelInput;
- (void)setSuspended:(BOOL)suspended;
- (BOOL)yieldToGamepad;
- (BOOL)containsStickPoint:(CGPoint)point;
- (void)beginMove:(UITouch *)touch;
- (void)moveWithTouch:(UITouch *)touch;
@end

@implementation SPJoystickShield
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGPoint p = [self.joystick convertPoint:point fromView:self];
    return [self.joystick pointInside:p withEvent:event] && ![self.joystick containsStickPoint:p];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
}
@end

@implementation SPJoystickHandle {
    UITouch *_touch;
    CGPoint _start;
    NSUInteger _hold;  // bumped at each press and cancel, so a stale hold's timer does nothing
    UILabel *_grip;
    CAShapeLayer *_progress;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = @"Move Joystick";
    self.accessibilityHint = @"Hold for two seconds, then drag.";
    _progress = [NSClassFromString(@"CAShapeLayer") layer];  // QuartzCore isn't linked, as in spwindow.m
    _progress.path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(2, 2, 40, 40) cornerRadius:10].CGPath;
    _progress.fillColor = UIColor.clearColor.CGColor;
    _progress.strokeColor = sp_controls_gold(1).CGColor;
    _progress.lineWidth = 2;
    _progress.strokeEnd = 0;
    [self.layer addSublayer:_progress];
    _grip = [[UILabel alloc] initWithFrame:CGRectMake(8, 8, 28, 28)];
    _grip.text = @"↔";
    _grip.font = [UIFont systemFontOfSize:21 weight:UIFontWeightSemibold];
    _grip.textAlignment = NSTextAlignmentCenter;
    _grip.layer.cornerRadius = 7;
    _grip.clipsToBounds = YES;
    [self addSubview:_grip];
    [self setHighlighted:NO];
    return self;
}

// Highlighted: the hold is done, and the stick moves with the finger.
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    _grip.textColor = highlighted ? sp_controls_dark(1) : sp_controls_gold(1);
    _grip.backgroundColor = highlighted ? sp_controls_gold(1) : sp_controls_dark(0.95);
}

- (void)setProgress:(CGFloat)end {
    Class tx = NSClassFromString(@"CATransaction");
    [tx begin];
    [tx setDisableActions:YES];
    _progress.strokeEnd = end;
    [tx commit];
}

- (void)cancelTouch {
    _touch = nil;
    _hold++;
    [_progress removeAllAnimations];
    [self setProgress:0];
    [self setHighlighted:NO];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *touch = touches.anyObject;
    if (_touch || touch.type == UITouchTypeIndirectPointer) return;
    _touch = touch;
    _start = [touch locationInView:self.joystick.superview];
    CABasicAnimation *fill = [NSClassFromString(@"CABasicAnimation") animationWithKeyPath:@"strokeEnd"];
    fill.fromValue = @0;
    fill.toValue = @1;
    fill.duration = sp_joystick_move_hold;
    [self setProgress:1];
    [_progress addAnimation:fill forKey:@"sp.hold"];
    NSUInteger hold = ++_hold;
    __weak SPJoystickHandle *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(sp_joystick_move_hold * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SPJoystickHandle *me = weak;
        if (!me || me->_hold != hold) return;
        [me setHighlighted:YES];
        [me.joystick beginMove:touch];
    });
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_touch || ![touches containsObject:_touch]) return;
    if (self.highlighted) {
        [self.joystick moveWithTouch:_touch];
        return;
    }
    // A resting thumb drifts a little; a drag before the hold is done was a grab at the stick.
    CGPoint at = [_touch locationInView:self.joystick.superview];
    if (hypot(at.x - _start.x, at.y - _start.y) > 12) [self cancelTouch];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_touch && [touches containsObject:_touch]) [self cancelTouch];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self touchesEnded:touches withEvent:event];
}
@end

@implementation SPJoystick {
    UIView *_knob;
    UILabel *_status;  // "!" in the knob when the controller couldn't connect
    SPJoystickHandle *_handle;
    SPJoystickShield *_shield;
    UITouch *_touch;
    GCVirtualController *_virtual;
    CGPoint _grab;     // a move's finger, from the stick's center
    CGRect _centers;
    BOOL _connected;   // _virtual has answered; before that it's connecting
    BOOL _used;        // the stick has been touched since the game's first frame
    BOOL _suspended;   // the scene isn't active
    BOOL _yielded;     // a gamepad of the player's is connected
    NSHashTable<GCController *> *_ours;  // every controller _virtual has been: one can outlast its disconnect
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.hidden = YES;
    self.layer.borderWidth = 1.5;
    self.layer.borderColor = sp_controls_gold(0.6).CGColor;
    self.backgroundColor = sp_controls_dark(0.45);
    _ours = [NSHashTable weakObjectsHashTable];
    _shield = [[SPJoystickShield alloc] init];
    _shield.joystick = self;
    _shield.multipleTouchEnabled = YES;
    [self addSubview:_shield];
    _knob = [[UIView alloc] init];
    _knob.userInteractionEnabled = NO;
    _knob.backgroundColor = sp_controls_gold(0.65);
    [self addSubview:_knob];
    _status = [[UILabel alloc] init];
    _status.textColor = sp_controls_dark(1);
    _status.textAlignment = NSTextAlignmentCenter;
    _status.font = [UIFont systemFontOfSize:24 weight:UIFontWeightSemibold];
    [_knob addSubview:_status];
    _handle = [[SPJoystickHandle alloc] initWithFrame:CGRectMake(0, 0, 44, 44)];
    _handle.joystick = self;
    [self addSubview:_handle];
    return self;
}

- (GCController *)controller {
    return _connected ? _virtual.controller : nil;
}

// v: -1..1 on each axis, y up, as GameController's.
- (void)sendValue:(CGPoint)v {
    _value = v;
    if (_connected) [_virtual setPosition:v forDirectionPadElement:GCInputLeftThumbstick];
    CGFloat size = self.bounds.size.width, travel = size * 0.30, knob = size * 0.36;
    _knob.bounds = CGRectMake(0, 0, knob, knob);
    _knob.layer.cornerRadius = knob / 2;
    _knob.center = CGPointMake(size / 2 + v.x * travel, size / 2 - v.y * travel);
    _status.frame = _knob.bounds;
}

- (void)cancelInput {
    _touch = nil;
    [self sendValue:CGPointZero];
    [_handle cancelTouch];
}

// The controller is there from the stick's first touch in the game until the stick is turned off or the app
// leaves the foreground. Not from the first frame: that can come before the client has set up its own
// gamepad handling, and a player who never touches the stick shouldn't have a gamepad connected.
- (void)updateConnection {
    if (!_used || self.hidden || _suspended || _yielded || !self.window) {
        [self cancelInput];
        [_virtual disconnect];
        _virtual = nil;
        _connected = NO;
        _status.text = nil;
        return;
    }
    if (_virtual) return;
    GCVirtualControllerConfiguration *config = [[GCVirtualControllerConfiguration alloc] init];
    config.elements = [NSSet setWithObject:GCInputLeftThumbstick];
    config.hidden = YES;  // this view draws the stick and sets its axes
    GCVirtualController *made = _virtual = [[GCVirtualController alloc] initWithConfiguration:config];
    __weak SPJoystick *weak = self;
    [made connectWithReplyHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            SPJoystick *me = weak;
            if (me && made.controller) [me->_ours addObject:made.controller];
            [me.superview.superview setNeedsLayout];  // yieldToGamepad waited for this
            if (!me || me->_virtual != made) {  // turned off, or the app left, while it connected
                [made disconnect];
                return;
            }
            if (error || !made.controller) {
                sp_stub_log([NSString stringWithFormat:@"input: the joystick's controller didn't connect (%@ %ld)",
                             error.domain, (long)error.code].UTF8String);
                [made disconnect];
                me->_virtual = nil;  // the next touch tries again
                [me cancelInput];
                me->_status.text = @"!";
                return;
            }
            sp_stub_log("input: the joystick's controller connected");
            me->_connected = YES;
            me->_status.text = nil;
            [me sendValue:me->_value];  // where the thumb that started this has got to
        });
    }];
}

// Whether a gamepad other than this one is connected, and this one's connection to match: with both there, the
// client could go on reading this one. While this one connects, its controller can be listed before it can be
// told from the player's, so the answer stays as it was until the reply.
- (BOOL)yieldToGamepad {
    if (_virtual && !_connected) return _yielded;
    BOOL other = NO;
    for (GCController *c in GCController.controllers) {
#if TARGET_OS_SIMULATOR
        if (!sp_simulator_gamepad && [c.vendorName isEqual:@"Gamepad"] && [c.productCategory isEqual:GCProductCategoryMFi]) continue;
#endif
        other |= ![_ours containsObject:c];
    }
    if (other != _yielded) {
        _yielded = other;
        sp_stub_log(other ? "input: a gamepad is connected: the on-screen controls are hidden"
                          : "input: no gamepad is connected: the on-screen controls are back");
        [self updateConnection];
    }
    return _yielded;
}

- (void)setSuspended:(BOOL)suspended {
    _suspended = suspended;
    [self updateConnection];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self updateConnection];
}

- (void)dealloc {
    [_virtual disconnect];
}

- (void)layoutInRect:(CGRect)rect {
    CGFloat size = sp_controls_size(sp_joystick_size_key, sp_joystick_default_size, sp_joystick_min_size, sp_joystick_max_size);
    CGRect centers = sp_controls_centers(rect, sp_joystick_min_size, &size);
    BOOL show = [NSUserDefaults.standardUserDefaults boolForKey:sp_joystick_enabled_key] && !CGRectIsNull(centers);
    // Resized or moved under the thumb, its old place means something else.
    if (!show || !CGRectEqualToRect(centers, _centers)) [self cancelInput];
    self.hidden = !show;
    if (show && !_handle.highlighted) {
        _centers = centers;
        self.bounds = CGRectMake(0, 0, size, size);
        self.layer.cornerRadius = size / 2;
        self.center = sp_controls_center(centers, sp_controls_position(sp_joystick_position_key, sp_joystick_default_position));
        _handle.frame = CGRectMake(size - 44, 0, 44, 44);
        _shield.frame = CGRectInset(self.bounds, -sp_joystick_touch_margin, -sp_joystick_touch_margin);
        [self sendValue:_value];
    }
    [self updateConnection];
}

- (BOOL)containsStickPoint:(CGPoint)point {
    CGFloat r = self.bounds.size.width / 2;
    return hypot(point.x - r, point.y - r) <= r || CGRectContainsPoint(_handle.frame, point);
}

// The margin too, for fingers only: a mouse's or a Pencil's click there is aimed, and goes to the game.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if ([self containsStickPoint:point]) return YES;
    if (event && event.type != UIEventTypeTouches) return NO;
    for (UITouch *t in event.allTouches) {
        CGPoint p = [t locationInView:self];
        if (t.phase == UITouchPhaseBegan && t.type != UITouchTypeDirect && hypot(p.x - point.x, p.y - point.y) < 0.5)
            return NO;
    }
    CGFloat r = self.bounds.size.width / 2;
    return hypot(point.x - r, point.y - r) <= r + sp_joystick_touch_margin;
}

// Full tilt at 30% of the stick's width from its middle, with a dead zone in the middle for a resting
// thumb's jitter; by the distance from the middle, not per axis, so every direction keeps its angle.
- (void)followTouch {
    CGPoint p = [_touch locationInView:self];
    CGFloat size = self.bounds.size.width, travel = size * 0.30;
    CGFloat x = (p.x - size / 2) / travel, y = (size / 2 - p.y) / travel, length = hypot(x, y);
    CGFloat tilt = MIN(1, MAX(0, (length - 0.12) / 0.88));
    [self sendValue:tilt > 0 ? CGPointMake(x / length * tilt, y / length * tilt) : CGPointZero];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *touch = touches.anyObject;
    if (_touch || _handle.highlighted || touch.type == UITouchTypeIndirectPointer) return;
    _touch = touch;
    _used = YES;
    _suspended = NO;  // a new touch means the scene is active, should its notification have been missed
    [self updateConnection];
    [self followTouch];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_touch && [touches containsObject:_touch]) [self followTouch];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_touch || ![touches containsObject:_touch]) return;
    _touch = nil;
    [self sendValue:CGPointZero];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self touchesEnded:touches withEvent:event];
}

// The handle's, once its hold is done.
- (void)beginMove:(UITouch *)touch {
    _touch = nil;
    [self sendValue:CGPointZero];
    CGPoint p = [touch locationInView:self.superview];
    _grab = CGPointMake(p.x - self.center.x, p.y - self.center.y);
}

- (void)moveWithTouch:(UITouch *)touch {
    CGPoint p = [touch locationInView:self.superview];
    sp_controls_move(self, _centers, CGPointMake(p.x - _grab.x, p.y - _grab.y), sp_joystick_position_key);
}
@end

// ---- the key buttons
//
// Down while it's touched, as a key is: Ctrl, Shift, or Alt held under one finger modifies another's tap, and
// Space held keeps swimming or flying up. Dragged past sp_keys_drag_slop, the button moves, its key still down.

@interface SPKeyButton : UIControl
@property (nonatomic, readonly) CGPoint standard;  // where it starts, given room
@property (nonatomic) CGPoint position;            // where it starts in this window (placeKeysInRect:)
- (instancetype)initWithName:(NSString *)name label:(NSString *)label usage:(unsigned)usage position:(CGPoint)position;
- (void)layoutInRect:(CGRect)rect;
- (void)cancelInput;
- (void)pressIfBegunIn:(UIEvent *)event;
@end

@implementation SPKeyButton {
    NSString *_enabledKey, *_positionKey;
    unsigned _usage;  // HID
    UILabel *_label;
    UITouch *_touch;
    CGPoint _start, _grab;
    CGRect _centers;
    BOOL _moving;
}

- (instancetype)initWithName:(NSString *)name label:(NSString *)label usage:(unsigned)usage position:(CGPoint)position {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _enabledKey = [NSString stringWithFormat:@"sp_key_%@_enabled", name];
    _positionKey = [NSString stringWithFormat:@"sp_key_%@_position", name];
    _usage = usage;
    _position = _standard = position;
    self.hidden = YES;
    self.layer.cornerRadius = 8;
    self.layer.borderWidth = 1.5;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton | UIAccessibilityTraitAllowsDirectInteraction;
    self.accessibilityLabel = label;
    self.accessibilityHint = @"Hold to hold the key. Drag to move the button.";
    _label = [[UILabel alloc] init];
    _label.text = label;
    _label.textAlignment = NSTextAlignmentCenter;
    _label.adjustsFontSizeToFitWidth = YES;
    _label.minimumScaleFactor = 0.5;
    [self addSubview:_label];
    [self setHighlighted:NO];
    return self;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.backgroundColor = highlighted ? sp_controls_gold(0.95) : sp_controls_dark(0.65);
    self.layer.borderColor = sp_controls_gold(highlighted ? 1 : 0.7).CGColor;
    _label.textColor = highlighted ? sp_controls_dark(1) : sp_controls_gold(1);
}

- (void)cancelInput {
    if (!_touch) return;
    _touch = nil;
    _moving = NO;
    [self setHighlighted:NO];
    sp_touch_key(_usage, NO);
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) [self cancelInput];
}

- (void)layoutInRect:(CGRect)rect {
    CGFloat size = sp_controls_size(sp_keys_size_key, sp_keys_default_size, sp_keys_min_size, sp_keys_max_size);
    CGRect centers = sp_controls_centers(rect, sp_keys_min_size, &size);
    BOOL show = [NSUserDefaults.standardUserDefaults boolForKey:_enabledKey] && !CGRectIsNull(centers);
    if (!show || !CGRectEqualToRect(centers, _centers)) [self cancelInput];
    self.hidden = !show;
    if (!show || _moving) return;
    _centers = centers;
    self.bounds = CGRectMake(0, 0, size, size);
    self.center = sp_controls_center(centers, sp_controls_position(_positionKey, _position));
    _label.frame = CGRectInset(self.bounds, 4, 0);
    _label.font = [UIFont systemFontOfSize:round(size * 0.27) weight:UIFontWeightSemibold];
}

- (void)press:(UITouch *)touch {
    if (_touch || touch.type == UITouchTypeIndirectPointer) return;
    _touch = touch;
    _start = [touch locationInView:self.superview];
    [self setHighlighted:YES];
    sp_touch_key(_usage, YES);
}

// Fingers landing together on a button and the game come in one event, the game's callback first as often as
// not: the input view asks here before it presses anything, so the click has its modifier either way.
- (void)pressIfBegunIn:(UIEvent *)event {
    for (UITouch *t in event.allTouches)
        if (t.view == self && t.phase == UITouchPhaseBegan) [self press:t];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self press:touches.anyObject];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_touch || ![touches containsObject:_touch]) return;
    CGPoint p = [_touch locationInView:self.superview];
    if (!_moving) {
        if (hypot(p.x - _start.x, p.y - _start.y) < sp_keys_drag_slop) return;
        _moving = YES;  // from here, so the button doesn't jump by the slop
        _grab = CGPointMake(p.x - self.center.x, p.y - self.center.y);
    }
    sp_controls_move(self, _centers, CGPointMake(p.x - _grab.x, p.y - _grab.y), _positionKey);
}

// A tap made with the key down may still be waiting out the chord window (spevent.m), and would go down
// without the key: it goes first.
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_touch || ![touches containsObject:_touch]) return;
    sp_controls_flush_chord();
    [self cancelInput];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_touch && [touches containsObject:_touch]) [self cancelInput];
}
@end

// ---- all of them, over the game

// Hidden until the game's first frame, and while the on-screen keyboard is up: it covers the bottom of the
// screen, where they are, and on an iPhone its zoom would magnify them with the game. Hidden that way the
// joystick's controller stays connected, so opening chat doesn't disconnect a gamepad.
@interface SPControls : UIView
@property (nonatomic, readonly) SPJoystick *joystick;
@property (nonatomic, readonly) NSArray<SPKeyButton *> *keys;  // Ctrl, Shift, Alt, Space
- (void)layoutInRect:(CGRect)rect keyboard:(BOOL)keyboard;
- (void)pressKeysBegunIn:(UIEvent *)event;
@end

@implementation SPControls

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    sp_controls_defaults();
    self.hidden = YES;
    self.multipleTouchEnabled = YES;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.layer.zPosition = 1200;  // over the game's layer, under the loading screen (1500) and the cursor (2000)
    _joystick = [[SPJoystick alloc] initWithFrame:CGRectZero];
    [self addSubview:_joystick];
    // Above the game's action bars along the bottom, and Forever's touch bars (addon/SPTouchBars, whose test has
    // these places), and moved clear of each other by placeKeysInRect:.
    _keys = @[
        [[SPKeyButton alloc] initWithName:@"ctrl" label:@"Ctrl" usage:0xE0 position:CGPointMake(0.40, 0.64)],
        [[SPKeyButton alloc] initWithName:@"shift" label:@"Shift" usage:0xE1 position:CGPointMake(0.52, 0.64)],
        [[SPKeyButton alloc] initWithName:@"alt" label:@"Alt" usage:0xE2 position:CGPointMake(0.64, 0.64)],
        [[SPKeyButton alloc] initWithName:@"space" label:@"Space" usage:0x2C position:CGPointMake(1, 0.85)],
    ];
    for (SPKeyButton *key in _keys) [self addSubview:key];  // after the joystick: over its margin
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserver:self selector:@selector(sceneInactive:) name:UISceneWillDeactivateNotification object:nil];
    [nc addObserver:self selector:@selector(sceneActive:) name:UISceneDidActivateNotification object:nil];
    for (NSNotificationName name in @[GCControllerDidConnectNotification, GCControllerDidDisconnectNotification])
        [nc addObserver:self selector:@selector(gamepadsChanged:) name:name object:nil];
    return self;
}

// Everything between the controls is the game's.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    return v == self ? nil : v;
}

- (void)cancelInput {
    [_joystick cancelInput];
    for (SPKeyButton *key in _keys) [key cancelInput];
}

// Where the keys that haven't been dragged go. Fractions alone put them on top of each other and the stick in a
// narrow window (a folded iPhone Duo's) or at a large size, so Ctrl, Shift, and Alt are moved right until each
// is clear of the one before. When that runs into Space, the three go in a row above the stick instead.
- (void)placeKeysInRect:(CGRect)rect {
    CGFloat stick = sp_controls_size(sp_joystick_size_key, sp_joystick_default_size, sp_joystick_min_size, sp_joystick_max_size);
    CGFloat size = sp_controls_size(sp_keys_size_key, sp_keys_default_size, sp_keys_min_size, sp_keys_max_size);
    CGRect sticks = sp_controls_centers(rect, sp_joystick_min_size, &stick);
    CGRect centers = sp_controls_centers(rect, sp_keys_min_size, &size);
    if (CGRectIsNull(sticks) || centers.size.width <= 0 || centers.size.height <= 0) return;
    CGPoint s = sp_controls_center(sticks, sp_joystick_default_position);
    CGFloat step = size + 8, x[3], after = s.x + stick / 2 - size / 2;
    for (int i = 0; i < 3; i++)
        after = x[i] = MAX(after + step, sp_controls_center(centers, _keys[i].standard).x);
    CGFloat y = sp_controls_center(centers, _keys[0].standard).y;
    if (after + step > sp_controls_center(centers, _keys[3].standard).x) {
        y = MAX(CGRectGetMinY(centers), s.y - stick / 2 - 8 - size / 2);
        for (int i = 0; i < 3; i++) x[i] = MIN(CGRectGetMaxX(centers), CGRectGetMinX(centers) + step * i);
    }
    for (int i = 0; i < 3; i++)
        _keys[i].position = CGPointMake((x[i] - centers.origin.x) / centers.size.width,
                                        (y - centers.origin.y) / centers.size.height);
}

// A turn later, when GCController's list has settled.
- (void)gamepadsChanged:(NSNotification *)n {
    dispatch_async(dispatch_get_main_queue(), ^{ [self.superview setNeedsLayout]; });
}

// rect: where they may go, in this view. Nowhere while the player has a gamepad connected, which does all they
// do. SP_HOVER_OFF takes out the present hook that says a frame came.
- (void)layoutInRect:(CGRect)rect keyboard:(BOOL)keyboard {
    BOOL gamepad = [_joystick yieldToGamepad];
    self.hidden = gamepad || keyboard || !(atomic_load(&sp_game_presented) || getenv("SP_HOVER_OFF"));
    if (self.hidden) {
        [self cancelInput];
        return;
    }
    [_joystick layoutInRect:rect];
    [self placeKeysInRect:rect];
    for (SPKeyButton *key in _keys) [key layoutInRect:rect];
}

- (void)pressKeysBegunIn:(UIEvent *)event {
    for (SPKeyButton *key in _keys) [key pressIfBegunIn:event];
}

// A finger down as the app leaves may never lift here: nothing stays held, in the game or on the stick.
- (void)sceneInactive:(NSNotification *)n {
    if (n.object != self.window.windowScene) return;
    [self cancelInput];
    [_joystick setSuspended:YES];
}

- (void)sceneActive:(NSNotification *)n {
    if (n.object == self.window.windowScene) [_joystick setSuspended:NO];
}
@end
