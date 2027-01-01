"""Every program has a verification record: its contact was checked in the last
six months and its rules in the last year.

    python3 tests/check_verification.py        (from civicmesh/)

Benefit rules and phone numbers change every fiscal year, and a catalog
nobody re-checks drifts: the contact check of 2026-10-27 found three phone
numbers that belonged to someone else and two dead links. This gate makes the
age of each check visible and fails CI once a record passes its limit below,
so re-checking is a scheduled job (docs/MAINTENANCE.md), not a hope.
"""

import datetime
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAX_AGE_DAYS = 365
CONTACT_MAX_AGE_DAYS = 183
sys.path.insert(0, os.path.join(HERE, "tools"))
import check_contacts  # noqa: E402


def check_the_tool():
    """A look that confirms nothing can't start the six months again (until
    2027-01-01 every run put its own date on every program)."""
    was = {"contact_checked": "2026-10-27", "contact_result": "confirmed", "phone_on_page": True}
    fails = []
    for status, found, date, result in [(200, True, "2027-01-01", "confirmed"), (403, False, "2026-10-27", "confirmed"),
                                        (0, False, "2026-10-27", "confirmed"), (404, False, "2026-10-27", "unconfirmed"),
                                        (200, False, "2026-10-27", "unconfirmed")]:
        rec, _ = check_contacts.update(was, status, found, True, "2027-01-01")
        if (rec["contact_checked"], rec["contact_result"]) != (date, result):
            fails.append(f"check_contacts.update: a page answering {status} (number shown: {found}) gives {rec['contact_checked']} {rec['contact_result']}, not {date} {result}")
    if check_contacts.CONTACT_MAX_AGE_DAYS != CONTACT_MAX_AGE_DAYS:
        fails.append("tools/check_contacts.py and this test disagree on how old a contact check may be")
    return fails


def main():
    progs = json.load(open(os.path.join(HERE, "data", "resources.json"), encoding="utf-8"))["resources"]
    ver = json.load(open(os.path.join(HERE, "data", "verification.json"), encoding="utf-8"))["programs"]
    # The engine's own table: a program it computes an income limit for can't be
    # filed as "no income test" (the EITC and Extra Help were, until 2026-12-31).
    policy = open(os.path.join(HERE, "engine", "policy.jac"), encoding="utf-8").read()
    basis = dict(re.findall(r'"([\w-]+-rule)":\s*\{"income": \{"basis": "(\w+)"', policy))
    if len(basis) < 40:
        sys.exit(f"  FAIL: read only {len(basis)} income rules from engine/policy.jac; the table's layout changed")
    today = datetime.date.today()
    fails = check_the_tool()
    confirmed = rules = 0
    for p in progs:
        rid = p["eligibility"]["rule_id"]
        rec = ver.get(rid)
        if not rec:
            fails.append(f"{rid}: no verification record (run tools/check_contacts.py)")
            continue
        dates = [rec.get("contact_checked")] + [(rec.get("contact_manual") or {}).get("checked")]
        newest = max(datetime.date.fromisoformat(d) for d in dates if d)
        age = (today - newest).days
        if age > CONTACT_MAX_AGE_DAYS:
            fails.append(f"{rid}: contact last checked {newest} ({age} days ago)")
        if rec.get("contact_result") == "confirmed" or rec.get("contact_manual"):
            confirmed += 1
        rule_date = (rec.get("rules") or {}).get("checked")
        if (rec.get("rules") or {}).get("kind") == "no_income_test" and basis.get(rid, "none") != "none":
            fails.append(f"{rid}: filed as having no income test, but the engine computes one")
        if not rule_date and (rec.get("rules") or {}).get("kind") not in ("no_income_test", "state_set"):
            fails.append(f"{rid}: rules neither checked nor marked as having no rule to check")
        if rule_date:
            rules += 1
            if (today - datetime.date.fromisoformat(rule_date)).days > MAX_AGE_DAYS:
                fails.append(f"{rid}: rules last checked {rule_date}")
    # Every number a person is told to call has been confirmed on the
    # program's page or checked by hand (outside judge, 2026-10-28: federal
    # headquarters lines were plan step 1). 2-1-1, 911 and 988 are universal.
    universal = {"", "2-1-1", "211", "911", "988"}
    checked = set(universal)
    for p in progs:
        rec = ver.get(p["eligibility"]["rule_id"]) or {}
        phone = str(p.get("contact_phone", ""))
        if phone in universal or rec.get("contact_result") == "confirmed" or rec.get("contact_manual"):
            checked.add(phone)
        else:
            fails.append(f"{p['eligibility']['rule_id']}: phone {phone} is shown but neither confirmed nor checked by hand")
    esc = open(os.path.join(HERE, "walkers", "escalation.jac"), encoding="utf-8").read()
    leads = esc[esc.index("glob LEADS"):esc.index("};", esc.index("glob LEADS"))]
    lead_phones = re.findall(r'^\s*"\w+": \("[^"]*", "([^"]*)"', leads, re.M)
    if len(lead_phones) < 6:
        fails.append(f"read only {len(lead_phones)} escalation leads; the table's layout changed, so their numbers went unchecked")
    for phone in lead_phones:
        if phone not in checked:
            fails.append(f"escalation lead {phone} is not a checked catalog number")
    stale = set(ver) - {p["eligibility"]["rule_id"] for p in progs}
    for rid in sorted(stale):
        fails.append(f"{rid}: record for a program that is no longer in the catalog")
    print(f"verification: {len(progs)} programs · contacts confirmed or checked by hand {confirmed} · "
          f"rules checked against an independent source {rules}")
    for f in fails:
        print("  FAIL", f)
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
