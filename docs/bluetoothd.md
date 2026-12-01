# What bluetoothd does to game controllers, and what would fix it

Notes from disassembling `/usr/sbin/bluetoothd` on macOS 26.5.1 (25F80), arm64e slice UUID
`2C598B75-28CD-3C23-A010-F0166B1BADAC`. Addresses are for that build only. Everything here was read from the binary on
disk and from bluetoothd's own log output; nothing was modified.

## 1. Controllers are tagged by vendor and product ID

When a Bluetooth LE HID device is identified, bluetoothd adds tags to its entry in
`/Library/Bluetooth/com.apple.MobileBluetooth.ledevices.paired.db` (`PairedDevices.Tags`). The function around
`0x100744b00` compares the device's PnP vendor ID with `0x045E` (Microsoft) and its product ID, and adds
`IsXboxBLEController` and `IsBLEGameController`. A second path (around `0x1005a9a60`) adds `IsBLEGameController` based on
the HID device type. A GameSir Nova Lite in Xbox mode reports VID `0x045E` / PID `0x0B13` (an Xbox Series controller), so
it is tagged:

```
APPEARANCE_GAMEPAD,HasBuiltinServices,IsBLEGameController,IsXboxBLEController,LeIdentificationHashExist,_HID_DEVICE_
```

Removing the tag from the database by hand has no lasting effect: it's added back when the device reconnects.

## 2. Tagged controllers get a 1.25 ms connection-event window

`switchLEHIDsConnectionInterval_block_invoke` moves LE HIDs to a 15 ms connection interval. The connection-event (CE)
length it requests comes from a captured setting, then is overridden (around `0x1006a1414`):

```
ldrb w27, [x20, #0x2b]          ; CE length from the block's captured settings (observed: 4 = 2.5 ms)
bl   0x10074811c                ; "Checking if device … is Logitech Device" (VID 0x046D)
tbnz w0, #0, force
bl   0x1005ad080                ; device has tag "IsBLEGameController"?
cbz  w0, keep
force:
mov  w27, #2                    ; CE length 2 = 1.25 ms
```

bluetoothd logs the result:

```
switchLEHIDsConnectionInterval_block_invoke: LE HID "Xbox Wireless Controller" switching to 15.00 ms latency(0) appearanceValue(0x3c4) CELength(2)
new connection parameters interval 15ms-15ms, timeout=720ms, CE 2-2 latency=0
```

With the tag removed (before bluetoothd re-adds it), the same pad briefly got `CE 4-4`.

A 1.25 ms window fits roughly one data packet per 15 ms connection event, so the link carries about 66 reports a second
per controller. The Xbox-mode report descriptor declares `ReportInterval = 8000` µs (125 reports a second).

## 3. Why that causes lag

A controller that drops stale reports when it can't send them is fine on that link. One that queues them, as these pads
do in some states (reliably after switching modes), fills its queue and stays about 0.35–0.5 s behind for as long as
it's connected. The HCI capture in [evidence.md](evidence.md) shows that delay is already present when packets reach the
Mac's Bluetooth controller: notifications from both pads arrive every 15 ms, but one pad's button presses arrive about
400 ms after the other's.

macOS notices the problem but doesn't act on it. With the lag present, bluetoothd logs every few seconds:

```
HID Latency Statistics events indicated HID lag issue is detected on connection handle 0x0044, vid = 1118 (0x045e), pid = 2835 (0x0b13)
```

## 4. The workaround: ask for low connection latency

`-[CBCentralManager setDesiredConnectionLatency:forPeripheral:]` is a private CoreBluetooth method (the central-side
counterpart of the public `-[CBPeripheralManager setDesiredConnectionLatency:forCentral:]`). Any app can call it for a
peripheral it's connected to. Called with latency `0` (low) on the pad, bluetoothd renegotiates:

```
setConnectionLatency low to device "<controller UUID>"
new connection parameters interval 10ms-30ms, timeout=2000ms, CE 2-12 latency=0
Le topology - {… interval: 30 ms, latency: 0, lsto: 200, minCE: 2, maxCE: 12}
```

A window of up to 7.5 ms (12 slots) lets the pad send several queued reports per event, so the queue drains and stays
empty. Measured lag goes from ~400 ms to ~15 ms (see [evidence.md](evidence.md)). The longer 30 ms interval adds at most
15 ms of extra delay, far less than the queue it removes.

Other things that were tried and did not help: connection-option overrides
(`kCBConnectOptionOverrideMinCELength`/`MaxCELength`, which apply at connect but are replaced by the game-controller rule
a second later), the `DebugOverrideConnection{Min,Max}CELength`, `UseLowLatencyGameController` and
`EnableHIDHighPriority` defaults (the last only touched a classic-Bluetooth link), the `HIDDeviceKnownPoorBehavior` tag,
renaming the device to a name on bluetoothd's built-in device list, and IOBluetooth's
`-[IOBluetoothHostController BluetoothHCILEConnectionUpdate:…]`, which returns success but sends nothing on current
macOS.

## 5. What would fix it in macOS

In rough order of preference:

1. **Size the CE length from the device's report rate.** The HID report descriptor already declares a report interval
   (8 ms here). A 1.25 ms window at a 15 ms interval can't carry a report every 8 ms; choosing a CE length (or interval)
   that can would avoid the backlog for any controller.
2. **Don't pin game controllers to CE 2.** The non-controller default in the same code path (`CE 4`, 2.5 ms) is enough
   for two packets per event. Keeping the peripheral's requested/initial CE range (`2–12` at connect time) would be
   better still.
3. **Act on the HID lag detector.** bluetoothd already detects "HID lag issue" on the connection; it could respond by
   renegotiating a longer window, as the latency request above does.

The pad's behaviour (queuing every report rather than dropping stale ones) is arguably a firmware bug too, and genuine
Xbox controllers may not hit this at all. But the Mac's parameters are what turn that behaviour into seconds-scale
problems, and the same pads have no lag once the window is longer.
