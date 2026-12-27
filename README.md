# Sash2Go for iPhone

By Zedtel Software, a division of Zedtel.

Scans a floor with the LiDAR of an iPhone or iPad, then follows you while you walk and maps how fast the Wi-Fi is. The plan and the measurements go to your own Sashinator server, and nowhere else. Pictures from the camera never leave the phone.

**An early version. It has not been tried on a real phone yet.**

## What it can and cannot do

- Draws walls, doors, windows and openings by itself, on devices with LiDAR (iPhone 12 Pro and later Pro models, iPad Pro).
- Other devices with iOS 17 can measure on a plan that is already in Sashinator: tap where you are, walk a few metres, tap again.
- Maps download speed and delay between the phone and Sashinator.
- **No signal strength.** Apple does not tell normal apps how strong the Wi-Fi is.
- One scan makes one plan. It is saved in Sashinator, under **Wi-Fi Survey → Scans**, and never replaces the plan of the floor by itself.
- Needs Sashinator 2.11 or later.

## Install

There is no App Store version. Every build makes `Sash2Go.ipa` without a signature, and you sign it with your own Apple ID while installing it, with a tool such as [xtool](https://github.com/xtool-org/xtool). With a free Apple ID the app works for 7 days, and then has to be installed again. We are currently researching how we can properly deploy an App Store version, and apologize for the inconvenience a manual build may pose.

## Connect

In Sashinator, open **Wi-Fi Survey → Phones**, and scan the QR code with the app. Only https works.

## Build

On a Mac with Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
swift test --package-path Core
xcodegen
open Sash2Go.xcodeproj
```

`Core` has everything that works without a phone: the geometry, the drawing and the connection. `App` has the rest.

## License

[GPL-3.0](LICENSE)
