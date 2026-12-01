// padlag: measure (and A/B test the fix for) Bluetooth game-controller input lag on macOS.
//
//   padlag measure [seconds]      Press A on two controllers at the same moment, every ~2 s. Prints how much later each
//                                  press from one pad arrives than the other's, using kernel input timestamps.
//   padlag fix [seconds]          Hold a "low connection latency" request on every connected controller (the fix).
//   padlag flips [cycles] [secs]  Repeated A/B: restart bluetoothd (default parameters; asks for sudo), measure, apply
//                                  the fix, measure; repeat. Prints a table at the end.
//
// Spoken prompts use `say`; set PADLAG_SAY to another command (it gets the text as its argument) to change that.
//
// Build: clang -fobjc-arc -O2 -framework Foundation -framework IOKit -framework CoreBluetooth padlag.m -o padlag
#import <Foundation/Foundation.h>
#import <IOKit/hid/IOHIDManager.h>
#import <CoreBluetooth/CoreBluetooth.h>
#include <mach/mach_time.h>

@interface CBCentralManager (Private)
- (void)setDesiredConnectionLatency:(NSInteger)latency forPeripheral:(CBPeripheral *)p;   // 0 = low (private API)
@end

#pragma mark - speaking

static void speak(NSString *s) {
  printf(">> %s\n", s.UTF8String); fflush(stdout);
  NSString *cmd = NSProcessInfo.processInfo.environment[@"PADLAG_SAY"] ?: @"/usr/bin/say";
  NSTask *t = [NSTask new]; t.executableURL = [NSURL fileURLWithPath:cmd]; t.arguments = @[s];
  t.standardOutput = NSFileHandle.fileHandleWithNullDevice; [t launchAndReturnError:nil];
}

#pragma mark - measuring

typedef struct { double t; long dev; } Press;
static NSMutableArray<NSValue *> *gPresses;
static NSMutableDictionary<NSNumber *, NSString *> *gPads;

static double machMs(uint64_t t) { static mach_timebase_info_data_t tb; if (!tb.denom) mach_timebase_info(&tb); return (double)t * tb.numer / tb.denom / 1e6; }

static void onValue(void *ctx, IOReturn r, void *sender, IOHIDValueRef v) {
  IOHIDElementRef el = IOHIDValueGetElement(v);
  if (IOHIDElementGetUsagePage(el) != kHIDPage_Button || IOHIDElementGetUsage(el) != 1 || IOHIDValueGetIntegerValue(v) != 1) return;   // button 1 = A
  IOHIDDeviceRef d = IOHIDElementGetDevice(el);
  long loc = [(__bridge NSNumber *)IOHIDDeviceGetProperty(d, CFSTR(kIOHIDLocationIDKey)) longValue];
  Press p = { machMs(IOHIDValueGetTimeStamp(v)), loc };
  [gPresses addObject:[NSValue valueWithBytes:&p objCType:@encode(Press)]];
}

static void onDevice(void *ctx, IOReturn r, void *sender, IOHIDDeviceRef d) {
  long loc = [(__bridge NSNumber *)IOHIDDeviceGetProperty(d, CFSTR(kIOHIDLocationIDKey)) longValue];
  NSString *name = (__bridge NSString *)IOHIDDeviceGetProperty(d, CFSTR(kIOHIDProductKey)) ?: @"?";
  NSString *tr = (__bridge NSString *)IOHIDDeviceGetProperty(d, CFSTR(kIOHIDTransportKey)) ?: @"?";
  gPads[@(loc)] = [NSString stringWithFormat:@"%@ [%@] %08lx", name, tr, loc];
}

// Returns per-pair lags (ms) for presses from different pads within 700 ms, sign: positive = the later pad.
static NSArray<NSNumber *> *measure(double seconds, NSString *label, NSString **laggyPad) {
  gPresses = [NSMutableArray new]; gPads = [NSMutableDictionary new];
  IOHIDManagerRef m = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
  NSArray *match = @[@{@kIOHIDDeviceUsagePageKey: @(kHIDPage_GenericDesktop), @kIOHIDDeviceUsageKey: @(kHIDUsage_GD_GamePad)},
                     @{@kIOHIDDeviceUsagePageKey: @(kHIDPage_GenericDesktop), @kIOHIDDeviceUsageKey: @(kHIDUsage_GD_Joystick)}];
  IOHIDManagerSetDeviceMatchingMultiple(m, (__bridge CFArrayRef)match);
  IOHIDManagerRegisterDeviceMatchingCallback(m, onDevice, NULL);
  IOHIDManagerRegisterInputValueCallback(m, onValue, NULL);
  IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
  IOHIDManagerOpen(m, kIOHIDOptionsTypeNone);
  CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.3, false);
  if (gPads.count < 2) printf("   (warning: %lu controller(s) visible; need 2)\n", (unsigned long)gPads.count);
  speak([NSString stringWithFormat:@"%@. Press A on both controllers together, every two seconds.", label]);
  CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, false);
  IOHIDManagerClose(m, kIOHIDOptionsTypeNone); CFRelease(m);
  NSArray *sorted = [gPresses sortedArrayUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) {
    Press x, y; [a getValue:&x]; [b getValue:&y]; return x.t < y.t ? NSOrderedAscending : NSOrderedDescending; }];
  NSMutableArray *lags = [NSMutableArray new]; NSCountedSet *later = [NSCountedSet new];
  for (NSUInteger i = 0; i + 1 < sorted.count; i++) {
    Press a, b; [sorted[i] getValue:&a]; [sorted[i + 1] getValue:&b];
    if (a.dev != b.dev && b.t - a.t < 700) { [lags addObject:@(b.t - a.t)]; [later addObject:@(b.dev)]; i++; }
  }
  NSNumber *top = nil; NSUInteger best = 0;
  for (NSNumber *d in later) if ([later countForObject:d] > best) { best = [later countForObject:d]; top = d; }
  if (laggyPad) *laggyPad = top ? gPads[top] : nil;
  return lags;
}

