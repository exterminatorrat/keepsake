#import <XCTest/XCTest.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>

// Check branch only. Real touches, because XCTest's own drags can't turn round or grab something that is still moving.
@interface XCPointerEventPath : NSObject
- (instancetype)initForTouchAtPoint:(CGPoint)point offset:(double)offset;
- (void)moveToPoint:(CGPoint)point atOffset:(double)offset;
- (void)liftUpAtOffset:(double)offset;
@end
@interface XCSynthesizedEventRecord : NSObject
- (instancetype)initWithName:(NSString *)name;
- (void)addPointerEventPath:(XCPointerEventPath *)path;
- (BOOL)synthesizeWithError:(NSError **)error;
@end

@interface Touches : XCTestCase
@end

@interface Touches ()
- (void)slow:(NSString *)name in:(XCUIApplication *)app from:(CGPoint)a to:(CGPoint)b speed:(CGFloat)speed;
@end

@implementation Touches {
    NSMutableString *_marks;
    CGFloat _height;
}

- (void)mark:(NSString *)name {
    [_marks appendFormat:@"%.4f,%@\n", CACurrentMediaTime(), name];
    NSLog(@"MARK %.4f,%@", CACurrentMediaTime(), name);
}

- (XCPointerEventPath *)from:(CGPoint)start at:(double)time { return [[NSClassFromString(@"XCPointerEventPath") alloc] initForTouchAtPoint:start offset:time]; }

// Moves in small steps, evenly or slowing down.
- (void)move:(XCPointerEventPath *)path from:(CGPoint)a to:(CGPoint)b start:(double)start length:(double)length {
    int steps = MAX(2, (int)(length * 120));
    for (int i = 1; i <= steps; i++) {
        double p = (double)i / steps;
        [path moveToPoint:CGPointMake(a.x + (b.x - a.x) * p, a.y + (b.y - a.y) * p) atOffset:start + length * p];
    }
}

- (void)play:(NSString *)name paths:(NSArray *)paths rest:(double)rest {
    XCSynthesizedEventRecord *record = [[NSClassFromString(@"XCSynthesizedEventRecord") alloc] initWithName:name];
    for (XCPointerEventPath *path in paths) [record addPointerEventPath:path];
    [self mark:name];
    NSError *error = nil;
    if (![record synthesizeWithError:&error]) NSLog(@"MARK failed %@ %@", name, error);
    [self mark:[name stringByAppendingString:@" up"]];
    [NSThread sleepForTimeInterval:rest];
}

- (void)tap:(NSString *)name at:(CGPoint)point rest:(double)rest {
    XCPointerEventPath *path = [self from:point at:0];
    [path liftUpAtOffset:0.06];
    [self play:name paths:@[path] rest:rest];
}

- (void)drag:(NSString *)name points:(NSArray<NSValue *> *)points times:(NSArray<NSNumber *> *)times hold:(double)hold rest:(double)rest {
    CGPoint first = points[0].CGPointValue;
    XCPointerEventPath *path = [self from:first at:0];
    double time = 0.02;
    for (NSUInteger i = 1; i < points.count; i++) {
        [self move:path from:points[i - 1].CGPointValue to:points[i].CGPointValue start:time length:times[i - 1].doubleValue];
        time += times[i - 1].doubleValue;
    }
    [path liftUpAtOffset:time + hold];
    [self play:name paths:@[path] rest:rest];
}

#define P(x, y) [NSValue valueWithCGPoint:CGPointMake(x, y)]

- (XCUIApplication *)open:(NSString *)screen {
    XCUIApplication *app = [[XCUIApplication alloc] initWithBundleIdentifier:@"org.keepsake.local-tracking"];
    app.launchArguments = @[@"-demo", screen, @"-probe", @"YES", @"-AppleLocale", @"en_IE"];
    app.launchEnvironment = @{@"TZ": @"Europe/London"};
    [app launch];
    [NSThread sleepForTimeInterval:12];
    return app;
}

- (void)setUp {
    self.continueAfterFailure = YES;
    _marks = [NSMutableString string];
    _height = UIScreen.mainScreen.bounds.size.height;
}

- (void)tearDown {
    [NSThread sleepForTimeInterval:3];
    XCTAttachment *marks = [XCTAttachment attachmentWithString:_marks];
    marks.name = @"marks";
    marks.lifetime = XCTAttachmentLifetimeKeepAlways;
    [self addAttachment:marks];
}

