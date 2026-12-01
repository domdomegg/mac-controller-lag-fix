# padfix

Fixes ~0.4 s input lag on some Bluetooth LE game controllers on macOS, seen with GameSir Nova Lite pads in Xbox mode.

**The cause:** macOS's `bluetoothd` gives Xbox-type BLE controllers (Microsoft VID/PID → tag `IsBLEGameController`) a
1.25 ms connection-event window per 15 ms interval. These pads report every 8 ms and, in some states, queue reports
instead of dropping stale ones, so input arrives 350–500 ms late. A Bluetooth capture shows the delay is already present
when packets reach the Mac's controller; it isn't added by macOS software.

**The fix:** asking `bluetoothd` for "low" connection latency on the pad (`-[CBCentralManager setDesiredConnectionLatency:forPeripheral:]`)
makes it renegotiate with up to a 7.5 ms window per event, and the queue drains. Measured: median 413 ms → 23 ms.

`padfix` runs in the background, finds connected controllers every 3 seconds, and holds a connection with that request.

```sh
./install.sh     # build and install as a login item; logs in ~/Library/Logs/padfix.log
./uninstall.sh
```
