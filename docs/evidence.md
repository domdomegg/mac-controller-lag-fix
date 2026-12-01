# Evidence

Setup: MacBook Pro (Mac14,9, Broadcom BCM4388 Bluetooth over PCIe), macOS 26.5.1 (25F80), two GameSir Nova Lite
controllers (`ZJ-T4N_LITE`, manufacturer ZIKWAY, firmware `4200`) paired in Xbox mode over Bluetooth LE. Both report as
"Xbox Wireless Controller", VID `0x045E` / PID `0x0B13`. Device addresses below are redacted.

## The symptom

Pressing A on both pads at the same moment, the press from one pad reaches macOS about 0.35–0.5 s after the other's.
It's the same in Chrome (Gamepad API), Apple's GameController framework, SDL3, raw IOHID, and under CrossOver/Wine. Kernel
IOHID timestamps already show it, so it isn't added by any app.

It appears reliably after switching the pad's mode and back, survives re-pairing and restarting `bluetoothd`,
`BTLEServer` and `gamecontrollerd`, and isn't affected by sending the pad rumble commands.

## Where the delay is: the HCI capture

A PacketLogger capture (Bluetooth logging profile installed), pressing A on both pads together:

- Both pads deliver HID notifications to the host at the same steady pace: a median gap of 15.0 ms (p95 30 ms).
- The laggy pad's button presses arrive at the HCI layer 255–480 ms after the other pad's (17/17 presses: 255, 375, 405,
  300, 361, 391, 330, 375, 436, 285, 331, 390, 435, 360, 480, 345, 330 ms).

So the reports arrive on time, but each is about 0.4 s old: the pad sends a backlog, one report per connection event.

## The connection parameters

bluetoothd's log for the pads (redacted):

```
Le topology - {adv-addr: AA:AA:AA:AA:AA:01-Public, lmhandle: 0x44, interval: 30 ms, latency: 0, lsto: 72, minCE: 0, maxCE: 12}
new connection parameters interval 15ms-30ms, timeout=2000ms, CE 4-4 latency=0          # tag removed by hand
switchLEHIDsConnectionInterval_block_invoke: LE HID "Xbox Wireless Controller" switching to 15.00 ms … CELength(4)
switchLEHIDsConnectionInterval_block_invoke: LE HID "Xbox Wireless Controller" switching to 15.00 ms … CELength(2)   # tag back
new connection parameters interval 15ms-15ms, timeout=720ms, CE 2-2 latency=0
```

While the lag is present, bluetoothd's own detector fires every few seconds:

```
HID Latency Statistics events indicated HID lag issue is detected on connection handle 0x0044, vid = 1118 (0x045e), pid = 2835 (0x0b13)
```

## Traffic from the Mac drains the queue

Keeping a GATT read outstanding on both pads (about 15 reads a second each) lets the connection events carry more
packets. A/B test in 20 s blocks, median lag between the pads:

| Block | Off | Polling | Off | Polling |
|---|---|---|---|---|
| Median | 405 ms | 90 ms | 345 ms | 113 ms |

The first press after polling starts is still late while the queue drains, and the lag climbs back within a few seconds
of stopping.

## The fix, A/B tested

`padlag flips 3 20`: each cycle restarts `bluetoothd` (default parameters), measures for 20 s, applies the low-latency
request, and measures for 20 s.

| Cycle | Default | With fix |
|---|---|---|
| 1 | 495 ms (9 pairs) | 15 ms (9 pairs) |
| 2 | 405 ms (10 pairs) | 15 ms (11 pairs) |
| 3 | 361 ms (10 pairs) | 15 ms (11 pairs) |

The remaining 15 ms is one connection interval between the two pads: normal.

## Reproducing it

1. Pair two controllers that report as Xbox controllers over Bluetooth LE.
2. Run `./padlag measure` (or open PadLag.app) and press A on both together every couple of seconds.
3. If there's no lag, switch one pad's mode and back, reconnect it, and measure again.
4. `./padlag fix` applies the fix; `./padlag flips` runs the full A/B.