// Where the panel's edge is now, or what it was in the old version, which had no name for it.
- (CGFloat)edge:(XCUIApplication *)app old:(CGFloat)old {
    XCUIElement *grabber = [app descendantsMatchingType:XCUIElementTypeAny][@"panel-grabber"];
    CGFloat y = grabber.exists ? CGRectGetMinY(grabber.frame) : old;
    [_marks appendFormat:@"# edge %.1f\n", y];
    NSLog(@"EDGE %.1f", y);
    return y;
}

- (void)shot:(NSString *)name {
    XCTAttachment *picture = [XCTAttachment attachmentWithScreenshot:XCUIScreen.mainScreen.screenshot];
    picture.name = name;
    picture.lifetime = XCTAttachmentLifetimeKeepAlways;
    [self addAttachment:picture];
}

// The old panel at rest started 425 above the bottom, and 260 below the top when open.
- (void)testPanel {
    XCUIApplication *app = [self open:@"map"];
    CGFloat w = app.frame.size.width, h = app.frame.size.height, rest, open;
    rest = [self edge:app old:h - 425] + 47;
    [self tap:@"tap open" at:CGPointMake(120, rest) rest:2.5];
    open = [self edge:app old:260] + 45;
    [self tap:@"tap close" at:CGPointMake(120, open) rest:2.5];
    [self drag:@"slow drag open" points:@[P(w / 2, rest), P(w / 2, rest - 220)] times:@[@1.2] hold:0.15 rest:2.5];
    open = [self edge:app old:260] + 45;
    [self drag:@"slow drag close" points:@[P(w / 2, open), P(w / 2, open + 220)] times:@[@1.2] hold:0.15 rest:2.5];
    rest = [self edge:app old:h - 425] + 47;
    [self drag:@"drag and turn back" points:@[P(w / 2, rest), P(w / 2, rest - 170), P(w / 2, rest - 10)] times:@[@0.6, @0.6] hold:0.1 rest:2.5];
    [self drag:@"flick open" points:@[P(w / 2, rest), P(w / 2, rest - 90)] times:@[@0.09] hold:0 rest:2.5];
    open = [self edge:app old:260] + 45;
    [self drag:@"flick close" points:@[P(w / 2, open), P(w / 2, open + 90)] times:@[@0.09] hold:0 rest:2.5];
    rest = [self edge:app old:h - 425] + 47;
    // Opens, is caught on the way, and is put back.
    XCPointerEventPath *tap = [self from:CGPointMake(120, rest) at:0];
    [tap liftUpAtOffset:0.06];
    XCPointerEventPath *grab = [self from:CGPointMake(w / 2, rest - 60) at:0.2];
    [self move:grab from:CGPointMake(w / 2, rest - 60) to:CGPointMake(w / 2, rest + 90) start:0.25 length:0.6];
    [grab liftUpAtOffset:0.95];
    [self play:@"catch and put back" paths:@[tap, grab] rest:3];
}

// The same drag up and down many times, to catch one that the panel doesn't answer.
- (void)testAgain {
    XCUIApplication *app = [self open:@"map"];
    CGFloat w = app.frame.size.width, h = app.frame.size.height, rest = [self edge:app old:h - 425] + 47;
    CGFloat open = 118 + 45;
    for (int i = 0; i < 14; i++) {
        [self tap:@"up" at:CGPointMake(120, rest) rest:1.2];
        [self drag:@"down" points:@[P(w / 2, open), P(w / 2, open + 220)] times:@[@1.2] hold:0.15 rest:1.4];
        if ([self edge:app old:0] < 200) {
            [_marks appendString:@"# STUCK\n"];
            [self tap:@"tap down" at:CGPointMake(120, open) rest:1.5];
        } else if ([self edge:app old:0] > 500) {
            [self drag:@"low to middle" points:@[P(w / 2, 611 + 47), P(w / 2, 611 - 60)] times:@[@0.12] hold:0 rest:1.5];
        }
    }
}

- (void)closePerson:(XCUIApplication *)app name:(NSString *)name rest:(double)rest {
    CGRect f = app.buttons[@"close-person"].firstMatch.frame;
    [self tap:name at:CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)) rest:rest];
}

