# mac-controller-lag-fix

Fixes ~0.4 s input lag on some Bluetooth game controllers on macOS, and explains why it happens.

Seen with GameSir Nova Lite pads in Xbox mode, where one pad's input reaches the Mac 350–500 ms late in every app:
Chrome, Steam, SDL, Apple's GameController framework, even CrossOver. With the fix it's back to normal.

| | Default | With padfix |
|---|---|---|
| Lag between two pads pressed together (median, 3 A/B cycles) | 361–495 ms | 15 ms |

## Why

macOS's `bluetoothd` identifies Xbox-type controllers by vendor and product ID, tags them `IsBLEGameController`, and
gives them a 1.25 ms transmit window per 15 ms connection interval. That's room for about one report per interval, while
these pads produce one every 8 ms. In some states (reliably after switching modes) the pad queues every report instead of
dropping stale ones, so its queue fills and stays about 0.4 s behind. A Bluetooth capture shows the delay is already
there when packets reach the Mac's radio, and `bluetoothd`'s own log reports "HID lag issue is detected" on the
connection, but nothing acts on it.

Asking `bluetoothd` for **low connection latency** on the controller makes it renegotiate with up to a 7.5 ms window, and
the queue drains. That's all this fix does: the `padfix` helper below makes that request for every connected controller.

- [docs/bluetoothd.md](docs/bluetoothd.md): what `bluetoothd` does to game controllers (from disassembly), and what would fix it in macOS.
- [docs/evidence.md](docs/evidence.md): the captures, logs and A/B measurements.

## Use

```sh
./install.sh      # build padfix and run it at login; logs go to ~/Library/Logs/padfix.log
./uninstall.sh
```

The first run asks for Bluetooth permission. padfix checks for connected controllers every 3 seconds and holds a
low-latency request on each.

## Check whether you're affected

**PadLag.app** (`app/build.sh`) shows each controller and the live lag between two pads pressed together, with buttons
to apply the fix, restore the default (restarts `bluetoothd`; asks for your password) and run a repeated A/B test.

![PadLag](docs/padlag.png)

Or from the terminal:

```sh
clang -fobjc-arc -O2 -framework Foundation -framework IOKit -framework CoreBluetooth padlag.m -o padlag
./padlag measure        # press A on two controllers together every ~2 s
./padlag fix            # hold the fix
./padlag flips 3 20     # repeated A/B: restart bluetoothd (sudo), measure, apply fix, measure
```

You need two controllers, since the lag is measured as the gap between them. If neither lags, switch one pad's mode and
back, reconnect it, and measure again.

## Caveats

- It uses a private CoreBluetooth method (`-[CBCentralManager setDesiredConnectionLatency:forPeripheral:]`), so a macOS
  update could remove it.
- The longer 30 ms connection interval adds at most 15 ms, much less than the queue it removes. Battery use on the
  controller may be slightly higher.
- Tested on one Mac (macOS 26.5.1) with GameSir Nova Lite pads (firmware 4200). Other controllers that report as Xbox
  controllers may or may not have the queuing behaviour.
