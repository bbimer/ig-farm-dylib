//
//  ACIOHIDEvent.m
//  SimpleAutoClicker
//
//  Dynamic-symbol IOHIDEvent synthesis based on KIF / ZSFakeTouch.
//  Resolves private IOKit HID functions via dlsym so the dylib builds cleanly
//  with both stock Xcode iOS SDK and Theos, and assigns distinct per-finger
//  identities for true simultaneous multi-touch.
//

#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <mach/mach_time.h>
#import "IOHIDEvent+KIF.h"
#import "UIEvent+KIFAdditions.h"

#define AC_IOHIDEventFieldBase(type) ((type) << 16)

#ifdef __LP64__
typedef double ACIOHIDFloat;
#else
typedef float ACIOHIDFloat;
#endif

typedef UInt32 ACIOOptionBits;
typedef uint32_t ACIOHIDDigitizerTransducerType;
typedef uint32_t ACIOHIDEventField;

enum {
    kACIOHIDDigitizerTransducerTypeFinger = 2,
    kACIOHIDDigitizerTransducerTypeHand   = 3,
};

enum {
    kACIOHIDEventTypeDigitizer = 11,
};

enum {
    kACIOHIDDigitizerEventRange    = 0x00000001,
    kACIOHIDDigitizerEventTouch    = 0x00000002,
    kACIOHIDDigitizerEventPosition = 0x00000004,
    kACIOHIDDigitizerEventCancel   = 0x00000080,
};

enum {
    kACIOHIDEventFieldDigitizerIsDisplayIntegrated = AC_IOHIDEventFieldBase(kACIOHIDEventTypeDigitizer) + 25,
};

typedef IOHIDEventRef (*AC_IOHIDEventCreateDigitizerEvent_t)(
    CFAllocatorRef allocator,
    AbsoluteTime timeStamp,
    ACIOHIDDigitizerTransducerType type,
    uint32_t index,
    uint32_t identity,
    uint32_t eventMask,
    uint32_t buttonMask,
    ACIOHIDFloat x,
    ACIOHIDFloat y,
    ACIOHIDFloat z,
    ACIOHIDFloat tipPressure,
    ACIOHIDFloat barrelPressure,
    Boolean range,
    Boolean touch,
    ACIOOptionBits options
);

typedef IOHIDEventRef (*AC_IOHIDEventCreateDigitizerFingerEventWithQuality_t)(
    CFAllocatorRef allocator,
    AbsoluteTime timeStamp,
    uint32_t index,
    uint32_t identity,
    uint32_t eventMask,
    ACIOHIDFloat x,
    ACIOHIDFloat y,
    ACIOHIDFloat z,
    ACIOHIDFloat tipPressure,
    ACIOHIDFloat twist,
    ACIOHIDFloat minorRadius,
    ACIOHIDFloat majorRadius,
    ACIOHIDFloat quality,
    ACIOHIDFloat density,
    ACIOHIDFloat irregularity,
    Boolean range,
    Boolean touch,
    ACIOOptionBits options
);

typedef void (*AC_IOHIDEventSetIntegerValue_t)(IOHIDEventRef event, ACIOHIDEventField field, int value);
typedef void (*AC_IOHIDEventAppendEvent_t)(IOHIDEventRef event, IOHIDEventRef childEvent);

static AC_IOHIDEventCreateDigitizerEvent_t sCreateDigitizerEvent = NULL;
static AC_IOHIDEventCreateDigitizerFingerEventWithQuality_t sCreateFingerEvent = NULL;
static AC_IOHIDEventSetIntegerValue_t sSetIntegerValue = NULL;
static AC_IOHIDEventAppendEvent_t sAppendEvent = NULL;

static void ACResolveIOHIDSymbolsOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        void *lookupHandle = handle ? handle : RTLD_DEFAULT;

        sCreateDigitizerEvent = (AC_IOHIDEventCreateDigitizerEvent_t)dlsym(lookupHandle, "IOHIDEventCreateDigitizerEvent");
        sCreateFingerEvent    = (AC_IOHIDEventCreateDigitizerFingerEventWithQuality_t)dlsym(lookupHandle, "IOHIDEventCreateDigitizerFingerEventWithQuality");
        sSetIntegerValue      = (AC_IOHIDEventSetIntegerValue_t)dlsym(lookupHandle, "IOHIDEventSetIntegerValue");
        sAppendEvent          = (AC_IOHIDEventAppendEvent_t)dlsym(lookupHandle, "IOHIDEventAppendEvent");
    });
}

