import json
import os
import re
import sqlite3
import threading
import time
from urllib.parse import quote

import requests
from flask import Flask, Response, g, request, send_from_directory
from werkzeug.middleware.proxy_fix import ProxyFix

import auth
import db

app = Flask(__name__, static_folder="static")
app.wsgi_app = ProxyFix(app.wsgi_app, x_for=1, x_proto=1)
app.register_blueprint(auth.bp)

ORS_API_KEY = os.environ.get("ORS_API_KEY", "")
DB_PATH = os.environ.get("CACHE_DB", "distance_cache.db")

RATE_PER_MILE = 0.45
WAITING_RATE_PER_HOUR = 13.40

SLEEP_BETWEEN_GEOCODE = 0.15
SLEEP_BETWEEN_ROUTE = 1.0
RETRIES = 3
RETRY_BACKOFF = 1.5

POSTCODES_IO_BASE = "https://api.postcodes.io/postcodes/"
ORS_URL = "https://api.heigit.org/openrouteservice/v2/directions/driving-car"  # api.openrouteservice.org retired 2026-11-24

POSTCODE_RE = re.compile(r"^([A-Z]{1,2}\d[A-Z\d]?)\s*(\d[A-Z]{2})\b(.*)$", re.I)
MONTH_NAMES = (
    "Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|"
    "Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?"
)
WEEKDAY_PREFIX = r"(?:(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun)[a-z]*\.?,?\s+)?"
# "2 Nov", "2nd November", "Mon 2 Nov 2026", "2 Nov, 2026"
DATE_RE = re.compile(
    r"^" + WEEKDAY_PREFIX + r"(\d{1,2})(?:st|nd|rd|th)?\s+(" + MONTH_NAMES + r")\.?"
    r"(?:,?\s+\d{2,4})?:?$",
    re.I,
)
# UK numeric dates, day first: "2/11/2026", "02/11/26", "2/11", "2-11-2026", "2.11.2026"
NUMERIC_DATE_RE = re.compile(
    r"^" + WEEKDAY_PREFIX + r"(\d{1,2})\s*[/.\-]\s*(\d{1,2})(?:\s*[/.\-]\s*(\d{2}|\d{4}))?:?$",
    re.I,
)
MONTH_ABBR = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
              "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]


def parse_date_line(line):
    """Return a display date like '2 Nov' if the line is a date header, else None."""
    dm = DATE_RE.match(line)
    if dm:
        return f"{int(dm.group(1))} {dm.group(2).capitalize()}"
    nm = NUMERIC_DATE_RE.match(line)
    if nm:
        day, month = int(nm.group(1)), int(nm.group(2))
        if 1 <= day <= 31 and 1 <= month <= 12:
            return f"{day} {MONTH_ABBR[month - 1]}"
    return None


db_lock = threading.Lock()


def init_db():
    with sqlite3.connect(DB_PATH) as conn:
        conn.execute(
            "CREATE TABLE IF NOT EXISTS pairs ("
            "pc_from TEXT NOT NULL, pc_to TEXT NOT NULL, miles REAL NOT NULL, "
            "PRIMARY KEY (pc_from, pc_to))"
        )


def cache_get(pc_from, pc_to):
    with db_lock, sqlite3.connect(DB_PATH) as conn:
        row = conn.execute(
            "SELECT miles FROM pairs WHERE pc_from=? AND pc_to=?", (pc_from, pc_to)
        ).fetchone()
    return row[0] if row else None


def cache_put(pc_from, pc_to, miles):
    with db_lock, sqlite3.connect(DB_PATH) as conn:
        conn.execute(
            "INSERT OR REPLACE INTO pairs (pc_from, pc_to, miles) VALUES (?,?,?)",
            (pc_from, pc_to, miles),
        )


def parse_wait_minutes(text):
    if not text:
        return 0
    text = str(text).lower()
    total = 0
    h = re.search(r"(\d+)\s*h(?:ou)?r", text)
    m = re.search(r"(\d+)\s*min", text)
    if h:
        total += int(h.group(1)) * 60
    if m:
        total += int(m.group(1))
    return total


def normalise_postcode(outward, inward):
    return f"{outward.upper()} {inward.upper()}"


def parse_notes(raw):
    """Raw pasted notes -> (journeys, warnings).

    journeys: list of dicts {date, from, to, note}
    warnings: list of ignored/odd lines
    """
    journeys = []
    warnings = []
    current_date = None
    prev = None  # (postcode, note) of last stop in current chain

    for line in raw.splitlines():
        line = line.strip()
        if not line:
            prev = None
            continue

        date = parse_date_line(line)
        if date:
            current_date = date
            prev = None
            continue

        pm = POSTCODE_RE.match(line)
        if pm:
            pc = normalise_postcode(pm.group(1), pm.group(2))
            note = pm.group(3).strip(" -–—\t")
            if current_date is None:
                warnings.append(f"Postcode before any date header, skipped: {line}")
                continue
            if prev is not None:
                journeys.append(
                    {"date": current_date, "from": prev[0], "to": pc, "note": prev[1]}
                )
            prev = (pc, note)
            continue

        warnings.append(f"Ignored: {line}")

    return journeys, warnings


