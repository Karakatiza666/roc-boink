// Touches for the simulator test (tests/ios/game_check.py), as KIF makes them: UITouch objects with a HID event, given to
// -[UIApplication sendEvent:]. They take the way of a real touch from there on: the hit test, the recognizers of the window, the views.
// It also listens to the sound: each callback that the app gives to its output unit goes through `heard`.
// A library of the test only: the app is started with it (DYLD_INSERT_LIBRARIES), and Live/Probe.swift finds `boink_test_finger` and `boink_test_sound` by name.
#import <AudioToolbox/AudioToolbox.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <mach/mach_time.h>
#import <objc/runtime.h>
#import <stdatomic.h>

typedef CFTypeRef HIDEvent;
typedef HIDEvent (*MakeHand)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, double, double, double, double, double, Boolean, Boolean, uint32_t);
typedef HIDEvent (*MakeFinger)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, double, double, double, double, double, Boolean, Boolean, uint32_t);
typedef void (*SetInteger)(HIDEvent, uint32_t, CFIndex);
typedef void (*Append)(HIDEvent, HIDEvent, uint32_t);

@interface UITouch (Test)
- (void)setWindow:(UIWindow *)window;
- (void)setView:(UIView *)view;
- (void)setGestureView:(UIView *)view;
- (void)setTapCount:(NSUInteger)count;
- (void)setPhase:(UITouchPhase)phase;
- (void)setTimestamp:(NSTimeInterval)time;
- (void)_setLocationInWindow:(CGPoint)point resetPrevious:(BOOL)reset;
- (void)_setHidEvent:(HIDEvent)event;
@end
@interface UIEvent (Test)
- (void)_clearTouches;
- (void)_setHIDEvent:(HIDEvent)event;
- (void)_addTouch:(UITouch *)touch forDelayedDelivery:(BOOL)delayed;
@end
@interface UIApplication (Test)
- (UIEvent *)_touchesEvent;
@end

static NSMutableDictionary<NSNumber *, UITouch *> *down;

static void *hid(const char *name) {
	static void *lib;
	if (!lib) lib = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
	return dlsym(lib ?: RTLD_DEFAULT, name);
}

static HIDEvent handOf(NSArray<UITouch *> *touches) {
	MakeHand hand = (MakeHand)hid("IOHIDEventCreateDigitizerEvent");
	MakeFinger finger = (MakeFinger)hid("IOHIDEventCreateDigitizerFingerEvent");
	SetInteger set = (SetInteger)hid("IOHIDEventSetIntegerValue");
	Append append = (Append)hid("IOHIDEventAppendEvent");
	if (!hand || !finger || !set || !append) return NULL;
	const uint32_t onDisplay = 11 << 16 | 25, range = 1, touching = 2, position = 4;
	uint64_t now = mach_absolute_time();
	HIDEvent all = hand(NULL, now, 3, 0, 0, touching, 0, 0, 0, 0, 0, 0, false, true, 0);
	set(all, onDisplay, 1);
	uint32_t i = 0;
	for (UITouch *t in touches) {
		CGPoint p = [t locationInView:t.window];
		Boolean on = t.phase != UITouchPhaseEnded && t.phase != UITouchPhaseCancelled;
		HIDEvent one = finger(NULL, now, ++i, 2, t.phase == UITouchPhaseMoved ? position : range | touching, p.x, p.y, 0, 0, 0, on, on, 0);
		set(one, onDisplay, 1);
		append(all, one, 0);
		CFRelease(one);
	}
	return all;
}

