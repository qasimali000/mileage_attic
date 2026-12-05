# Mileage Attic — iOS

Native SwiftUI client for The Mileage Attic. It talks to the Flask backend in the parent folder (`..`); all routing (and the ORS key) stays on the server.

- **Requires:** Xcode 26, iOS 17+ deployment target.
- **Open:** `open MileageAttic.xcodeproj`, pick a simulator, Run.
- **Server:** defaults to the Railway deployment. To use a local backend, add the launch argument `-serverURL http://localhost:5001` (Scheme › Run › Arguments).
- **Signing:** set your team under Signing & Capabilities before running on a device / TestFlight. Bundle ID is `com.mileageattic.app` — change it if you prefer.

## Backend endpoints used

| Endpoint | Purpose |
|---|---|
| `POST /auth/register` with `"client": "ios"` | Sign in; returns a bearer token (no Turnstile) |
| `GET /auth/me` | Validate token, fetch name |
| `POST /calculate` | SSE stream of `warning` / `progress` / `done` |
| `POST /auth/logout` | Revoke token |
| `DELETE /auth/account` | In-app account deletion (App Store 5.1.1(v)) |

## Files

- `API.swift` — REST + SSE client, response models
- `AppState.swift` / `Keychain.swift` — session token in the Keychain
- `NotesStore.swift` — per-month notes saved on device; "add stop" and wait-timer helpers that write the same format `parse_notes` reads
- `LocationService.swift` — GPS → nearest postcode via postcodes.io
- `NotesView` / `RunView` / `SettingsView` / `SignInView` — screens