coords_cache = {}


def get_coordinates(pc):
    if pc in coords_cache:
        return coords_cache[pc]
    try:
        r = requests.get(POSTCODES_IO_BASE + quote(pc), timeout=10)
        j = r.json()
        if r.status_code == 200 and j.get("status") == 200 and j.get("result"):
            coords_cache[pc] = (j["result"]["longitude"], j["result"]["latitude"])
        else:
            coords_cache[pc] = None
    except Exception:
        coords_cache[pc] = None
    time.sleep(SLEEP_BETWEEN_GEOCODE)
    return coords_cache[pc]


def get_driving_distance_miles(coord_from, coord_to):
    headers = {"Authorization": ORS_API_KEY, "Content-Type": "application/json"}
    body = {"coordinates": [list(coord_from), list(coord_to)]}
    attempt = 0
    wait = 1.0
    while attempt < RETRIES:
        try:
            resp = requests.post(ORS_URL, json=body, headers=headers, timeout=30)
            data = resp.json() if resp.text else {}
            if resp.status_code == 200:
                routes = data.get("routes")
                if routes and routes[0].get("summary"):
                    meters = routes[0]["summary"].get("distance")
                    if meters is None:
                        return None, "no_distance_in_response"
                    return round(meters / 1609.34, 2), "ok"
                return None, "no_route"
            if resp.status_code in (429, 500, 502, 503, 504):
                attempt += 1
                time.sleep(wait)
                wait *= RETRY_BACKOFF
                continue
            return None, f"api_error_{resp.status_code}"
        except Exception:
            attempt += 1
            time.sleep(wait)
            wait *= RETRY_BACKOFF
    return None, "retries_exhausted"


def sse(event, payload):
    return f"event: {event}\ndata: {json.dumps(payload)}\n\n"


def csv_cell(c):
    c = str(c)
    if "," in c or '"' in c:
        c = '"' + c.replace('"', '""') + '"'
    return c


def build_csv(rows, summary=None, name="", month=""):
    lines = []
    if name:
        lines.append(f"Name,{csv_cell(name)}")
    if month:
        lines.append(f"Month,{csv_cell(month)}")
    if name or month:
        lines.append("")
    lines.append("Date,from,to,Notes,distance_miles,Amount,Waiting Time,Waiting Amount")
    for r in rows:
        cells = [
            r["date"], r["from"], r["to"], r["note"],
            "" if r["miles"] is None else f"{r['miles']}",
            r["amount"], r["wait_time"], r["wait_amount"],
        ]
        lines.append(",".join(csv_cell(c) for c in cells))
    if summary:
        wm = summary["total_wait_minutes"]
        wait_str = f"{wm // 60}h {wm % 60}m" if wm >= 60 else f"{wm}m"
        lines += [
            "",
            "Summary",
            f"Total Miles,{summary['total_miles']:.2f}",
            f"Mileage Amount (@ £{summary['rate_per_mile']:.2f}/mile),£{summary['total_amount']:.2f}",
            f"Waiting Time,{wait_str}",
            f"Waiting Amount (@ £{summary['waiting_rate_per_hour']:.2f}/hour),£{summary['total_wait_amount']:.2f}",
            f"Grand Total,£{summary['grand_total']:.2f}",
        ]
    return "\n".join(lines) + "\n"


@app.route("/")
def index():
    return send_from_directory(app.static_folder, "index.html")


def lookup_distance(pc_from, pc_to):
    """Driving miles between two normalised postcodes -> (miles, status)."""
    miles = cache_get(pc_from, pc_to)
    if miles is not None:
        return miles, "cached"
    cf = get_coordinates(pc_from)
    ct = get_coordinates(pc_to)
    if cf is None or ct is None:
        return None, f"invalid_postcode({pc_from if cf is None else pc_to})"
    miles, status = get_driving_distance_miles(cf, ct)
    if miles is not None:
        cache_put(pc_from, pc_to, miles)
    time.sleep(SLEEP_BETWEEN_ROUTE)
    return miles, status


def clean_postcode(raw):
    m = POSTCODE_RE.match(str(raw or "").strip())
    if not m or m.group(3).strip():
        return None
    return normalise_postcode(m.group(1), m.group(2))


def journeys_from_body(items):
    """Pre-built journeys from the daily log -> list of {date, from, to, note, miles?}."""
    journeys = []
    warnings = []
    for it in items if isinstance(items, list) else []:
        if not isinstance(it, dict):
            continue
        pf, pt = clean_postcode(it.get("from")), clean_postcode(it.get("to"))
        date = str(it.get("date", "")).strip()[:20]
        if not pf or not pt or not date:
            warnings.append(f"Skipped bad journey: {it.get('from')} -> {it.get('to')}")
            continue
        miles = it.get("miles")
        try:
            miles = float(miles) if miles is not None else None
            if miles is not None and not 0 <= miles < 2000:
                miles = None
        except (TypeError, ValueError):
            miles = None
        journeys.append({"date": date, "from": pf, "to": pt,
                         "note": str(it.get("note", "")).strip()[:200], "miles": miles})
    return journeys, warnings


