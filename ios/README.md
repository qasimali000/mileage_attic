# Mileage Attic — iOS

Native SwiftUI client for The Mileage Attic. It talks to the Flask backend in the parent folder (`..`); all routing (and the ORS key) stays on the server.

- **Requires:** Xcode 26, iOS 17+ deployment target.
- **Open:** `open MileageAttic.xcodeproj`, pick a simulator, Run.
- **Server:** defaults to the Railway deployment. To use a local backend, add the launch argument `-serverURL http://localhost:5001` (Scheme › Run › Arguments).
- **Signing:** set your team under Signing & Capabilities before running on a device / TestFlight. Bundle ID is `com.mileageattic.app` — change it if you prefer.

## Two tabs

- **Daily Log** — add postcodes on the go (type one or tap the location button), with an optional note or wait timer per stop. Turn on **Start a new trip** (or swipe right on a stop › New trip) for a separate trip on the same day: no journey from the stop before it. Stops are saved on the phone (`dailylog.json` in Application Support) and each leg's miles are fetched from `/distance` as soon as it's added, so at the end of the month **Export CSV** is instant. Legs that couldn't be worked out (offline, say) are filled in during the export. **Copy to bulk notes** turns a month's log into notes text in the Bulk Notes tab.
- **Bulk Notes** — the original screen: a month of notes text, calculated all at once. Date lines can be `24 November`, `2/11/2026`, `02/11/26` or `2/11` (day first).

## Backend endpoints used

| Endpoint | Purpose |
|---|---|
| `POST /auth/register` with `"client": "ios"` | Sign in; returns a bearer token (no Turnstile) |
| `GET /auth/me` | Validate token, fetch name |
| `POST /calculate` | SSE stream of `warning` / `progress` / `done`. Bulk Notes sends `notes`; Daily Log sends `journeys` with known miles |
| `POST /distance` | Miles for one leg, as the Daily Log adds stops |
| `POST /auth/logout` | Revoke token |
| `DELETE /auth/account` | In-app account deletion (App Store 5.1.1(v)) |

## Files

- `API.swift` — REST + SSE client, response models
- `AppState.swift` / `Keychain.swift` — session token in the Keychain
- `LogStore.swift` — the daily log: stops per day and leg miles, saved on device
- `DailyLogView.swift` — Daily Log tab
- `NotesStore.swift` — per-month notes saved on device; "add stop" and wait-timer helpers that write the same format `parse_notes` reads
- `LocationService.swift` — GPS → nearest postcode via postcodes.io
- `NotesView` (Bulk Notes tab) / `RunView` / `SettingsView` / `SignInView` — screens
