# Taxi Meter for iPhone and CarPlay

A small native companion to the web app, for personal use. iOS 18 or later. It signs in to the same server and uses the
same API; nothing on the backend changes. Trips, receipts, reports and settings stay in the web app.

## What appears in the car

| | Needs | What you get |
|---|---|---|
| **Live Activity** | iOS 26+ | Fare, status, distance and running time on the CarPlay Dashboard during a hire |
| **Widget** | iOS 26+, touchscreen car | HIRE and STOP buttons beside the Dashboard. Add it in Settings → General → CarPlay → your car |
| **Siri** | iOS 18+ | "Start / Pause / Stop Taxi Meter" |
| **CarPlay app** | iOS 18+ and Apple's entitlement | Meter, extras and payment, plus jobs: accept, navigate, call, start meter |

**The CarPlay app needs permission from Apple.** Its icon only appears in a real car if the app is signed with the
*driving task* entitlement, which Apple grants to paid developer accounts on request at <https://developer.apple.com/carplay>.
Personal projects may well be refused. The other three rows work without it. Once granted, uncomment the `iphoneos` line in `project.yml`.

## Install from Windows

1. On GitHub, open **Actions → iOS app**, pick the latest run and download the **TaxiMeter** artifact. Unzip it to get `TaxiMeter.ipa`.
2. Install [Sideloadly](https://sideloadly.io), connect the iPhone by USB, and sideload the `.ipa` with your Apple ID.
3. On the iPhone, turn on **Settings → Privacy & Security → Developer Mode**, then trust your Apple ID under **General → VPN & Device Management**.
4. Open the app, enter your server address and sign in. Allow location, with Precise Location on.

With a free Apple ID the app expires after 7 days; sideload it again to renew. Your sign-in and any unsynced trips are kept.

## Build on a Mac

    brew install xcodegen && cd ios && xcodegen && open TaxiMeter.xcodeproj

Choose your team under Signing for both targets. To try the CarPlay app without Apple's permission, run it in the iOS Simulator and
choose **I/O → External Displays → CarPlay**.

## How it behaves

- Stay **on duty** while driving. That keeps GPS running in the background, so the widget and Siri can start a hire with the phone locked.
- Unlike the web app, the meter keeps running with the screen off or another app open.
- Run a hire on one device at a time: this app and the web app each have their own meter.
- The fare in the CarPlay app can lag by up to 10 seconds, which is Apple's refresh limit for this type of app. Stopping always shows the exact fare.

## Code

    App/Core/   meter, tariffs and GPS filter: ports of assets/js/meter.js, tariff.js and gps.js
    App/        API and outbox, session model, phone screens, CarPlay scene
    Shared/     Live Activity data, palette, meter commands
    Widgets/    Live Activity and HIRE/STOP widget
    Tests/      replays journeys through the JavaScript and Swift meters and compares every step

If you change the fare rules in the JavaScript, change `App/Core` too. The CI build fails if they disagree.
