// padfix: fixes ~0.4 s input lag on some Bluetooth LE game controllers on macOS.
//
// macOS (bluetoothd) gives Xbox-type BLE controllers a 1.25 ms connection-event window per 15 ms interval. Some pads
// (seen with GameSir Nova Lite in Xbox mode) report every 8 ms and, in that state, queue reports instead of dropping
// stale ones, so input arrives ~350-500 ms late. Asking bluetoothd for "low" connection latency on the pad makes it
// renegotiate with up to a 7.5 ms window, and the queue drains. This helper does that for every connected controller,
// rechecking every few seconds so pads that reconnect are covered too. It keeps its connection open: bluetoothd applies
// the request for as long as a client holds it.
#import <Foundation/Foundation.h>
#import <CoreBluetooth/CoreBluetooth.h>
@interface CBCentralManager (Private)
- (void)setDesiredConnectionLatency:(NSInteger)latency forPeripheral:(CBPeripheral *)p;   // 0 = low
@end
@interface Fixer : NSObject <CBCentralManagerDelegate>
@property CBCentralManager *cm; @property NSMutableDictionary<NSUUID *, CBPeripheral *> *held;
@end
@implementation Fixer
- (instancetype)init { if ((self = [super init])) { _held = [NSMutableDictionary new]; _cm = [[CBCentralManager alloc] initWithDelegate:self queue:nil]; } return self; }
- (void)log:(NSString *)s { printf("%s %s\n", [[[NSDate date] description] UTF8String], s.UTF8String); fflush(stdout); }
- (void)centralManagerDidUpdateState:(CBCentralManager *)c {
  [self log:[NSString stringWithFormat:@"Bluetooth state %ld", (long)c.state]];
  if (c.state == CBManagerStatePoweredOn) [self scan];
}
- (void)scan {
  if (self.cm.state != CBManagerStatePoweredOn) return;
  // HID-over-GATT is hidden from apps, but controllers also expose Device Information (180A) and Battery (180F)
  NSArray *ps = [self.cm retrieveConnectedPeripheralsWithServices:@[[CBUUID UUIDWithString:@"180A"], [CBUUID UUIDWithString:@"180F"]]];
  for (CBPeripheral *p in ps) {
    NSString *n = p.name ?: @"";
    if (!([n containsString:@"Controller"] || [n containsString:@"Gamepad"] || [n containsString:@"Xbox"])) continue;
    if (self.held[p.identifier] && p.state == CBPeripheralStateConnected) continue;
    self.held[p.identifier] = p;
    [self log:[NSString stringWithFormat:@"connecting to %@ %@", n, p.identifier.UUIDString]];
    [self.cm connectPeripheral:p options:nil];
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self scan]; });
}
- (void)centralManager:(CBCentralManager *)c didConnectPeripheral:(CBPeripheral *)p {
  [c setDesiredConnectionLatency:0 forPeripheral:p];
  [self log:[NSString stringWithFormat:@"requested low latency for %@ %@", p.name, p.identifier.UUIDString]];
}
- (void)centralManager:(CBCentralManager *)c didDisconnectPeripheral:(CBPeripheral *)p error:(NSError *)e {
  [self log:[NSString stringWithFormat:@"%@ disconnected", p.identifier.UUIDString]]; [self.held removeObjectForKey:p.identifier];
}
- (void)centralManager:(CBCentralManager *)c didFailToConnectPeripheral:(CBPeripheral *)p error:(NSError *)e {
  [self log:[NSString stringWithFormat:@"failed %@: %@", p.identifier.UUIDString, e]]; [self.held removeObjectForKey:p.identifier];
}
@end
int main(void) { @autoreleasepool { Fixer *f = [Fixer new]; (void)f; [[NSRunLoop currentRunLoop] run]; } return 0; }