// Two people for the first time and one again, with nothing asked in between.
- (void)testOpen {
    XCUIApplication *app = [self open:@"map"];
    XCUIElementQuery *people = [app.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"identifier BEGINSWITH 'person-'"]];
    CGRect a = [people elementBoundByIndex:0].frame, b = [people elementBoundByIndex:1].frame;
    CGPoint first = CGPointMake(CGRectGetMidX(a), CGRectGetMidY(a)), second = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b));
    CGPoint cross = CGPointMake(app.frame.size.width - 32, [self edge:app old:450] + 32);
    [self tap:@"open A" at:first rest:2.5];
    [self tap:@"close A" at:cross rest:1.5];
    [self tap:@"open B" at:second rest:2.5];
    [self tap:@"close B" at:cross rest:1.5];
    [self tap:@"open A again" at:first rest:2.5];
    [self drag:@"swipe to the next" points:@[P(300, cross.y + 70), P(60, cross.y + 70)] times:@[@0.35] hold:0 rest:2];
    [self shot:@"after"];
}

- (void)testPerson {
    XCUIApplication *app = [self open:@"map"];
    CGFloat w = app.frame.size.width, h = app.frame.size.height, rest = h - 400;
    XCUIElementQuery *people = [app.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"identifier BEGINSWITH 'person-'"]];
    CGPoint second = CGPointMake(125, rest + 72);
    if (people.count > 1) { CGRect f = [people elementBoundByIndex:1].frame; second = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)); }
    [self tap:@"open a person" at:second rest:2.5];
    CGFloat card = [self edge:app old:h - 442] + 21;
    [self shot:@"person"];
    [self drag:@"swipe to the next" points:@[P(300, card + 100), P(60, card + 100)] times:@[@0.35] hold:0 rest:2.5];
    [self shot:@"next"];
    [self drag:@"flick to the one before" points:@[P(150, card + 100), P(230, card + 100)] times:@[@0.08] hold:0 rest:2.5];
    for (int i = 0; i < 3; i++) {
        [self slow:@"up by the handle" in:app from:CGPointMake(w / 2, card) to:CGPointMake(w / 2, card - 300) speed:500];
        [self slow:@"down by the handle" in:app from:CGPointMake(w / 2, [self edge:app old:118] + 21) to:CGPointMake(w / 2, card + 20) speed:500];
    }
    [self drag:@"card to open" points:@[P(w / 2, card), P(w / 2, card - 300)] times:@[@0.9] hold:0.15 rest:2.5];
    [self shot:@"person open"];
    CGFloat open = [self edge:app old:118] + 21;
    [self drag:@"open to card" points:@[P(w / 2, open), P(w / 2, open + 300)] times:@[@0.9] hold:0.15 rest:2.5];
    [self drag:@"flick open" points:@[P(w / 2, card + 60), P(w / 2, card - 40)] times:@[@0.1] hold:0 rest:2.5];
    [self drag:@"flick to card" points:@[P(w / 2, open + 60), P(w / 2, open + 160)] times:@[@0.1] hold:0 rest:2.5];
    [self closePerson:app name:@"back to map" rest:2.5];
    [self tap:@"open a person again" at:second rest:2.5];
    [self tap:@"tap on the map" at:CGPointMake(50, 330) rest:2.5];
    [self shot:@"after a tap on the map"];
    [self tap:@"open a third time" at:second rest:2.5];
    [self drag:@"pull away" points:@[P(w / 2, card), P(w / 2, card + 180)] times:@[@0.5] hold:0 rest:2.5];
    [self shot:@"after pulling away"];
}

// A drag at a walking pace, with the public call, because the made-up touches above play faster than they are told.
- (void)slow:(NSString *)name in:(XCUIApplication *)app from:(CGPoint)a to:(CGPoint)b speed:(CGFloat)speed {
    XCUICoordinate *corner = [app coordinateWithNormalizedOffset:CGVectorMake(0, 0)];
    XCUICoordinate *start = [corner coordinateWithOffset:CGVectorMake(a.x, a.y)], *end = [corner coordinateWithOffset:CGVectorMake(b.x, b.y)];
    [self mark:name];
    [start pressForDuration:0.02 thenDragToCoordinate:end withVelocity:speed thenHoldForDuration:0.3];
    [self mark:[name stringByAppendingString:@" up"]];
    [NSThread sleepForTimeInterval:2.5];
}

