# Taxi Meter

A self-hosted taxi app for UK drivers and small operators. It has a GPS meter with council-style tariffs, a speedometer, PDF receipts, saved routes, web bookings with live tracking, and reports. It works as an installable app on iPhone and in any desktop browser.

It's built with plain PHP, MySQL and vanilla JavaScript. There's no build step and nothing to compile, so you can deploy it by FTP.

![Desktop meter](docs/screenshots/desktop-meter.jpg)

---

## The app

### Meter

Tap **Hire** to start the meter. The fare runs from the GPS: a starting charge, then the distance or waiting-time rate, whichever is greater, just like a hackney meter. The tariff is chosen automatically (day, night/Sunday, bank holiday/Christmas) and can be overridden. Tap the extras to add them; long-press removes one. **Stop** opens the payment screen: cash/card/account, a change calculator, tips and discounts.

The meter keeps running offline and survives the app being closed. Toggle the map/speedometer with the gauge button.

| Hired | Speedometer | Payment |
|:-:|:-:|:-:|
| <img src="docs/screenshots/meter-hired.jpg" width="240"> | <img src="docs/screenshots/speedometer.jpg" width="240"> | <img src="docs/screenshots/payment.jpg" width="240"> |

### Receipts

Every completed trip gets a numbered receipt (TX-000001…):
- **Share PDF** uses the phone's share sheet: Messages, WhatsApp, Mail, AirDrop.
- **Email** sends the PDF via your SMTP server.
- **Text link** / **Copy link** give the passenger a private link to the receipt.

The PDF includes the route map, the itemised fare, and the driver and vehicle details, plus VAT if you're registered.

| After the trip | PDF receipt |
|:-:|:-:|
| <img src="docs/screenshots/receipt.jpg" width="240"> | <img src="docs/screenshots/receipt-pdf.jpg" width="300"> |

### Trips & routes

**Trips** lists every journey, grouped by day with daily totals, and can be searched, filtered and exported to CSV. Open a trip to see the recorded route, times, fare breakdown and receipt options; admins can edit or delete it.

**Routes** plans a journey by address, postcode or a point on the map, with up to 3 stops. It shows the distance, drive time and a fare estimate for the chosen departure time. You can save routes, including the actual route of a completed trip, start a booking from one, or open it in Apple Maps, Google Maps or Waze.

| Trip list | Trip detail | Route planner |
|:-:|:-:|:-:|
| <img src="docs/screenshots/trips.jpg" width="240"> | <img src="docs/screenshots/trip-detail.jpg" width="240"> | <img src="docs/screenshots/routes.jpg" width="240"> |

### Jobs & customer bookings

Customers book at **`book.html`**. They get an instant fare estimate, choose now or a later time, and receive a tracking link. New bookings appear under **Jobs** for every driver on duty, with an alert and badge. A driver accepts the job and taps through **On my way → Arrived → Start meter**. The customer sees each step, the car on the map, the plate and an ETA. Admins can also take phone bookings and assign jobs to a driver.

| Driver: open jobs | Customer: booking | Customer: tracking |
|:-:|:-:|:-:|
| <img src="docs/screenshots/jobs.jpg" width="240"> | <img src="docs/screenshots/booking-page.jpg" width="240"> | <img src="docs/screenshots/booking-tracking.jpg" width="240"> |

### Reports & admin

The **Reports** screen shows:
- takings, trips, average fare, distance, time on hire and £/hour;
- takings by day, by hour, by payment method and by driver;
- a daily table you can export as CSV.

Admins also get, under **More**:
- company and receipt details;
- the **tariff editor**, with time rules and a live "£ per mile / waiting per hour" preview;
- extras;
- drivers and vehicles;
- email (SMTP) settings;
- the booking page link;
- a live map of drivers on duty.

On desktop the app uses a sidebar layout.

| Tariffs | Reports (desktop) |
|:-:|:-:|
| <img src="docs/screenshots/tariffs.jpg" width="240"> | <img src="docs/screenshots/desktop-reports.jpg" width="520"> |

![All active jobs on desktop](docs/screenshots/desktop-jobs.jpg)

---

## How fares are calculated