static double median(NSArray<NSNumber *> *xs) {
  if (!xs.count) return NAN;
  NSArray *s = [xs sortedArrayUsingSelector:@selector(compare:)];
  return s.count % 2 ? [s[s.count / 2] doubleValue] : ([s[s.count / 2 - 1] doubleValue] + [s[s.count / 2] doubleValue]) / 2;
}

static NSString *list(NSArray<NSNumber *> *xs) {
  NSMutableArray *o = [NSMutableArray new]; for (NSNumber *x in xs) [o addObject:[NSString stringWithFormat:@"%.0f", x.doubleValue]];
  return [o componentsJoinedByString:@" "];
}

#pragma mark - the fix

@interface Fixer : NSObject <CBCentralManagerDelegate>
@property CBCentralManager *cm; @property NSMutableArray<CBPeripheral *> *held; @property int applied;
@end
@implementation Fixer
- (instancetype)init { if ((self = [super init])) { _held = [NSMutableArray new]; _cm = [[CBCentralManager alloc] initWithDelegate:self queue:nil]; } return self; }
- (void)centralManagerDidUpdateState:(CBCentralManager *)c {
  if (c.state != CBManagerStatePoweredOn) return;
  NSArray *ps = [c retrieveConnectedPeripheralsWithServices:@[[CBUUID UUIDWithString:@"180A"], [CBUUID UUIDWithString:@"180F"]]];
  for (CBPeripheral *p in ps) {
    NSString *n = p.name ?: @"";
    if (!([n containsString:@"Controller"] || [n containsString:@"Gamepad"] || [n containsString:@"Xbox"])) continue;
    [self.held addObject:p]; [c connectPeripheral:p options:nil];
  }
}
- (void)centralManager:(CBCentralManager *)c didConnectPeripheral:(CBPeripheral *)p {
  [c setDesiredConnectionLatency:0 forPeripheral:p]; self.applied++;
  printf("   fix applied: low connection latency requested for %s %s\n", p.name.UTF8String, p.identifier.UUIDString.UTF8String);
}
@end

static Fixer *applyFix(void) {
  Fixer *f = [Fixer new];
  for (int i = 0; i < 40 && f.applied == 0; i++) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]];
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.5]];   // let the parameter update land
  return f;
}

static void restartBluetoothd(void) {
  printf("   restarting bluetoothd (sudo) to restore default connection parameters...\n"); fflush(stdout);
  system("sudo /usr/bin/killall bluetoothd");
  sleep(14);   // controllers reconnect and bluetoothd's game-controller rule re-pins their parameters
}

#pragma mark - main

int main(int argc, const char **argv) {
  @autoreleasepool {
    NSString *cmd = argc > 1 ? @(argv[1]) : @"measure";
    if ([cmd isEqualToString:@"measure"]) {
      NSString *pad; NSArray *l = measure(argc > 2 ? atof(argv[2]) : 20, @"Measuring", &pad);
      printf("%lu pairs, median %.0f ms: %s\nlater pad: %s\n", (unsigned long)l.count, median(l), list(l).UTF8String, pad.UTF8String ?: "-");
    } else if ([cmd isEqualToString:@"fix"]) {
      Fixer *f = applyFix(); (void)f;
      double secs = argc > 2 ? atof(argv[2]) : 1e9;
      printf("holding the fix%s; Ctrl-C to stop\n", secs < 1e9 ? [NSString stringWithFormat:@" for %.0f s", secs].UTF8String : "");
      [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:secs]];
    } else if ([cmd isEqualToString:@"flips"]) {
      int cycles = argc > 2 ? atoi(argv[2]) : 3; double secs = argc > 3 ? atof(argv[3]) : 20;
      NSMutableArray *rows = [NSMutableArray new];
      for (int c = 1; c <= cycles; c++) {
        restartBluetoothd();
        NSArray *base = measure(secs, [NSString stringWithFormat:@"Cycle %d, default", c], nil);
        printf("   cycle %d default: median %.0f ms (%lu pairs): %s\n", c, median(base), (unsigned long)base.count, list(base).UTF8String);
        Fixer *f = applyFix();
        NSArray *fixed = measure(secs, [NSString stringWithFormat:@"Cycle %d, with fix", c], nil); (void)f;
        printf("   cycle %d fixed:   median %.0f ms (%lu pairs): %s\n", c, median(fixed), (unsigned long)fixed.count, list(fixed).UTF8String);
        [rows addObject:@[@(c), @(median(base)), @(base.count), @(median(fixed)), @(fixed.count)]];
      }
      speak(@"Done. Thanks.");
      printf("\n cycle | default median (pairs) | with fix median (pairs)\n");
      for (NSArray *r in rows) printf("   %d   |   %6.0f ms (%2d)        |   %6.0f ms (%2d)\n", [r[0] intValue], [r[1] doubleValue], [r[2] intValue], [r[3] doubleValue], [r[4] intValue]);
    } else {
      printf("usage: padlag measure [secs] | fix [secs] | flips [cycles] [secs]\n"); return 1;
    }
  }
  return 0;
}