- (void)testSlow {
    XCUIApplication *app = [self open:@"map"];
    CGFloat w = app.frame.size.width, h = app.frame.size.height, rest = [self edge:app old:h - 425] + 47, open;
    [self slow:@"slow open" in:app from:CGPointMake(w / 2, rest) to:CGPointMake(w / 2, rest - 200) speed:160];
    open = [self edge:app old:260] + 45;
    [self slow:@"slow close" in:app from:CGPointMake(w / 2, open) to:CGPointMake(w / 2, open + 200) speed:160];
    rest = [self edge:app old:h - 425] + 47;
    // A page over the map and back must leave the map where it was.
    [self tap:@"heading to full" at:CGPointMake(120, rest - 15) rest:2.5];
    XCUIElement *all = app.buttons[@"Invite someone"].firstMatch;
    if (all.exists) {
        CGRect f = all.frame;
        [self tap:@"open a page" at:CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)) rest:2.5];
        [self slow:@"back from a page" in:app from:CGPointMake(2, 400) to:CGPointMake(w - 30, 400) speed:600];
    }
    [self shot:@"after a page"];
    if (app.buttons[@"Close"].exists) [self tap:@"close button" at:CGPointMake(38, 84) rest:2.5];
    [self tap:@"heading to middle" at:CGPointMake(120, [self edge:app old:260] + 32) rest:2.5];
    XCUIElementQuery *people = [app.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"identifier BEGINSWITH 'person-'"]];
    CGPoint second = CGPointMake(125, h - 400 + 72);
    if (people.count > 1) { CGRect f = [people elementBoundByIndex:1].frame; second = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)); }
    [self tap:@"open a person" at:second rest:2.5];
    CGFloat card = [self edge:app old:h - 442] + 121;
    [self shot:@"person"];
    [self slow:@"slow swipe to the next" in:app from:CGPointMake(330, card) to:CGPointMake(90, card) speed:240];
    [self shot:@"next"];
    [self slow:@"small swipe that returns" in:app from:CGPointMake(280, card) to:CGPointMake(220, card) speed:120];
    [self slow:@"slow swipe back" in:app from:CGPointMake(70, card) to:CGPointMake(310, card) speed:240];
    [self slow:@"person up" in:app from:CGPointMake(w / 2, card - 100) to:CGPointMake(w / 2, card - 320) speed:160];
    [self shot:@"person up"];
    [self closePerson:app name:@"back to map" rest:2.5];
}

// Every height for the first time and for the second, without asking the app anything in between.
- (void)testFirst {
    XCUIApplication *app = [self open:@"map"];
    CGFloat w = UIScreen.mainScreen.bounds.size.width;
    // Nothing is asked in between
    for (int round = 0; round < 2; round++) {
        [self tap:@"heading to full" at:CGPointMake(120, 464) rest:1.4];
        [self tap:@"heading to middle" at:CGPointMake(120, 150) rest:1.4];
        [self drag:@"flick to low" points:@[P(w / 2, 479), P(w / 2, 600)] times:@[@0.25] hold:0 rest:1.4];
        [self tap:@"handle to middle" at:CGPointMake(w / 2, 622) rest:1.4];
    }
    [self mark:app.state == XCUIApplicationStateRunningForeground ? @"still here" : @"gone"];
}

// Only what ended the app: the list at full height.
- (void)testScroll {
    XCUIApplication *app = [self open:@"map"];
    CGFloat w = app.frame.size.width, full;
    [self tap:@"handle to full" at:CGPointMake(w / 2, [self edge:app old:450] + 12) rest:2.5];
    full = [self edge:app old:267];
    [self drag:@"scroll the list" points:@[P(w / 2, full + 400), P(w / 2, full + 150)] times:@[@0.5] hold:0.2 rest:20];
    [self mark:app.state == XCUIApplicationStateRunningForeground ? @"still here" : @"gone"];
    [self shot:@"list"];
}

