# mac-controller-lag-fix

If you use two Bluetooth game controllers on a Mac, one of them can feel sluggish: its button presses arrive about half
a second late, in every game and app. It can affect any controller that presents itself to macOS as an Xbox controller.

**Why it happens:** macOS only gives Xbox-style controllers a tiny slot to send data in, room for about one update every
15 ms. These controllers try to send one every 8 ms. If a controller queues the updates it can't send instead of
throwing them away, the queue keeps growing until every press is about 0.4 s old.

**The fix:** macOS can give a controller more room if an app asks for "low latency" on it. Doing that gives the
controller a slot about six times longer, so the queue empties straight away and the lag disappears. This repo includes
a small background helper that does it automatically.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/lag-chart-dark.svg">
  <img alt="Bar chart: median lag between two controllers pressed together was 495, 405 and 361 ms with default macOS settings, and 15 ms in every cycle with the fix" src="docs/lag-chart-light.svg">
</picture>

Apple could fix this in macOS itself. [docs/bluetoothd.md](docs/bluetoothd.md) shows where `bluetoothd` limits
controllers to the short slot, notes that it already detects the resulting lag without acting on it, and suggests three
changes that would fix it for everyone. The captures, logs and measurements behind all this are in
[docs/evidence.md](docs/evidence.md).

## Install

```sh
git clone https://github.com/domdomegg/mac-controller-lag-fix
cd mac-controller-lag-fix
./install.sh      # builds the helper and runs it at login; logs go to ~/Library/Logs/padfix.log
./uninstall.sh    # removes it
```

The first run asks for Bluetooth permission. The helper (`padfix`) checks for connected controllers every 3 seconds and
asks macOS for low latency on each.

## Check whether you're affected

**PadLag.app** (build it with `app/build.sh`) shows each controller and the live lag between two pads pressed together,
with buttons to apply the fix, restore the default (restarts `bluetoothd`; asks for your password) and run a repeated
A/B test.

![PadLag](docs/padlag.png)

Or from the terminal:

```sh
clang -fobjc-arc -O2 -framework Foundation -framework IOKit -framework CoreBluetooth padlag.m -o padlag
./padlag measure        # press A on two controllers together every ~2 s
./padlag fix            # hold the fix
./padlag flips 3 20     # repeated A/B: restart bluetoothd (sudo), measure, apply fix, measure
```

You need two controllers, since the lag is measured as the gap between them. If neither lags, switch one controller's
mode and back, reconnect it, and measure again: that reliably triggered the problem in testing.

## Caveats

- It uses a private macOS method (`-[CBCentralManager setDesiredConnectionLatency:forPeripheral:]`), so a macOS update
  could remove it.
- With the fix, macOS checks in with the controller every 30 ms instead of every 15 ms, so a press can wait up to 15 ms
  longer in the worst case. That's small next to the ~400 ms delay it removes.
- Tested on one Mac (macOS 26.5.1) with GameSir Nova Lite controllers on firmware 4200. Other controllers that present
  themselves as Xbox controllers may or may not queue their updates in the same way.
