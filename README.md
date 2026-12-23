# ff00led

An iOS app can reach `lockdownd` on its own device by connecting to `fe80:ff00::1` on `lo0`. It works on any network, or none, without a loopback VPN.

This was inspired by [ldprobe](https://github.com/zhosix/ldprobe) by zhosix, which does this by connecting to the device's Wi-Fi or Personal Hotspot address, written as an IPv4-mapped IPv6 address.

## How it works

Normally, an app cannot connect to `lockdownd` on its own device. First is because of the sandbox, which blocks the app from connecting to port `62078` on the device itself, and second is `lockdownd`, which closes connections that apps make over `127.0.0.1` or `::1`. Therefore we need both of them to think that we're not on the same device.

1. **Getting past the sandbox:** The sandbox decides whether an `fe80::` address is local or not by comparing the address with those of the device's interfaces. The third byte of our address is `ff`, while that of `fe80::1` (the `fe80::` address of `lo0`) is `00`, so they do not match. The sandbox then sees it as not local, so the rule that blocks `62078` does not apply, and the connection is allowed.

2. `fe80:ff00::1` is in fact not a real address, but the kernel fixes that for us. `in6_embedscope` writes the interface number into the third and fourth bytes of an `fe80::` address. This replaces our `ff00`, so the connection goes to `fe80::1` on `lo0`.

3. **Getting past lockdownd:** `lockdownd` closes connections that apps makes from `127.0.0.1` or `::1`. Since ours come from `fe80::1`, it does not see us as an app on the same device either, and treats us like a computer connecting over Wi-Fi. Before iOS 26.4, that was enough. Now `lockdownd` [also checks](https://jkcoxson.com/blog/i-made-apple-mad) if that computer is really on one of the device's networks, and not on a VPN (`utun`). But since `fe80::1` belongs to `lo0`, which counts as one of them, it passes.

To see this trick in action, I implemented it as a hidden experimental feature in my [Reynard Browser](https://github.com/minh-ton/reynard-browser/commit/c9471b00a8b5b3e2be0d92b122582bb6d94d6980), which enables JIT without a loopback VPN and with any / without a network. To try it, repeatedly tap the *Reynard Browser* row in Settings to show *Experimental Features*, then open it and toggle the feature on. After that, enable JIT normally using a pairing file from [iloader](https://iloader.app/).

## iOS versions

This was only tested on iOS 26.1, however through analyzing the binaries statically of nine builds from iOS 17.4 to the latest 27.4 beta as of this writing, it seems to me that this still works on the latest iOS version!

## Try it

Open `ff00led.xcodeproj`, and run it on a device with iOS 17.4 or later. The app tries three addresses:

| Address | Expected result |
|---|---|
| `fe80:ff00::1` | Reached |
| `::ffff:<Wi-Fi or hotspot IP>` (used by ldprobe) | Reached, or Skipped without Wi-Fi and Personal Hotspot |
| `fe80::1` (to show that `ff00` really makes the difference) | Blocked, with `Operation not permitted` |

If it says Dropped, that means the app connected, but `lockdownd` did not answer. This can happen when `EnableWifiConnections`, `EnableWifiDebugging`, and `EnableWifiPairing` are all off. You can check these by connecting the device to a computer with [libimobiledevice](https://libimobiledevice.org) and run:

```sh
ideviceinfo -q com.apple.mobile.wireless_lockdown
```
