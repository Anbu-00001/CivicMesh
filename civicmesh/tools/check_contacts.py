"""Check every program's link and phone number against the program's own page.

    python3 tools/check_contacts.py            # from civicmesh/; writes data/verification.json
    python3 tools/check_contacts.py --dry-run  # print only
    python3 tools/check_contacts.py --dry-run --strict  # exit 1 on a real change (weekly in CI)

--strict fails on what a bot shield can't explain: a page that answers 404 or
410, or a page that answers 200 and no longer shows a number it used to show.

For each program in data/resources.json this fetches `online_url` (and the
form URL when there is one) and looks for the listed phone number on the page.
It records what was checked and when, nothing more: a page that answers and
shows the number is evidence the contact is current, not a review of the
eligibility rules. Rule checks are recorded by hand in the same file
("rules"), with their source.

Only a page that answers and shows the number moves `contact_checked`. Many
government sites refuse scripted requests (403 from a bot shield) or render
the number with JavaScript; those keep their old record and date, and the run
ends with a list of what a person has to look at, and by when. (Until
2027-01-01 every run put today's date on all of them, so a run that confirmed
nothing still started the six months again.)
tests/check_verification.py fails CI when a contact check is over six months
old or a rule check over a year.
"""

import datetime
import json
import os
import re
import ssl
import sys
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(HERE, "data", "resources.json")
OUT = os.path.join(HERE, "data", "verification.json")
ABOUT = ("What was checked for each program, and when. contact_*: written by tools/check_contacts.py "
         "(the program page answers 200 and shows the listed phone; 'unconfirmed' = a bot shield, a page that "
         "renders the number with JavaScript, or a real problem: a person must look). contact_checked moves only "
         "when a run confirms the page; contact_manual is what a person saw, and where. rules: written by hand "
         "when a program's eligibility rules were compared with an independent source; null = never checked. "
         "tests/check_verification.py fails when a contact check is over six months old or a rule check over a year.")
CONTACT_MAX_AGE_DAYS = 183  # tests/check_verification.py fails after this
UA = "Mozilla/5.0 (X11; Linux x86_64) CivicMesh-contact-check/1.0 (+https://github.com/Anbu-00001/CivicMesh)"


def fetch(url):
    """(status, text) for a URL; status 0 when the request itself failed."""
    if not url:
        return None, ""
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "text/html,*/*"})
    try:
        with urllib.request.urlopen(req, timeout=25, context=ssl.create_default_context()) as r:
            return r.status, r.read(2_000_000).decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, ""
    except Exception as e:  # DNS, TLS, timeout
        return 0, type(e).__name__


def digits(s):
    return re.sub(r"\D", "", s or "")


def phone_on_page(phone, text):
    """Is the phone number on the page? Short codes (988, 211) count only as a whole word."""
    d = digits(phone)
    if not d or not text:
        return False
    if len(d) <= 3:
        return re.search(r"(?<!\d)" + d + r"(?!\d)", text) is not None
    page = digits(text)
    return d in page or (d.startswith("1") and d[1:] in page)


def update(rec, status, found, own_phone, today):
    """(new record, what changed for the worse) after one look at a program's page.

    A look that confirms nothing leaves the record and its date alone, unless it
    shows a real problem: the page is gone, or it answers without the number it
    used to show. The first look at a new program starts its clock."""
    rec, problems = dict(rec), []
    confirmed = status == 200 and (found or not own_phone)
    if status in (404, 410):
        problems.append("gone")
    if own_phone and status == 200 and not found and rec.get("phone_on_page") is True:
        problems.append("number")
    new = not rec.get("contact_checked")
    if confirmed or problems or new:
        rec.update({"contact_result": "confirmed" if confirmed else "unconfirmed", "url_status": status, "phone_on_page": found})
    if confirmed or new:
        rec["contact_checked"] = today
    return rec, problems


def look_by(rec):
    """The day tests/check_verification.py starts failing unless someone looks."""
    dates = [rec.get("contact_checked"), (rec.get("contact_manual") or {}).get("checked")]
    newest = max(datetime.date.fromisoformat(d) for d in dates if d)
    return newest + datetime.timedelta(days=CONTACT_MAX_AGE_DAYS + 1)


def main():
    if set(sys.argv[1:]) - {"--dry-run", "--strict"}:  # --help used to start 150 requests
        sys.exit(__doc__)
    dry = "--dry-run" in sys.argv
    today = datetime.date.today().isoformat()
    progs = json.load(open(CATALOG, encoding="utf-8"))["resources"]
    old = json.load(open(OUT, encoding="utf-8")) if os.path.exists(OUT) else {"programs": {}}
    out = {"_about": ABOUT, "programs": {}}
    changed, by_hand = [], []
    for p in progs:
        rid = p["eligibility"]["rule_id"]
        status, text = fetch(p.get("online_url", ""))
        fstatus = None
        furl = p.get("form", {}).get("url", "")
        if furl and furl != p.get("online_url"):
            fstatus, _ = fetch(furl)
        found = phone_on_page(p.get("contact_phone", ""), text)
        # 2-1-1 is the national referral line, not the program's own number.
        own_phone = digits(p.get("contact_phone", "")) not in ["", "211"]
        rec, problems = update(old["programs"].get(rid, {}), status, found, own_phone, today)
        rec = {"program": p["agency_name"], **{k: v for k, v in rec.items() if k != "program"}}
        if "gone" in problems:
            changed.append(f"{rid}: {p.get('online_url')} answers {status}")
        if "number" in problems:
            changed.append(f"{rid}: {p.get('contact_phone')} is no longer on {p.get('online_url')}")
        ok = status == 200 and (found or not own_phone)
        if not ok:
            by_hand.append((look_by(rec), rid, p.get("contact_phone", "") or "link only", p.get("online_url", "")))
        if fstatus is not None:
            rec["form_url_status"] = fstatus
        rec.setdefault("rules", {"checked": None, "how": "", "source": ""})
        out["programs"][rid] = rec
        print(f"{rid:<26} {str(status):>4} phone={'yes' if found else 'no ':<3} form={str(fstatus or '-'):>4}  {'confirmed' if ok else 'not confirmed'}")
    if not dry:
        with open(OUT, "w", encoding="utf-8") as f:
            json.dump(out, f, indent=2, ensure_ascii=False)
            f.write("\n")
        print("wrote", os.path.relpath(OUT, HERE))
    if by_hand:
        print(f"\n{len(by_hand)} not confirmed by this run. A person should open each page before its day, and record it under contact_manual:")
        for day, rid, phone, url in sorted(by_hand):
            print(f"  by {day}  {rid:<26} {phone:<16} {url}")
    for c in changed:
        print("CHANGED", c)
    if "--strict" in sys.argv and changed:
        sys.exit(1)


if __name__ == "__main__":
    main()
