# The Mileage Attic 🚗

A small web app for turning raw mileage notes into a tidy, claim-ready CSV.

There is a web version and a native [iOS app](ios/README.md), both using the same Flask backend. Two ways to use it:

- **Daily Log** — add postcodes on the go. Each stop is saved on your device (browser `localStorage`) and the driving miles for each leg are worked out as you add it. At the end of the month, pick the month and tap **Export CSV**.
- **Bulk Notes** — paste a whole month of notes at once (date headers, one postcode per line, wait times after the postcode) and the app works out every journey's distance, daily totals and waiting pay, then hands you a CSV.

## Daily Log

1. Pick the date (defaults to today), type a postcode or tap 📍 to use your current location, add an optional note such as `30 min wait`, and tap **Add Stop**.
2. Stops on the same day chain in order: each one is a journey from the stop above it. To start a separate trip on the same day, tick **Start a new trip here** when adding the stop, or tap ⤓ on a stop already logged: there's no journey from the stop above it (like a blank line in Bulk Notes). Reorder with ↑ / ↓ or delete with ✕.
3. Miles appear under each stop as soon as they're worked out. If you're offline the leg stays pending and is worked out when you export.
4. **Export CSV** builds the same CSV as Bulk Notes for the chosen month. **Copy To Bulk Notes** turns the month into notes text, so you can check or edit it in the Bulk tab. **Clear Month** deletes that month's log once you've exported it.

The log lives on the device it was entered on and isn't synced. Clearing the browser/app data deletes it.

## Bulk Notes

1. **Paste notes** in the format you already write them:

   ```
   6 June

   GL4 6HG - 1 hour 10 minutes wait
   GL4 6JQ

   ```

   - A date line starts a new day. Any of these work: `6 June`, `28th June`, `Mon 2 Nov 2026`, `2/11/2026`, `02/11/26`, `2/11`, `2-11-2026`, `2.11.2026`. Numeric dates are read UK-style (day first).
   - Consecutive postcodes chain into journeys (`GL4 0RH → GL1 4SY`, `GL1 4SY → GL4 6HG`, …).
   - A blank line breaks the chain (new trip, no journey across the gap).
   - Wait annotations (`- 30 min wait`, `wait 1 hour 10 minutes`) attach to the journey leaving that stop.

2. **Set your details** — name, month, and £/mile rate (defaults to £0.45; waiting time is paid at £13.40/hour).

3. **Calculate** — progress streams live while each journey is geocoded ([postcodes.io](https://postcodes.io)) and routed ([OpenRouteService](https://openrouteservice.org), driving-car profile). Repeated postcode pairs are served instantly from a local SQLite cache.

4. **Download CSV** — includes your name and month at the top, one row per journey (with the daily amount on each day's first row), and an overall summary: total miles, mileage amount, waiting time and pay, grand total. Filename comes out as `name_month_mileage.csv`.

## Stack

- **Backend** — Python / Flask, single file ([app.py](app.py)). Results stream over Server-Sent Events, so long runs show live progress instead of a frozen page.
- **Frontend** — single static page ([static/index.html](static/index.html)), no build step. Vintage-editorial theme: cream, chunky offset shadows, pill buttons, checkerboard dividers.
- **Cache** — SQLite table of postcode-pair distances (`distance_cache.db`, created automatically).

## Running locally

```bash
pip install -r requirements.txt
export ORS_API_KEY="your-openrouteservice-key"   # free key from openrouteservice.org
export APP_PASSWORD="pick-a-password"
python app.py
# open http://localhost:5001
```

## Deploying

Deployed on [Railway](https://railway.com) using the included `Procfile` (gunicorn). Set these environment variables on the service:

| Variable | Purpose |
|----------|---------|
| `ORS_API_KEY` | OpenRouteService API key for driving distances |
| `APP_PASSWORD` | Shared access password users must enter alongside their details |
| `DATABASE_URL` | Railway Postgres connection string (users, sessions, run log). Without it, a local `users.db` SQLite file is used |
| `SECRET_KEY` | Long random string used to hash login codes and session tokens |
| `ADMIN_TOKEN` | Bearer token for `GET /admin/stats` |

## Login & usage stats

Users enter the shared access password plus their name, email and UK mobile number (details are not verified; Cloudflare Turnstile blocks bots) and get a 30-day session cookie. The details are stored in the `users` table. Each calculation is logged against the user's email.

```bash
curl -H "Authorization: Bearer $ADMIN_TOKEN" https://<your-app>/admin/stats
```

returns total users, new users (7d/30d), active users (7d/30d), total runs and miles.

Note: the filesystem on Railway is ephemeral, so the distance cache resets on each deploy and rebuilds itself with use.

## API

`POST /calculate` — requires a session cookie from `/auth/verify`. JSON body:

```json
{
  "notes": "6 June\nGL1 1YF\nGL1 4SY\n…",
  "rate_per_mile": 0.45,
  "name": "Your Name",
  "month": "June"
}
```

Instead of `notes` you can send `"journeys": [{"date": "2 Nov", "from": "GL1 1YF", "to": "GL4 6AU", "note": "", "miles": 3.2}]` (this is what the Daily Log export does). If `miles` is given it's used as is; otherwise it's looked up.

`POST /distance` (signed in) with `{"from", "to"}` returns `{"from", "to", "miles", "status"}` for a single leg.

`/calculate` responds with an SSE stream: `warning` events for skipped lines, `progress` events per journey, and a final `done` event containing rows, daily totals, summary, and the complete CSV.

### iOS app

The native SwiftUI client is in [ios/](ios/README.md). It signs in with `POST /auth/register` plus `"client": "ios"`. That skips Turnstile and returns a `token` in the JSON body instead of setting a cookie. It then sends `Authorization: Bearer <token>` on `/calculate`, `/distance`, `/auth/me`, and `/auth/logout`.

`DELETE /auth/account` deletes the signed-in user, their sessions and run log (works with the cookie or a bearer token; required by App Store guideline 5.1.1(v)).
