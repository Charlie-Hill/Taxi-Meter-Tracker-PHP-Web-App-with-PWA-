# Taxi Meter for iPhone and CarPlay

A small native version of the web app, for personal use. iOS 18 or later. It signs in to the same server and uses the
same API; nothing on the backend changes.

On the phone it does what the web app does: meter, payment and receipts, jobs, route planner, trips, reports, settings
and the admin screens.

## What appears in the car

| | Needs | What you get |
|---|---|---|
| **CarPlay app** | iOS 18+ and Apple's entitlement | Meter, tariff, extras and payment; jobs: accept, navigate, call, start meter; saved routes |
| **Live Activity** | iOS 26+ | Fare, status, distance and running time on the CarPlay Dashboard during a hire |
| **Widget** | iOS 26+, touchscreen car | HIRE and STOP buttons beside the Dashboard. Add it in Settings → General → CarPlay → your car |
| **Siri** | iOS 18+ | "Start / Pause / Stop Taxi Meter" |

The CarPlay app only appears in a real car if it is signed with Apple's *CarPlay Driving Task App* entitlement, which
Apple grants to paid developer accounts on request. The other three rows work without it.

## Install with CarPlay, from Windows

You do this once. GitHub's Mac then builds and signs the app each time.

**1. Make a certificate request.** In Git Bash, from this folder: `bash signing.sh csr`

It creates `taxi-meter-signing` in your user folder. That folder holds your private key: back it up and don't share it.

**2. In [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources):**

1. **Certificates → +** → *Apple Distribution*. Upload `request.certSigningRequest` and download the `.cer`.
2. **Identifiers → +** → *App IDs* → *App*. Make two with explicit bundle IDs, using a name of your own:
   - `com.yourname.taximeter`, with **CarPlay Driving Task App** turned on (look under *Additional Capabilities* too);
   - `com.yourname.taximeter.widgets`, with nothing turned on.
3. **Devices → +**. Add your iPhone's UDID (3uTools shows it on the device page).
4. **Profiles → +** → *Ad Hoc*. Make one for each App ID, choosing the certificate and the iPhone, and download both.
   Make them after turning CarPlay on; a profile made earlier doesn't include it.

**3. Bundle the files.** Put the `.cer` and both `.mobileprovision` files in `taxi-meter-signing`, then run `bash signing.sh pack`.
It checks them, says what is wrong if anything is, and copies one long line of text.

**4. On GitHub**, go to **Settings → Secrets and variables → Actions → New repository secret**. Name it `IOS_SIGNING` and paste the text.

**5. Build.** Open **Actions → iOS app → Run workflow**. Download the **TaxiMeter** artifact when it finishes and unzip it.
In a public repository there is a second zip inside, because anyone signed in to GitHub can download it and a signed app names your
team and iPhone. `pack` shows its password, which is also in `password.txt`.

**6. Install** `TaxiMeter.ipa` with 3uTools as it is. **Don't re-sign it**, or CarPlay is lost.
If you have an older sideloaded copy, let it finish syncing and delete it first; this one counts as a separate app.

**7. Open it on the phone**, enter your server address and sign in. Allow location, with Precise Location on. Then connect to the car.
If the icon is missing, look in Settings → General → CarPlay → your car → Customise.

The profiles last a year. To renew, download new ones into the folder, remove the old ones, run `pack` and replace the secret.

## Install without CarPlay

With no `IOS_SIGNING` secret the build is unsigned. Install it with [Sideloadly](https://sideloadly.io) or 3uTools and your Apple ID, then turn on
**Settings → Privacy & Security → Developer Mode** and trust your Apple ID under **General → VPN & Device Management**.
With a free Apple ID it expires after 7 days.

## Build on a Mac

    brew install xcodegen && cd ios && xcodegen && open TaxiMeter.xcodeproj

Choose your team under Signing for both targets. To try the CarPlay app without Apple's permission, run it in the iOS Simulator and
choose **I/O → External Displays → CarPlay**.

## How it behaves

- Stay **on duty** while driving. That keeps GPS running in the background, so the widget and Siri can start a hire with the phone locked.
- Unlike the web app, the meter keeps running with the screen off or another app open.
- Run a hire on one device at a time: this app and the web app each have their own meter.
- The fare in the CarPlay app can lag by up to 10 seconds, which is Apple's refresh limit for this type of app. Stopping always shows the exact fare.
- To try the meter without driving, use **More → App settings → GPS simulator**. It works in CarPlay too.

## Code

    App/Core/     meter, tariffs and GPS filter: ports of assets/js/meter.js, tariff.js and gps.js
    App/          API and outbox, session model, CarPlay scene
    App/Screens/  phone screens
    Shared/       Live Activity data, palette, meter commands
    Widgets/      Live Activity and HIRE/STOP widget
    Tests/        replays journeys through the JavaScript and Swift meters and compares every step
    signing.sh    makes and checks the signing files, and signs the build

If you change the fare rules in the JavaScript, change `App/Core` too. The CI build fails if they disagree.