/// Finger `id`: `phase` 0 down, 1 move, 2 up, 3 canceled, at `x`, `y` of the window. 1 when it went to the app.
__attribute__((visibility("default"))) int boink_test_finger(int id, int phase, double x, double y) {
	UIApplication *app = UIApplication.sharedApplication;
	UIWindow *window = nil;
	for (UIScene *s in app.connectedScenes)
		if ([s isKindOfClass:UIWindowScene.class]) window = ((UIWindowScene *)s).keyWindow ?: window;
	if (!window) return 0;
	if (!down) down = [NSMutableDictionary new];
	CGPoint at = CGPointMake(x, y);
	UITouch *t = down[@(id)];
	if (phase == 0) {
		t = [UITouch new];
		UIView *view = [window hitTest:at withEvent:nil];
		[t setWindow:window];
		[t setTapCount:1];
		[t _setLocationInWindow:at resetPrevious:YES];
		[t setView:view];
		if ([t respondsToSelector:@selector(setGestureView:)]) [t setGestureView:view];
		[t setPhase:UITouchPhaseBegan];
		// The bit "first touch of the view".
		Ivar flags = class_getInstanceVariable(UITouch.class, "_touchFlags");
		if (flags) *((char *)(__bridge void *)t + ivar_getOffset(flags)) |= 1;
		down[@(id)] = t;
	} else {
		if (!t) return 0;
		[t _setLocationInWindow:at resetPrevious:NO];
		[t setPhase:phase == 1 ? UITouchPhaseMoved : phase == 2 ? UITouchPhaseEnded : UITouchPhaseCancelled];
	}
	[t setTimestamp:NSProcessInfo.processInfo.systemUptime];
	for (NSNumber *other in down)
		if (down[other] != t) [down[other] setPhase:UITouchPhaseStationary];
	HIDEvent hand = handOf(down.allValues);
	if (!hand) return 0;
	UIEvent *event = [app _touchesEvent];
	[event _clearTouches];
	[event _setHIDEvent:hand];
	for (UITouch *one in down.allValues) {
		[one _setHidEvent:hand];
		[event _addTouch:one forDelayedDelivery:NO];
	}
	[app sendEvent:event];
	CFRelease(hand);
	if (phase >= 2) [down removeObjectForKey:@(id)];
	return 1;
}

static _Atomic(float) loudest;
// The libraries of the system have units too. Only a callback of the program itself is heard. -1: none came here.
static _Atomic(int) played = -1;
// The callbacks with no memory for the samples, and the size of the last buffer.
static _Atomic(int) empty, bytes;

static OSStatus heard(void *ctx, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 count, AudioBufferList *out) {
	const AURenderCallbackStruct *player = ctx;
	OSStatus status = player->inputProc(player->inputProcRefCon, flags, time, bus, count, out);
	float most = atomic_load(&loudest);
	for (UInt32 b = 0; out && b < out->mNumberBuffers; b++) {
		const float *sample = out->mBuffers[b].mData;
		if (!sample) atomic_fetch_add(&empty, 1);
		atomic_store(&bytes, (int)out->mBuffers[b].mDataByteSize);
		for (UInt32 i = 0; sample && i < out->mBuffers[b].mDataByteSize / 4; i++) most = fmaxf(most, fabsf(sample[i]));
	}
	atomic_store(&loudest, most);
	atomic_fetch_add(&played, count);
	return status;
}

static OSStatus setProperty(AudioUnit unit, AudioUnitPropertyID what, AudioUnitScope scope, AudioUnitElement element, const void *data, UInt32 size) {
	if (what != kAudioUnitProperty_SetRenderCallback || !data || size != sizeof(AURenderCallbackStruct)) return AudioUnitSetProperty(unit, what, scope, element, data, size);
	Dl_info from;
	const void *call = (const void *)((const AURenderCallbackStruct *)data)->inputProc;
	if (!call || !dladdr(call, &from) || strcmp(strrchr(from.dli_fname, '/') ?: "", strrchr(NSBundle.mainBundle.executablePath.UTF8String, '/'))) return AudioUnitSetProperty(unit, what, scope, element, data, size);
	// It stays, because the unit can call it at any time.
	AURenderCallbackStruct *player = malloc(sizeof *player);
	*player = *(const AURenderCallbackStruct *)data;
	AURenderCallbackStruct mine = { heard, player };
	atomic_store(&played, 0);
	return AudioUnitSetProperty(unit, what, scope, element, &mine, sizeof mine);
}

// The loader gives `setProperty` to each other library that asks for AudioUnitSetProperty.
__attribute__((used, section("__DATA,__interpose"))) static const struct { const void *mine, *old; } swap[] = { { (const void *)setProperty, (const void *)AudioUnitSetProperty } };

/// Since the last call with the same `what`: 0 the loudest sample, 1 the count of frames (-1: the app opened no device),
/// 2 the buffers with no memory. 3: the bytes of the last buffer.
__attribute__((visibility("default"))) double boink_test_sound(int what) {
	if (what == 0) return atomic_exchange(&loudest, 0);
	if (what == 2) return atomic_exchange(&empty, 0);
	if (what == 3) return atomic_load(&bytes);
	int n = atomic_load(&played);
	if (n > 0) atomic_fetch_sub(&played, n);
	return n;
}