@app.route("/distance", methods=["POST"])
@auth.login_required
def distance():
    body = request.get_json(silent=True) or {}
    pf, pt = clean_postcode(body.get("from")), clean_postcode(body.get("to"))
    if not pf or not pt:
        return Response(json.dumps({"miles": None, "status": "bad_postcode_format"}),
                        mimetype="application/json")
    miles, status = lookup_distance(pf, pt)
    return Response(json.dumps({"from": pf, "to": pt, "miles": miles, "status": status}),
                    mimetype="application/json")


@app.route("/privacy")
def privacy():
    return send_from_directory(app.static_folder, "privacy.html")


@app.route("/calculate", methods=["POST"])
@auth.login_required
def calculate():
    body = request.get_json(silent=True) or {}
    email = g.email
    notes = body.get("notes", "")
    try:
        rate_per_mile = float(body.get("rate_per_mile") or RATE_PER_MILE)
        if not 0 < rate_per_mile < 100:
            rate_per_mile = RATE_PER_MILE
    except (TypeError, ValueError):
        rate_per_mile = RATE_PER_MILE
    claimant_name = str(body.get("name", "")).strip()[:80]
    claim_month = str(body.get("month", "")).strip()[:20]
    if "journeys" in body:
        journeys, warnings = journeys_from_body(body.get("journeys"))
    else:
        journeys, warnings = parse_notes(notes)

    def generate():
        for w in warnings:
            yield sse("warning", {"message": w})

        if not journeys:
            yield sse("done", {"rows": [], "daily": [], "summary": None, "csv": ""})
            return

        total = len(journeys)
        rows = []
        for i, j in enumerate(journeys, 1):
            miles = j.get("miles")
            status = "saved"
            if miles is None:
                miles, status = lookup_distance(j["from"], j["to"])
                if status.startswith("invalid_postcode("):
                    bad = status[len("invalid_postcode("):-1]
                    yield sse("warning", {"message": f"Postcode not found: {bad}"})

            wait_minutes = parse_wait_minutes(j["note"])
            wait_time = ""
            wait_amount = ""
            if wait_minutes:
                wt = round(wait_minutes / 60 * WAITING_RATE_PER_HOUR, 2)
                wait_time = (
                    f"{wait_minutes // 60}h {wait_minutes % 60}m"
                    if wait_minutes >= 60
                    else f"{wait_minutes}m"
                )
                wait_amount = f"£{wt:.2f}"

            rows.append(
                {
                    "date": j["date"], "from": j["from"], "to": j["to"],
                    "note": j["note"], "miles": miles, "status": status,
                    "wait_time": wait_time, "wait_amount": wait_amount, "amount": "",
                }
            )
            yield sse(
                "progress",
                {"i": i, "total": total, "from": j["from"], "to": j["to"],
                 "miles": miles, "status": status},
            )

        # daily totals, amount on first row of each date
        daily = []
        seen = {}
        for r in rows:
            if r["date"] not in seen:
                seen[r["date"]] = {"date": r["date"], "miles": 0.0, "first": r}
                daily.append(seen[r["date"]])
            if r["miles"]:
                seen[r["date"]]["miles"] += r["miles"]
        for d in daily:
            d["miles"] = round(d["miles"], 2)
            d["amount"] = round(d["miles"] * rate_per_mile, 2)
            d["first"]["amount"] = f"£{d['amount']:.2f}"
            del d["first"]

        total_miles = round(sum(d["miles"] for d in daily), 2)
        total_amount = round(total_miles * rate_per_mile, 2)
        total_wait_minutes = sum(parse_wait_minutes(r["note"]) for r in rows)
        total_wait_amount = round(total_wait_minutes / 60 * WAITING_RATE_PER_HOUR, 2)

        summary = {
            "total_miles": total_miles,
            "total_amount": total_amount,
            "total_wait_minutes": total_wait_minutes,
            "total_wait_amount": total_wait_amount,
            "grand_total": round(total_amount + total_wait_amount, 2),
            "rate_per_mile": rate_per_mile,
            "waiting_rate_per_hour": WAITING_RATE_PER_HOUR,
        }

        try:
            auth.log_run(email, len(rows), total_miles)
        except Exception as e:
            print(f"[auth] failed to log run: {e}", flush=True)
        yield sse("done", {"rows": rows, "daily": daily, "summary": summary,
                           "csv": build_csv(rows, summary, claimant_name, claim_month)})

    return Response(generate(), mimetype="text/event-stream",
                    headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"})


init_db()
db.init()

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", 5001)), threaded=True)