// Only the new panel has a low height, a handle that answers and a list that gives way.
- (void)testHeights {
    XCUIApplication *app = [self open:@"map"];
    CGFloat w = app.frame.size.width, middle = [self edge:app old:450], low, full;
    [self drag:@"middle to low" points:@[P(w / 2, middle + 47), P(w / 2, middle + 200)] times:@[@0.8] hold:0.15 rest:2.5];
    low = [self edge:app old:700];
    [self shot:@"low"];
    [self drag:@"low to middle" points:@[P(w / 2, low + 47), P(w / 2, low - 60)] times:@[@0.12] hold:0 rest:2.5];
    [self tap:@"handle to full" at:CGPointMake(w / 2, [self edge:app old:450] + 12) rest:2.5];
    full = [self edge:app old:267];
    [self drag:@"scroll the list" points:@[P(w / 2, full + 400), P(w / 2, full + 150)] times:@[@0.5] hold:0.2 rest:2.5];
    [self shot:@"list"];
    [self drag:@"scroll back" points:@[P(w / 2, full + 150), P(w / 2, full + 420)] times:@[@0.5] hold:0.2 rest:2.5];
    [self drag:@"pull the list down" points:@[P(w / 2, full + 150), P(w / 2, full + 340)] times:@[@0.5] hold:0.2 rest:2.5];
    [self tap:@"handle to full again" at:CGPointMake(w / 2, [self edge:app old:450] + 12) rest:2.5];
    [self tap:@"handle to low" at:CGPointMake(w / 2, [self edge:app old:267] + 12) rest:2.5];
    [self drag:@"past the low end" points:@[P(w / 2, low + 47), P(w / 2, low + 130)] times:@[@0.5] hold:0.2 rest:2.5];
    // The map behind still takes a finger, and the panel stays where it is.
    [self drag:@"move the map" points:@[P(w / 2, 500), P(w / 2 - 80, 420)] times:@[@0.4] hold:0.3 rest:2];
    [self tap:@"locate" at:CGPointMake(w - 38, low - 34) rest:2.5];
    [self tap:@"satellite" at:CGPointMake(w - 38, low - 90) rest:4];
    [self shot:@"satellite"];
    [self tap:@"street again" at:CGPointMake(w - 38, low - 90) rest:3];
}
// Settings: up, a page in and back, and every way down.
- (void)testSettings {
    XCUIApplication *app = [self open:@"set-home"];
    CGFloat w = app.frame.size.width;
    CGPoint gear = CGPointMake(38, 84);
    [self tap:@"settings open" at:gear rest:2.5];
    [self tap:@"location sharing" at:CGPointMake(120, 305) rest:2.5];
    [self tap:@"switch off" at:CGPointMake(w - 42, 498) rest:2];
    [self tap:@"switch on" at:CGPointMake(w - 42, 498) rest:2];
    [self tap:@"back" at:CGPointMake(32, 94) rest:2];
    [self tap:@"history" at:CGPointMake(120, 365) rest:2.5];
    [self tap:@"30 days" at:CGPointMake(280, 425) rest:1.5];
    [self tap:@"off" at:CGPointMake(48, 425) rest:1.5];
    [self tap:@"7 days" at:CGPointMake(192, 425) rest:1.5];
    [self drag:@"swipe back" points:@[P(4, 500), P(300, 500)] times:@[@0.3] hold:0 rest:2];
    [self tap:@"close" at:CGPointMake(w - 32, 94) rest:2];
    [self tap:@"open again" at:gear rest:2];
    [self drag:@"pull down and back" points:@[P(w / 2, 90), P(w / 2, 300), P(w / 2, 110)] times:@[@0.5, @0.5] hold:0.1 rest:2];
    [self drag:@"flick away" points:@[P(w / 2, 200), P(w / 2, 420)] times:@[@0.15] hold:0 rest:2];
    XCPointerEventPath *tap = [self from:gear at:0];
    [tap liftUpAtOffset:0.06];
    XCPointerEventPath *grab = [self from:CGPointMake(w / 2, 700) at:0.28];
    [self move:grab from:CGPointMake(w / 2, 700) to:CGPointMake(w / 2, 860) start:0.3 length:0.4];
    [grab liftUpAtOffset:0.75];
    [self play:@"catch on the way up" paths:@[tap, grab] rest:2.5];
    [self tap:@"open to tap outside" at:gear rest:2];
    [self tap:@"tap outside" at:CGPointMake(60, 30) rest:2];
}

- (void)testPicker {
    XCUIApplication *app = [self open:@"picker-home"];
    CGFloat w = app.frame.size.width, h = app.frame.size.height;
    CGPoint name = CGPointMake(w / 2, 84);
    [self tap:@"open" at:name rest:2.5];
    [self tap:@"tap outside" at:CGPointMake(w / 2, h - 60) rest:2];
    [self tap:@"open" at:name rest:2];
    [self drag:@"swipe up" points:@[P(w / 2, 480), P(w / 2, 250)] times:@[@0.2] hold:0 rest:2];
    [self tap:@"open" at:name rest:2];
    [self drag:@"fold and let it open" points:@[P(w / 2, 500), P(w / 2, 380), P(w / 2, 490)] times:@[@0.6, @0.6] hold:0.1 rest:2];
    [self tap:@"arrow" at:CGPointMake(w - 42, 100) rest:2];
    XCPointerEventPath *tap = [self from:name at:0];
    [tap liftUpAtOffset:0.06];
    XCPointerEventPath *grab = [self from:CGPointMake(w / 2, 200) at:0.24];
    [self move:grab from:CGPointMake(w / 2, 200) to:CGPointMake(w / 2, 120) start:0.26 length:0.3];
    [grab liftUpAtOffset:0.6];
    [self play:@"catch" paths:@[tap, grab] rest:2];
    [self tap:@"open" at:name rest:2];
    [self tap:@"School" at:CGPointMake(120, 263) rest:3];
}

