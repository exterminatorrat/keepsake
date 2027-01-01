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
    app.launchArguments = @[@"-demo", screen, @"-probe", @"YES"];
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

// The panel at rest starts 425 above the bottom, its title 400 above it.
- (void)testPanel {
    XCUIApplication *app = [self open:@"map"];
    CGFloat w = app.frame.size.width, h = app.frame.size.height, rest = h - 400, open = 285;
    [self tap:@"tap open" at:CGPointMake(120, rest + 22) rest:2.5];
    [self tap:@"tap close" at:CGPointMake(120, open + 20) rest:2.5];
    [self drag:@"slow drag open" points:@[P(w / 2, rest), P(w / 2, rest - 220)] times:@[@1.2] hold:0.15 rest:2.5];
    [self drag:@"slow drag close" points:@[P(w / 2, open), P(w / 2, open + 220)] times:@[@1.2] hold:0.15 rest:2.5];
    [self drag:@"drag and turn back" points:@[P(w / 2, rest), P(w / 2, rest - 170), P(w / 2, rest - 10)] times:@[@0.6, @0.6] hold:0.1 rest:2.5];
    [self drag:@"flick open" points:@[P(w / 2, rest), P(w / 2, rest - 90)] times:@[@0.09] hold:0 rest:2.5];
    [self drag:@"flick close" points:@[P(w / 2, open), P(w / 2, open + 90)] times:@[@0.09] hold:0 rest:2.5];
    // Opens, is caught on the way, and is put back.
    XCPointerEventPath *tap = [self from:CGPointMake(120, rest + 22) at:0];
    [tap liftUpAtOffset:0.06];
    XCPointerEventPath *grab = [self from:CGPointMake(w / 2, rest - 60) at:0.2];
    [self move:grab from:CGPointMake(w / 2, rest - 60) to:CGPointMake(w / 2, rest + 90) start:0.25 length:0.6];
    [grab liftUpAtOffset:0.95];
    [self play:@"catch and put back" paths:@[tap, grab] rest:3];
}

- (void)testPerson {
    XCUIApplication *app = [self open:@"map"];
    CGFloat w = app.frame.size.width, h = app.frame.size.height, rest = h - 400, card = h - 290;
    [self tap:@"open a person" at:CGPointMake(125, rest + 72) rest:2.5];
    [self drag:@"swipe to the next" points:@[P(300, card + 100), P(60, card + 100)] times:@[@0.35] hold:0 rest:2.5];
    [self drag:@"card to halfway" points:@[P(w / 2, card), P(w / 2, card - 235)] times:@[@0.9] hold:0.15 rest:2.5];
    [self drag:@"halfway to open" points:@[P(w / 2, h - 530), P(w / 2, h - 720)] times:@[@0.9] hold:0.15 rest:2.5];
    [self drag:@"open to card" points:@[P(w / 2, 300), P(w / 2, 730)] times:@[@0.9] hold:0.15 rest:2.5];
    [self tap:@"back to map" at:CGPointMake(40, h > 800 ? 90 : 60) rest:2.5];
}
@end
