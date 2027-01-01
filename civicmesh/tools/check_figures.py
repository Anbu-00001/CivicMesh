"""Which yearly figures are due for a new row, and when.

    python3 tools/check_figures.py [--today YYYY-MM-DD] [--warn]     (from civicmesh/)

The engine's figures carry their own start dates, so a new row can be added
early and takes over on its day. A row nobody adds is silent: the app goes on
showing last year's limit as if it were current. This reads the newest row of
each table in engine/policy.jac and fails once its successor is overdue. The
weekly workflow runs it and opens an issue; --warn only prints.
"""

import datetime
import os
import re
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def newest(text, table, field=r'"from": "(\d{4})'):
    """Latest year in one table: `glob TABLE: ... = [ ... ];`"""
    start = text.index("glob " + table)
    years = [int(y) for y in re.findall(field, text[start:text.index("];", start)])]
    if not years:
        sys.exit(f"  FAIL: no rows read from {table}; its layout changed")
    return max(years)


def one(text, pattern, what):
    found = re.search(pattern, text)
    if not found:
        sys.exit(f"  FAIL: {what} not found in engine/policy.jac; its wording changed")
    return found.group(1)


def due(text):
    """[figure, what the engine has, the day the next one is needed, where it is published]"""
    fpl = newest(text, "FPL_YEARS", r'"year": (\d{4})')
    ssa = newest(text, "SSA_YEARS")
    msp = newest(text, "MSP_SAVINGS")
    snap = int(one(text, r'"fy": "FY(\d{4})"', "the newest SNAP year"))
    hud = int(one(text, r'glob HUD_SOURCE: str = "HUD FY(\d{4})', "HUD's year"))
    eitc = int(one(text, r'"the (\d{4}) limit for a single filer', "the EITC year"))
    hold = one(text, r'glob MEDICAID_WORK_HOLD_UNTIL: str = "([\d-]+)"', "the Medicaid work-rule pause")
    chart = datetime.datetime.strptime(one(text, r"eligibility chart \((\w+ \d+, \d{4})\)", "the date of USDA's SNAP chart"), "%B %d, %Y").date()
    return [
        ("Poverty guidelines", fpl, f"{fpl + 1}-02-15", "HHS, mid-January: aspe.hhs.gov/poverty-guidelines"),
        ("SNAP amounts", f"FY{snap}", f"{snap}-10-01", "USDA cost-of-living memo, August: fns.usda.gov/snap/allotment/cola"),
        # USDA changes this one whenever a state does, so it is read twice a year.
        ("SNAP limits by state", f"the chart of {chart}", str(chart + datetime.timedelta(days=183)), "USDA: fns.usda.gov/snap/broad-based-categorical-eligibility"),
        ("SSI payment and SSDI earnings limit", ssa, f"{ssa + 1}-01-01", "SSA notice in the Federal Register, October"),
        ("Medicare Savings Program savings limits", msp, f"{msp + 1}-01-01", "CMS bulletin, November"),
        # Tax year N is filed in N+1, so its limits stay current a year longer.
        ("EITC limits, and VITA's guideline", eitc, f"{eitc + 2}-01-01", "IRS revenue procedure, October"),
        ("HUD income limits", f"FY{hud}", f"{hud + 1}-07-01", "HUD, spring: huduser.gov/portal/datasets/il.html"),
        ("States pausing the Medicaid work rule", f"until {hold}", hold, "KFF Medicaid work requirements tracker"),
    ]


def main(argv):
    today = datetime.date.today()
    if "--today" in argv:
        today = datetime.date.fromisoformat(argv[argv.index("--today") + 1])
    text = open(os.path.join(HERE, "engine", "policy.jac"), encoding="utf-8").read()
    overdue = 0
    for figure, have, by, where in due(text):
        days = (datetime.date.fromisoformat(by) - today).days
        late = days < 0
        overdue += late
        print(f"  {'OVERDUE' if late else 'ok':8} {figure}: has {have}; next needed by {by} ({'%d days ago' % -days if late else 'in %d days' % days}). {where}")
    print(f"yearly figures: {overdue} overdue on {today}")
    return 1 if overdue and "--warn" not in argv else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