- (void)testGroups {
    XCUIApplication *app = [self open:@"picker-home"];
    CGFloat w = app.frame.size.width;
    CGPoint name = CGPointMake(w / 2, 84);
    [self tap:@"open" at:name rest:2.5];
    [self tap:@"School" at:CGPointMake(120, 263) rest:3.5];
    [self tap:@"open" at:name rest:2.5];
    [self tap:@"first in the list" at:CGPointMake(120, 263) rest:3.5];
    [self tap:@"open" at:name rest:2.5];
    [self tap:@"last in the list" at:CGPointMake(120, 480) rest:3.5];
}

- (void)testStyles {
    XCUIApplication *app = [self open:@"style-home"];
    CGFloat w = app.frame.size.width, h = app.frame.size.height;
    CGPoint button = CGPointMake(w - 38, h - 311);
    for (XCUIElement *one in [app.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"label BEGINSWITH 'Map style'"]].allElementsBoundByIndex)
        button = CGPointMake(CGRectGetMidX(one.frame), CGRectGetMidY(one.frame));
    [self tap:@"open" at:button rest:3];
    [self tap:@"satellite" at:CGPointMake(w / 2, h - 185) rest:3];
    [self tap:@"automatic" at:CGPointMake(w - 75, h - 185) rest:3];
    [self tap:@"standard" at:CGPointMake(75, h - 185) rest:3];
    [self tap:@"traffic" at:CGPointMake(160, h - 54) rest:3];
    [self tap:@"traffic off" at:CGPointMake(160, h - 54) rest:2];
    [self tap:@"tap outside" at:CGPointMake(100, 300) rest:2.5];
    [self tap:@"open" at:button rest:2];
    [self drag:@"swipe down" points:@[P(w / 2, h - 270), P(w / 2, h - 120)] times:@[@0.2] hold:0 rest:2.5];
    [self tap:@"open" at:button rest:2];
    [self drag:@"pull and let back" points:@[P(w / 2, h - 270), P(w / 2, h - 210), P(w / 2, h - 268)] times:@[@0.5, @0.5] hold:0.1 rest:2];
    [self tap:@"close" at:CGPointMake(w - 40, h - 264) rest:2];
}

// Something to press, by its words, in the middle of it.
- (void)press:(NSString *)label in:(XCUIApplication *)app rest:(double)rest {
    XCUIElement *one = [app.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"label == %@", label]].firstMatch;
    XCTAssertTrue([one waitForExistenceWithTimeout:8], @"%@ is not there", label);
    CGRect f = one.frame;
    [self tap:label at:CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)) rest:rest];
}

- (void)expect:(NSString *)words in:(XCUIApplication *)app {
    XCUIElement *one = [app.staticTexts matchingPredicate:[NSPredicate predicateWithFormat:@"label CONTAINS %@", words]].firstMatch;
    XCTAssertTrue([one waitForExistenceWithTimeout:8], @"%@ is not there", words);
}

- (void)write:(NSString *)text in:(XCUIApplication *)app {
    [self mark:[@"type " stringByAppendingString:text]];
    for (NSUInteger i = 0; i < text.length; i++) [app typeText:[text substringWithRange:NSMakeRange(i, 1)]];
    [self mark:@"typed"];
    [NSThread sleepForTimeInterval:0.8];
}

