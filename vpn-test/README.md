# VPN Test

A tiny app that answers one question: can Sign bring its own VPN instead of LocalDevVPN, and read the installed apps through it? It shares no code with the Sign app and changes nothing in it.

## Run it

```
./build.sh <udid>                                                   # build and sign, the UDID picks a fitting certificate
xcrun devicectl device install app --device <udid> build/VPNTest.ipa
build/pair build/pairing.plist                                      # iPhone connected with a cable
```

1. Open **VPN Test** and tap **Run Test**. iOS asks once for access to the local network and whether the app may add a VPN. This already works without a pairing file.
2. Send `build/pairing.plist` to the iPhone with AirDrop, save it in Files and choose it with **Import Pairing File…**. Tap **Run Test** again.
   If that does not work, copy it into the app from the Mac:
   ```
   xcrun devicectl device copy to --device <udid> --source build/pairing.plist --domain-type appDataContainer \
     --domain-identifier local.sign.vpntest --destination "Library/Application Support/pairing.plist"
   ```
3. **Share Result** exports the log.

If iOS rejects an update with `MismatchedApplicationIdentifier`, the installed app has another certificate. Add its team, the first ten characters of the installed `application-identifier`: `./build.sh <udid> <team>`. The copy command below needs a development certificate.

Turn off other VPNs first, and use Wi-Fi.

**The pairing file gives far-reaching access to the iPhone.** Do not pass it on. Delete it on the Mac and from Files after importing it.

## What the result means

| Result | Meaning |
|---|---|
| The VPN did not start | iOS does not accept the extension with this certificate. Sign then needs LocalDevVPN. |
| The VPN started, but no port answers | iOS rejects these addresses. The test then tries addresses near the one in the Wi-Fi. |
| No announced port found | Access to the local network is off (Settings → Privacy & Security), or there is no Wi-Fi. iOS picks the port at startup, it is not always 49152. |
| A port answers, but the apps cannot be read | The pairing file is wrong or no longer valid. |
| Apps are listed | It works, and Sign can do the same. |

## Parts

| Folder | Content |
|---|---|
| `App/` | the test itself |
| `Tunnel/` | the VPN extension |
| `Pair/` | makes the pairing file on the Mac |

The approach of `Tunnel/` and its addresses are based on [LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN) (StosVPN by the SideStore Team). The addresses near the Wi-Fi are based on [this fork](https://github.com/SiamSadik/LocalDevVPN).
