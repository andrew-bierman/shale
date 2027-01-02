// Test-only: sends taps at the pace of a fast person, which XCUITest's own tap() cannot.
#import <XCTest/XCTest.h>
#import <objc/message.h>
@interface FastTaps : NSObject
@end
@implementation FastTaps
+ (NSNumber *)swipeLeft3:(NSArray<NSNumber *> *)at {   // three fingers, right to left
    id record = ((id (*)(id, SEL, id, long long))objc_msgSend)([NSClassFromString(@"XCSynthesizedEventRecord") alloc],
        NSSelectorFromString(@"initWithName:interfaceOrientation:"), @"undo", 1LL);
    for (int f = 0; f < 3; f++) {
        CGPoint p = CGPointMake(300, at[0].doubleValue + f * 60);
        id path = ((id (*)(id, SEL, CGPoint, double))objc_msgSend)([NSClassFromString(@"XCPointerEventPath") alloc],
            NSSelectorFromString(@"initForTouchAtPoint:offset:"), p, 0.0);
        for (int k = 1; k <= 10; k++)
            ((void (*)(id, SEL, CGPoint, double))objc_msgSend)(path, NSSelectorFromString(@"moveToPoint:atOffset:"), CGPointMake(300 - k * 22, p.y), k * 0.02);
        ((void (*)(id, SEL, double))objc_msgSend)(path, NSSelectorFromString(@"liftUpAtOffset:"), 0.25);
        ((void (*)(id, SEL, id))objc_msgSend)(record, NSSelectorFromString(@"addPointerEventPath:"), path);
    }
    id synth = [[XCUIDevice sharedDevice] valueForKey:@"eventSynthesizer"];
    XCTestExpectation *done = [[XCTestExpectation alloc] initWithDescription:@"swipe"];
    __block BOOL ok = NO;
    void (^completion)(BOOL, NSError *) = ^(BOOL r, NSError *e) { ok = r; if (e) NSLog(@"PROBE swipe error %@", e); [done fulfill]; };
    ((void (*)(id, SEL, id, id))objc_msgSend)(synth, NSSelectorFromString(@"synthesizeEvent:completion:"), record, completion);
    [XCTWaiter waitForExpectations:@[done] timeout:20];
    return @(ok);
}
+ (NSNumber *)send:(NSArray<NSArray<NSNumber *> *> *)taps {   // [x, y, seconds]
    id record = ((id (*)(id, SEL, id, long long))objc_msgSend)([NSClassFromString(@"XCSynthesizedEventRecord") alloc],
        NSSelectorFromString(@"initWithName:interfaceOrientation:"), @"taps", 1LL);
    for (NSArray<NSNumber *> *t in taps) {
        CGPoint p = CGPointMake(t[0].doubleValue, t[1].doubleValue); double at = t[2].doubleValue;
        id path = ((id (*)(id, SEL, CGPoint, double))objc_msgSend)([NSClassFromString(@"XCPointerEventPath") alloc],
            NSSelectorFromString(@"initForTouchAtPoint:offset:"), p, at);
        ((void (*)(id, SEL, double))objc_msgSend)(path, NSSelectorFromString(@"liftUpAtOffset:"), at + 0.04);
        ((void (*)(id, SEL, id))objc_msgSend)(record, NSSelectorFromString(@"addPointerEventPath:"), path);
    }
    id synth = [[XCUIDevice sharedDevice] valueForKey:@"eventSynthesizer"];
    XCTestExpectation *done = [[XCTestExpectation alloc] initWithDescription:@"taps"];
    __block BOOL ok = NO;
    void (^completion)(BOOL, NSError *) = ^(BOOL r, NSError *e) { ok = r; if (e) NSLog(@"PROBE taps error %@", e); [done fulfill]; };
    ((void (*)(id, SEL, id, id))objc_msgSend)(synth, NSSelectorFromString(@"synthesizeEvent:completion:"), record, completion);
    [XCTWaiter waitForExpectations:@[done] timeout:60];
    return @(ok);
}
@end