IOHIDEventRef kif_IOHIDEventWithTouches(NSArray *touches) {
    ACResolveIOHIDSymbolsOnce();
    if (!sCreateDigitizerEvent || !sCreateFingerEvent || !sSetIntegerValue || !sAppendEvent) {
        return NULL;
    }

    uint64_t abTime = mach_absolute_time();
    AbsoluteTime timeStamp;
    timeStamp.hi = (UInt32)(abTime >> 32);
    timeStamp.lo = (UInt32)(abTime);

    BOOL anyActiveTouch = NO;
    for (UITouch *touch in touches) {
        if (touch.phase != UITouchPhaseEnded && touch.phase != UITouchPhaseCancelled) {
            anyActiveTouch = YES;
            break;
        }
    }

    IOHIDEventRef handEvent = sCreateDigitizerEvent(
        kCFAllocatorDefault,
        timeStamp,
        kACIOHIDDigitizerTransducerTypeHand,
        0,
        0,
        kACIOHIDDigitizerEventTouch,
        0,
        0.0, 0.0, 0.0,
        0.0, 0.0,
        anyActiveTouch ? true : false,
        anyActiveTouch ? true : false,
        0
    );
    if (!handEvent) {
        return NULL;
    }

    sSetIntegerValue(handEvent, kACIOHIDEventFieldDigitizerIsDisplayIntegrated, 1);

    NSUInteger count = touches.count;
    for (NSUInteger idx = 0; idx < count; idx++) {
        UITouch *touch = touches[idx];
        uint32_t eventMask = 0;
        if (touch.phase == UITouchPhaseMoved) {
            eventMask = kACIOHIDDigitizerEventPosition;
        } else if (touch.phase == UITouchPhaseCancelled) {
            eventMask = kACIOHIDDigitizerEventCancel | kACIOHIDDigitizerEventRange | kACIOHIDDigitizerEventTouch;
        } else {
            eventMask = kACIOHIDDigitizerEventRange | kACIOHIDDigitizerEventTouch;
        }

        Boolean isTouching = (touch.phase == UITouchPhaseEnded || touch.phase == UITouchPhaseCancelled) ? false : true;
        CGPoint touchLocation = touch.window ? [touch locationInView:touch.window] : CGPointZero;

        uint32_t fingerIndex = (uint32_t)(idx + 1);
        uint32_t fingerIdentity = (uint32_t)(idx + 2);

        IOHIDEventRef fingerEvent = sCreateFingerEvent(
            kCFAllocatorDefault,
            timeStamp,
            fingerIndex,
            fingerIdentity,
            eventMask,
            (ACIOHIDFloat)touchLocation.x,
            (ACIOHIDFloat)touchLocation.y,
            0.0,
            isTouching ? 0.5 : 0.0,
            0.0,
            5.0,
            5.0,
            1.0,
            1.0,
            1.0,
            isTouching,
            isTouching,
            0
        );

        if (fingerEvent) {
            sSetIntegerValue(fingerEvent, kACIOHIDEventFieldDigitizerIsDisplayIntegrated, 1);
            sAppendEvent(handEvent, fingerEvent);
            CFRelease(fingerEvent);
        }
    }

    return handEvent;
}

@interface UIEvent (ACPrivateHIDSetter)
- (void)_setHIDEvent:(IOHIDEventRef)event;
@end

@implementation UIEvent (KIFAdditions)

- (void)kif_setEventWithTouches:(NSArray *)touches {
    IOHIDEventRef event = kif_IOHIDEventWithTouches(touches);
    if (event) {
        if ([self respondsToSelector:@selector(_setHIDEvent:)]) {
            [self _setHIDEvent:event];
        }
        CFRelease(event);
    }
}

@end