// From nothing to a group of one's own that sees where you are.
- (void)testEnter {
    XCUIApplication *app = [self open:@"sign-in"];
    [app.textFields[@"Your email"].firstMatch waitForExistenceWithTimeout:8];
    CGRect field = app.textFields[@"Your email"].firstMatch.frame;
    [self tap:@"email field" at:CGPointMake(CGRectGetMidX(field), CGRectGetMidY(field)) rest:2];
    [self write:@"hannah@example" in:app];
    [self press:@"Email me a link" in:app rest:1.5];
    [self shot:@"enter-wrong"];
    [self write:@".com" in:app];
    [self press:@"Email me a link" in:app rest:3];
    [self expect:@"hannah@example.com" in:app];
    [self shot:@"enter-mail"];
    field = app.textFields[@"Or paste the link or code"].firstMatch.frame;
    [self tap:@"code field" at:CGPointMake(CGRectGetMinX(field) + 40, CGRectGetMidY(field)) rest:2];
    [self write:@"123456" in:app];
    [self write:@"\n" in:app];
    [self expect:@"What do people call you?" in:app];
    [NSThread sleepForTimeInterval:2];
    [self write:@"Hannah" in:app];
    [self shot:@"enter-name"];
    [self press:@"Continue" in:app rest:2.5];
    [self press:@"Create a group" in:app rest:2.5];
    field = app.textFields[@"Family"].firstMatch.frame;
    [self tap:@"group field" at:CGPointMake(CGRectGetMidX(field), CGRectGetMidY(field)) rest:2];
    [self write:@"Sample Family" in:app];
    [self press:@"Create group" in:app rest:3];
    [self expect:@"Invite to Sample Family" in:app];
    [self press:@"Copy" in:app rest:2.5];
    [self shot:@"enter-invite"];
    [self press:@"Close" in:app rest:2.5];
    [self expect:@"Sample Family is ready" in:app];
    [self shot:@"enter-ready"];
    [self press:@"Share my location" in:app rest:4];
    XCTAssertTrue([app.buttons[@"Explore"].firstMatch waitForExistenceWithTimeout:8]);
    [self shot:@"enter-map"];
}

// A code that isn't one, and then the right one.
- (void)testJoin {
    XCUIApplication *app = [self open:@"alone"];
    [self press:@"Join with a code" in:app rest:2.5];
    [self expect:@"Someone in the group" in:app];
    [self write:@"KEEP2463" in:app];
    [self press:@"Join" in:app rest:2.5];
    [self expect:@"This code doesn" in:app];
    [self shot:@"join-refused"];
    [self write:[NSString stringWithFormat:@"%C", (unichar)8] in:app];
    [self write:@"8" in:app];
    [self press:@"Join" in:app rest:4];
    [self expect:@"Nobody can see where you are yet." in:app];
    [self shot:@"join-joined"];
    [self press:@"Not now" in:app rest:4];
    XCTAssertTrue([app.buttons[@"Explore"].firstMatch waitForExistenceWithTimeout:8]);
    [self shot:@"join-map"];
    for (NSString *tab in @[@"Explore", @"Camera", @"Friends", @"Memories", @"Groups"]) [self press:tab in:app rest:1.2];
}

// Something with a name of its own, in the middle of it.
- (void)hit:(NSString *)identifier as:(NSString *)name in:(XCUIApplication *)app rest:(double)rest {
    XCUIElement *one = [app descendantsMatchingType:XCUIElementTypeAny][identifier].firstMatch;
    XCTAssertTrue([one waitForExistenceWithTimeout:8], @"%@ is not there", identifier);
    CGRect f = one.frame;
    [self tap:name at:CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)) rest:rest];
}

- (void)press2:(NSString *)label in:(XCUIApplication *)app rest:(double)rest {
    XCUIElement *one = [app.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"label BEGINSWITH %@", label]].firstMatch;
    XCTAssertTrue([one waitForExistenceWithTimeout:8], @"%@ is not there", label);
    CGRect f = one.frame;
    [self tap:label at:CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)) rest:rest];
}

