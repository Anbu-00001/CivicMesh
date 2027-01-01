"""What CivicMesh says today, laid out for someone outside the project to check.

    python tools/review_packet.py counselor > counselor.md   the words and lines for every danger sign
    python tools/review_packet.py lawyer > lawyer.md         twelve households, each verdict with its rule and source
    python tools/review_packet.py contacts > contacts.md     program pages a script can't open

Run it from civicmesh/ on the folder tools/build_mcp.sh makes (the commands are
in docs/OUTSIDE_REVIEW.md). Everything is made on the spot by the engine, so a
packet always shows the answers as they are. Nobody has filled one in yet.
"""

import datetime
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from casetools import Facts, crisis_help, question, screen  # noqa: E402
from casetools.facts import DANGER  # noqa: E402

BLANK = "\n**Your notes:**\n\n\n"
HOUSEHOLDS = [
    ("A family of three in Ohio on $1,800 a month needs food", {"needs": ["food"], "state": "OH", "household_size": 3, "children": True, "income": {"amount": 1800}}),
    ("The same family earns $3,000 a month in Indiana, where the income limit is the federal one", {"needs": ["food"], "state": "IN", "household_size": 3, "children": True, "income": {"amount": 3000}}),
    ("A single adult of 35 in Texas on $900 a month needs a doctor", {"needs": ["healthcare"], "state": "TX", "household_size": 1, "age": 35, "income": {"amount": 900}, "immigration_status": "us_citizen", "children": False}),
    ("A single adult of 35 in Georgia on $1,000 a month needs a doctor", {"needs": ["healthcare"], "state": "GA", "household_size": 1, "age": 35, "income": {"amount": 1000}, "immigration_status": "us_citizen", "children": False}),
    ("A parent in California with no papers and two children who are citizens needs food and a doctor", {"needs": ["food", "healthcare"], "state": "CA", "household_size": 3, "children": True, "income": {"amount": 1900}, "immigration_status": "other_or_none", "circumstances": ["has_us_citizen_children"]}),
    ("A refugee family of three in New York needs food", {"needs": ["food"], "state": "NY", "household_size": 3, "children": True, "income": {"amount": 1500}, "immigration_status": "refugee_asylee_or_parolee"}),
    ("Two adults in Illinois, green cards for three years, need food and a doctor", {"needs": ["food", "healthcare"], "state": "IL", "household_size": 2, "children": False, "income": {"amount": 2000}, "immigration_status": "green_card_under_5_years"}),
    ("A widow of 72 in Florida on $1,400 a month of Social Security needs help with medical costs", {"needs": ["healthcare"], "state": "FL", "household_size": 1, "age": 72, "income": {"amount": 1400, "from_work": False}, "immigration_status": "us_citizen", "topics": ["medicare"]}),
    ("A disabled adult of 45 in Washington with no income needs money", {"needs": ["money"], "state": "WA", "household_size": 1, "age": 45, "disabled": True, "income": {"amount": 0}, "immigration_status": "us_citizen", "children": False}),
    ("A mixed-status family of four in Arizona on $2,200 a month looks for an apartment they can afford", {"needs": ["housing"], "state": "AZ", "household_size": 4, "children": True, "income": {"amount": 2200}, "immigration_status": "other_or_none", "circumstances": ["has_us_citizen_children"]}),
    ("A family of three in Ohio has eviction papers", {"needs": ["housing"], "state": "OH", "household_size": 3, "children": True, "income": {"amount": 2100}, "rent_trouble": "eviction_notice", "topics": ["landlord_problem"]}),
    ("A veteran in Virginia has nowhere to sleep tonight", {"needs": ["housing"], "state": "VA", "household_size": 1, "veteran": True, "homeless": True, "urgency": "today", "income": {"amount": 800}}),
]


def counselor():
    print("# CivicMesh: the words and lines for each danger\n\nFor a crisis counselor. Under each danger is what the app says first, in English and Spanish, and the lines it lists, in order.\n"
          "For each: is it the right line, in the right order? Would you change the words? Could they do harm?\n")
    for sign in DANGER:
        en, es = crisis_help([sign]).safety, crisis_help([sign], "es").safety
        print(f"## {sign.replace('_', ' ').capitalize()}\n\n> {en.say_first}\n>\n> {es.say_first}\n")
        for line in en.lines:
            print(f"- {line.name}: {line.phone or line.url}" + (f" ({line.what})" if line.what else ""))
        print(BLANK)
    ask = question("safety")
    print(f"## When the app isn't sure\n\nIt asks \"{ask.text}\" with these buttons: " + " · ".join(f"*{o.label}*" for o in ask.options) + f"\n\nUnder every answer, whatever it is about: \"{crisis_help(['none']).safety.always}\"{BLANK}")
    print("## Three questions\n\n1. Should it ask about safety before it answers anything else?\n2. What should it never say, or never ask?\n3. Someone writes this with the other person in the room. What should be different?\n" + BLANK)


def lawyer():
    print("# CivicMesh: twelve households\n\nFor a benefits lawyer or caseworker. The verdicts come from published rules; each row has the rule as the app states it.\n"
          "**Agree?** is for yes, or what is wrong and where the right rule is published.\n")
    for i, (who, given) in enumerate(HOUSEHOLDS, 1):
        r = screen(Facts(danger_signs=["none"], **given), 8)
        print(f"## {i}. {who}\n\nRules as of {r.rules_as_of}. First steps: " + "; ".join(f"{s.name} ({s.action})" for s in r.first_steps) + ".\n\n| Program | Verdict | The rule, as the app says it | Agree? |\n|---|---|---|---|")
        for p in r.programs:
            why = " ".join(f"{c.rule}: {c.detail}{'. ' + c.note if c.note else ''}.".replace("..", ".") for c in p.checks) or "nothing to check"
            print(f"| {p.name} | {p.verdict or 'crisis line'} | {why.replace('|', '/')} | |")
        for n in r.near_misses:
            print(f"| {n.name} | left out | {n.change.replace('|', '/')} | |")
        print(BLANK)


def contacts():
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    checks = json.load(open(os.path.join(here, "data", "verification.json"), encoding="utf-8"))["programs"]
    rows = []
    for p in json.load(open(os.path.join(here, "data", "resources.json"), encoding="utf-8"))["resources"]:
        seen = checks[p["eligibility"]["rule_id"]]
        last = max(d for d in (seen.get("contact_checked"), (seen.get("contact_manual") or {}).get("checked")) if d)
        rows.append((last, p["agency_name"], p.get("contact_phone") or "no number listed", p.get("online_url", "")))
    recent = (datetime.date.today() - datetime.timedelta(days=45)).isoformat()
    print("# CivicMesh: pages to open\n\nThese sites turn scripts away, so a person has to look. Does the page still describe the program, and is the number on it? For 2-1-1 or no number, only the page matters.\n\n| Program | Number | Page | Last checked | What you saw, and the date |\n|---|---|---|---|---|")
    for last, name, phone, url in sorted(rows):
        if last < recent:
            print(f"| {name} | {phone} | {url} | {last} | |")


if __name__ == "__main__":
    packets = {"counselor": counselor, "lawyer": lawyer, "contacts": contacts}
    if len(sys.argv) != 2 or sys.argv[1] not in packets:
        sys.exit(__doc__)
    packets[sys.argv[1]]()