Each tariff has an **initial charge** that covers the first distance (e.g. £3.00 for the first 440 yards). After that it adds **X pence per Y yards or per Z seconds**, whichever is greater. At low speed or in traffic the time rate takes over.

Tariff rules can match:
- days and time windows (these can cross midnight);
- UK bank holidays for England & Wales, Scotland or Northern Ireland;
- fixed dates such as Christmas Day.

When several tariffs match, the highest priority wins. In Company settings you can either fix the tariff at the start of a hire (the usual council rule) or let it switch live.

The installer seeds three typical tariffs. **Change them to match your council's table of fares before using them for real fares.**

## Requirements

- Apache + PHP **7.4+**, with `pdo_mysql`, `curl` and `openssl` (`mbstring` is optional)
- MySQL 5.7+ or MariaDB 10.3+
- **HTTPS.** Browsers, iPhone Safari included, only allow GPS on secure sites.

## Install

1. Create an empty MySQL database and a user for it.
2. Upload the app folder to your server by FTP:
   - Include the hidden `.htaccess` files.
   - **Don't** upload a local `config.php`; the installer writes one for the server.
   - `docs/`, `ios/`, `.github/` and `README.md` aren't needed on the server.
3. Make `data/` writable by the web server (e.g. `chown -R www-data data`, or chmod 775 over FTP).
4. Visit `https://your-site/…/install.php` and enter:
   - your database details;
   - company name and licensing authority;
   - **your admin account** (name, email, password).

   It creates the tables, the default tariffs and extras, and your login. Then **delete `install.php`**.
5. Sign in, then go to **More** and fill in Company & receipts, Tariffs, Email (send a test), and Vehicles.
6. Add drivers under **More → Drivers & users → Add**. Each driver gets an email login, a role (Driver or Administrator) and a default vehicle.

The site's `<Directory>` needs `AllowOverride All`, so that the bundled `.htaccess` files can protect `config.php`, `api/lib` and `data/`. To update later, upload the changed files over the top; your config and data are untouched.

## Using it on an iPhone

1. Open the site in **Safari**, sign in, then tap **Share → Add to Home Screen**.
2. Allow location access ("While Using" + Precise Location).
3. Keep the app on screen during a hire. iOS pauses web apps in the background; the app keeps the screen awake to prevent this. If it's interrupted briefly, the meter catches up on the missed time and distance when it returns.

There is also a native iPhone app with the same features plus CarPlay, whose meter keeps running in the background: see [`ios/`](ios/README.md).

To test on a desktop without driving, go to **More → App settings → GPS simulator**. It drives a saved route or a demo loop.

## Maps & services

Everything uses open data, so there are no API keys. Requests go through the PHP backend and are cached in `data/cache`.

| Used for | Service | Swap in `config.php` |
|---|---|---|
| Map tiles | OpenStreetMap (night mode is a dark filter) | `tiles` |
| Postcodes | postcodes.io | `geocoder.postcodes` |
| Address search | Photon | `geocoder.photon` |
| GPS → address | Nominatim (max 1 request/s; set `contact_email`) | `geocoder.nominatim` |
| Routes, ETAs | OSRM demo server | `routing_url` |

The free public servers are fine for a small operation. For a larger fleet, use a paid tile/routing provider or self-host OSRM. `config.sample.php` documents every option.

## Troubleshooting

| Problem | Fix |
|---|---|
| Location unavailable | Use `https://` and check Safari's location permission. |
| API says "not installed" | `config.php` is missing. Run `install.php`. |
| Something failed | Check `data/logs/error.log`. `'debug' => true` in `config.php` shows the details; switch it off afterwards. |
| Address search is empty | The server needs outbound HTTPS (PHP curl); some shared hosts block it. |
| Old version still showing | Close and reopen the app, or go to **More → App settings → Clear cache & reload**. |

## Project layout

```
index.html, book.html        Driver app, customer booking page
sw.js, manifest.webmanifest  Offline support and home-screen install
install.php                  One-time installer (delete after use)
receipt.php                  Public receipt PDFs (secret link)
api/                         JSON API: handlers/, lib/ (tariffs, PDF, mail, geo), schema.sql
assets/                      CSS, JS modules, icons, Leaflet
data/                        Cache and logs (writable, not web-accessible)
ios/                         iPhone and CarPlay app (not needed on the server)
```