// From someone's panel into their day, along it, to other days and back.
- (void)testDay {
    XCUIApplication *app = [self open:@"map"];
    CGFloat w = app.frame.size.width;
    [self hit:@"person-Nora" as:@"open a person" in:app rest:2.5];
    [self press2:@"View day" in:app rest:3];
    [self shot:@"day"];
    XCUIElement *ground = [app descendantsMatchingType:XCUIElementTypeAny][@"ground"].firstMatch;
    XCTAssertTrue([ground waitForExistenceWithTimeout:8]);
    CGRect g = ground.frame;
    CGFloat y = CGRectGetMidY(g);
    [self slow:@"slide along the day" in:app from:CGPointMake(w - 60, y) to:CGPointMake(60, y) speed:160];
    [self shot:@"day-slid"];
    [self drag:@"flick along the day" points:@[P(80, y), P(260, y)] times:@[@0.2] hold:0 rest:2.5];
    [self tap:@"choose a part" at:CGPointMake(w / 2 - 60, y) rest:2.5];
    [self shot:@"day-leg"];
    for (NSString *name in @[@"earlier", @"later"]) {
        if ([app descendantsMatchingType:XCUIElementTypeAny][name].firstMatch.exists) [self hit:name as:name in:app rest:1.5];
    }
    [self hit:@"whole-day" as:@"whole day" in:app rest:2.5];
    CGFloat edge = [self edge:app old:432];
    [self drag:@"day up" points:@[P(w / 2, edge + 30), P(w / 2, edge - 250)] times:@[@0.5] hold:0.1 rest:2.5];
    [self shot:@"day-full"];
    [self hit:@"leg-5" as:@"choose a row" in:app rest:2.5];
    [self shot:@"day-row"];
    edge = [self edge:app old:432];
    [self drag:@"day down" points:@[P(w / 2, edge + 30), P(w / 2, edge + 260)] times:@[@0.5] hold:0.1 rest:2.5];
    [self shot:@"day-down"];
    if (!app.buttons[@"older"].firstMatch.isHittable) {
        edge = [self edge:app old:677];
        [self tap:@"handle" at:CGPointMake(w / 2, edge + 12) rest:2.5];
    }
    XCUIElementQuery *days = [app.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"identifier BEGINSWITH 'day-' AND NOT identifier CONTAINS 'header'"]];
    NSUInteger count = days.count;
    XCTAssertTrue(count > 2);
    CGRect f = [days elementBoundByIndex:count - 2].frame;
    [self tap:@"the day before" at:CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)) rest:3];
    [self shot:@"day-before"];
    [self hit:@"older" as:@"calendar" in:app rest:2.5];
    [self shot:@"day-calendar"];
    [self press2:@"Back" in:app rest:2.5];
    [self shot:@"day-after-back"];
}

// The first thing done with a day is pulling it up, quickly. The list has to be there every time.
- (void)testFirstFold {
    for (int i = 0; i < 4; i++) {
        XCUIApplication *app = [self open:@"map"];
        CGFloat w = app.frame.size.width;
        [self hit:@"person-Nora" as:@"open a person" in:app rest:2];
        [self press2:@"View day" in:app rest:1.5];
        CGFloat edge = [self edge:app old:432];
        [self drag:@"day up" points:@[P(w / 2, edge + 30), P(w / 2, edge - 250)] times:@[i % 2 ? @0.12 : @0.5] hold:i % 2 ? 0 : 0.1 rest:2];
        [self shot:[NSString stringWithFormat:@"first-up-%d", i]];
    }
}

// A day up and down again and again. The ground has to fold every time.
- (void)testFold {
    XCUIApplication *app = [self open:@"map"];
    CGFloat w = app.frame.size.width;
    [self hit:@"person-Nora" as:@"open a person" in:app rest:2.5];
    [self press2:@"View day" in:app rest:3];
    for (int i = 0; i < 6; i++) {
        CGFloat edge = [self edge:app old:432];
        [self drag:@"day up" points:@[P(w / 2, edge + 30), P(w / 2, edge - 250)] times:@[@0.5] hold:0.1 rest:1.5];
        [self shot:[NSString stringWithFormat:@"fold-up-%d", i]];
        [self drag:@"day down" points:@[P(w / 2, 118 + 30), P(w / 2, 118 + 250)] times:@[@0.5] hold:0.1 rest:1.5];
        [self shot:[NSString stringWithFormat:@"fold-down-%d", i]];
    }
}

// Everyone's day, one person's day from it, and back.
- (void)testEveryone {
    XCUIApplication *app = [self open:@"map"];
    CGFloat w = app.frame.size.width;
    [self tap:@"handle to full" at:CGPointMake(w / 2, [self edge:app old:450] + 12) rest:2.5];
    [self hit:@"everyones-day" as:@"open everyone" in:app rest:3];
    [self shot:@"everyone"];
    [self hit:@"lane-Nora" as:@"open a lane" in:app rest:3.5];
    [self shot:@"everyone-lane"];
    [self press2:@"Back" in:app rest:3];
    [self shot:@"everyone-again"];
    if (app.buttons[@"back-everyone"].exists) [self hit:@"back-everyone" as:@"back to the map" in:app rest:2.5];
    [self shot:@"everyone-after"];
}

@end
