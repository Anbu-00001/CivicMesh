"""Effective-dated benefit policy — the numbers the eligibility engine uses.

Income limits are not flat dollar amounts: nearly every federal program is
defined as a percentage of the HHS poverty guideline (which grows with
household size and is higher in Alaska and Hawaii) or of HUD's area median
income. Immigrant eligibility changed in 2025–26 under Public Law 119-21
(the "One Big Beautiful Bill Act"). This module encodes those rules with
their effective dates and sources, so every explanation can cite them:

  "$24,000/yr is under 130% of the 2026 poverty line for a household of 3
   ($35,516) — HHS 2026 poverty guidelines"

Sources (checked 2026-09-29; the Medicaid work rule, Social Security and
Medicare Savings figures 2026-12-31):
  * USDA SNAP FY2027 cost-of-living adjustments, memo of 2026-08-21
    (effective 2026-10-01): max allotments, standard deductions, minimum
    benefit. The FY2026 figures stay in force before that date.
  * P.L. 119-21 §10102 (SNAP time limit, implemented from late 2025): adults
    18–64 without a child under 14 get 3 months in 36 unless they work,
    volunteer or train 80 hours a month or are exempt.
  * P.L. 119-21 §71119 (Medicaid): expansion adults 19–64 must show 80 hours
    a month of work, school or volunteering (or $580/month in earnings) from
    January 1, 2027, unless exempt. A state may hold off denying or ending
    coverage over it for applications and renewals through June 30, 2027 (CMS
    letter SMD 26-006, 2026-11-13). Each state's choice: the data behind KFF's
    map, updated 2026-12-21.
  * SSA notice of 2026-10-26 (91 FR 67380): 2027 SSI payments and SSDI earnings
    limits. CMS bulletin of 2026-11-24: 2027 Medicare Savings savings limits.
  * HHS/ASPE 2026 poverty guidelines, Federal Register 2026-01-15:
    48 states + DC $15,960 + $5,680/person; AK $19,950 + $7,100; HI $18,360 + $6,530.
  * HUD FY2026 Section 8 income limits (effective 2026-05-01): U.S. median
    family income $106,800; size adjustments 70/80/90/100/108/116/124/132%.
  * KFF, Status of State Medicaid Expansion Decisions: 41 states incl. DC
    expanded; not expanded: AL FL GA KS MS SC TN TX WI WY (WI covers adults
    to 100% FPL without expansion).
  * P.L. 119-21 §10108 (SNAP, effective 2025-07-04) and §71109
    (Medicaid/CHIP, effective 2026-10-01): federally funded eligibility
    limited to citizens, nationals, green-card holders, Cuban/Haitian
    entrants and COFA citizens; refugees, asylees and parolees lose it.
    USDA/FNS memo 2025-12-09: the five-year bar and its exceptions unchanged.
  * Program thresholds: SNAP gross 130% FPL; WIC 185%; school meals free
    130% / reduced 185%; CSFP 150%; LIHEAP 150% FPL (or 60% state median);
    Medicaid expansion adults 138%; LSC civil legal aid 125%; Section 8
    50% AMI; public housing 80% AMI.
  Programs whose limits are set locally carry "typical": true and say so.
"""

import os;
import json;
import math;
import datetime;

glob POLICY_VERSION: str = "2026-12-31";

# HHS publishes new guidelines every January. To update, add the new year as one
# row at the top, with the date HHS gives: every limit, label, source line and
# Medicare Savings figure is worked out from the row in force.
glob FPL_YEARS: list = [
    {"year": 2026, "from": "2026-01-15", "default": [15960, 5680], "AK": [19950, 7100], "HI": [18360, 6530]}
];
# These change over on a fixed day instead: SNAP each October 1 (7 CFR
# 273.9(a)(3)), school meals each July 1 (USDA notice, 2026-04-09), Marketplace
# savings when open enrollment starts on November 1 (26 CFR 1.36B-1(h)).
glob FPL_STARTS: dict = {"snap-rule": "10-01", "nslp-rule": "07-01", "aca-rule": "11-01"};

# Social Security changes these every January 1: the top SSI payment for one
# person and a couple, and the monthly earnings that usually rule out SSDI, the
# second figure for blind people.
glob SSA_YEARS: list = [
    {"from": "2027-01-01", "ssi": [1029, 1544], "sga": [1770, 2950]},
    {"from": "2026-01-01", "ssi": [994, 1491], "sga": [1690, 2830]}
];
# Savings limits for the Medicare Savings Programs, one person and a couple.
glob MSP_SAVINGS: list = [
    {"from": "2027-01-01", "limit": [10320, 15470]},
    {"from": "2026-01-01", "limit": [9950, 14910]}
];

glob HUD_MFI: int = 106800;
glob HUD_SIZE_ADJ: list = [0.70, 0.80, 0.90, 1.00, 1.08, 1.16, 1.24, 1.32];
# HUD's published limits for the metro area / county of each city the parser
# recognises (data/hud_income_limits.json, built by tools/build_hud_limits.py
# from Section8-FY26.xlsx). Limits are local: for a family of 4 the 50% limit
# is $50,300 in San Antonio and $105,050 in San Francisco, where the national
# formula above gives $53,950 (outside review, round 3).
glob HUD_LOCAL: dict = {};

"""Load the local HUD limits once."""
def hud_local -> dict {
    if HUD_LOCAL { return HUD_LOCAL; }
    for d in [os.path.join(os.getcwd(), "data"), os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "data")] {
        f = os.path.join(d, "hud_income_limits.json");
        if os.path.exists(f) {
            HUD_LOCAL.update(json.load(open(f, encoding="utf-8")));
            break;
        }
    }
    return HUD_LOCAL;
}

"""HUD's published limit for this city's area at `pct` of median, or None."""
def local_ami(city: str, pct: float, household: int) -> dict {
    tab = hud_local();
    row = tab.get("cities", {}).get(str(city or "").strip().lower());
    if not row { return {}; }
    area = tab["areas"][row["area"]];
    col = "l50" if int(pct) == 50 else ("l80" if int(pct) == 80 else ("eli" if int(pct) == 30 else ""));
    n = max(1, int(household));
    if col {
        vals = list(area[col]);
        # Over 8 people: HUD adds 8% of the 4-person limit per extra person.
        lim = int(vals[n - 1]) if n <= 8 else int(vals[7]) + int(round(0.08 * int(vals[3]) * (n - 8)));
    } else {
        base = list(area["l50"]);
        lim = int(round((int(base[n - 1]) if n <= 8 else int(base[7])) * float(pct) / 50.0 / 50.0) * 50);
    }
    return {"limit": lim, "area": str(area["name"]).replace(" HUD Metro FMR Area", "").replace(" MSA", "")};
}
glob HUD_SOURCE: str = "HUD FY2026 income limits (U.S. median family income $106,800)";

glob MEDICAID_NOT_EXPANDED: list = ["AL", "FL", "GA", "KS", "MS", "SC", "TN", "TX", "WI", "WY"];
# Parents and caretakers in the states that did not expand, % of poverty for a
# family of three (KFF, Medicaid Income Eligibility Limits for Adults, as of
# January 2026). Georgia: KFF lists 100% through Pathways, which needs 80
# hours a month of work; the parent/caretaker category is 29% (MACPAC
# Exhibit 36, 2025). A single "under 40%" figure was wrong both ways (Texas
# 15%, Tennessee 105%; found by tools/oracle_programs.py).
glob MEDICAID_PARENT_PCT: dict = {"AL": 18, "FL": 26, "GA": 29, "KS": 38, "MS": 21, "SC": 67, "TN": 105, "TX": 15, "WI": 100, "WY": 43};
# Medicaid at 65 and over, % of poverty for one person: the highest of a state's
# SSI or 209(b) level, its poverty-level option and its medically needy level
# (MACPAC MACStats, Exhibit 37, December 2026). States that don't count some
# income reach a little higher. Arizona is one, left at 75 as MACPAC lists it.
# One flat "100%" was too high in 31 states and too low in three.
glob MEDICAID_65_PCT: dict = {
    "AL": 75, "AK": 60, "AZ": 75, "AR": 80, "CA": 138, "CO": 75, "CT": 64, "DE": 75, "DC": 100, "FL": 88, "GA": 75, "HI": 100, "ID": 77,
    "IL": 100, "IN": 100, "IA": 75, "KS": 75, "KY": 75, "LA": 75, "ME": 100, "MD": 75, "MA": 100, "MI": 100, "MN": 100, "MS": 75,
    "MO": 85, "MT": 75, "NE": 100, "NV": 75, "NH": 76, "NJ": 100, "NM": 75, "NY": 138, "NC": 100, "ND": 90, "OH": 75, "OK": 100,
    "OR": 75, "PA": 100, "RI": 100, "SC": 100, "SD": 75, "TN": 75, "TX": 75, "UT": 100, "VT": 112, "VA": 80, "WA": 75, "WV": 75, "WI": 100, "WY": 75
};
# States where medical bills can bring someone 65+ or disabled under the line
# (the "medically needy" column of the same exhibit).
glob MEDICAID_SPEND_DOWN: list = [
    "AR", "CA", "CT", "DC", "FL", "GA", "HI", "IL", "IA", "KS", "KY", "LA", "ME", "MD", "MA", "MI", "MN",
    "MO", "MT", "NE", "NH", "NJ", "NY", "NC", "ND", "PA", "RI", "UT", "VT", "VA", "WA", "WV", "WI"
];
# Georgia Pathways: adults 19-64 up to 95% of poverty, effectively 100%, not
# otherwise eligible, under the federal work rule from January 1, 2027 to
# December 31, 2031 (CMS renewal letter, December 21, 2026).
glob MEDICAID_65_SOURCE: str = "MACPAC, MACStats Exhibit 37 (December 2026)";
glob GA_PATHWAYS_SOURCE: str = "CMS, Georgia Pathways to Coverage renewal, December 21, 2026";
# Children's coverage through Medicaid or CHIP, whichever reaches higher, % of
# poverty incl. the 5% disregard (CMS/MACPAC eligibility levels as compiled in
# PolicyEngine US 2.68; spot-checked against KFF). The one national 255%
# figure told a New York family at 300% their children couldn't be covered.
glob CHILD_COVERAGE_PCT: dict = {
    "AL": 317, "AK": 208, "AZ": 230, "AR": 216, "CA": 266, "CO": 265, "CT": 323, "DE": 217, "DC": 324, "FL": 215,
    "GA": 252, "HI": 313, "ID": 190, "IL": 318, "IN": 255, "IA": 307, "KS": 255, "KY": 218, "LA": 255, "ME": 305,
    "MD": 322, "MA": 305, "MI": 217, "MN": 280, "MS": 214, "MO": 305, "MT": 266, "NE": 218, "NV": 205, "NH": 323,
    "NJ": 355, "NM": 245, "NY": 405, "NC": 216, "ND": 205, "OH": 211, "OK": 210, "OR": 305, "PA": 319, "RI": 266,
    "SC": 213, "SD": 209, "TN": 255, "TX": 206, "UT": 205, "VT": 317, "VA": 205, "WA": 317, "WV": 305, "WI": 306,
    "WY": 205
};
# Healthy School Meals for All: every public-school student eats free, at any
# income (FRAC, HSMFA report 2025: CA CO ME MA MI MN NM VT; New York from the
# 2025-26 school year; the same nine in PolicyEngine US 2.68, with statutes).
glob UNIVERSAL_SCHOOL_MEALS: list = ["CA", "CO", "ME", "MA", "MI", "MN", "NM", "NY", "VT"];
# Medicaid for pregnant women, % of poverty incl. the 5% disregard (KFF state
# indicator, January 2026, Medicaid column). Pregnancy limits are set by each
# state and sit far above the 138% adult line (outside judge, 2026-10-28: an
# eligible pregnant woman in Texas was told she was $7,975 over).
glob PREGNANCY_MEDICAID_PCT: dict = {
    "AL": 146, "AK": 230, "AZ": 161, "AR": 214, "CA": 213, "CO": 195, "CT": 263, "DE": 217, "DC": 324, "FL": 196,
    "GA": 225, "HI": 196, "ID": 138, "IL": 213, "IN": 213, "IA": 220, "KS": 171, "KY": 195, "LA": 138, "ME": 214,
    "MD": 264, "MA": 205, "MI": 200, "MN": 283, "MS": 199, "MO": 196, "MT": 162, "NE": 199, "NV": 205, "NH": 201,
    "NJ": 194, "NM": 255, "NY": 223, "NC": 201, "ND": 175, "OH": 205, "OK": 210, "OR": 190, "PA": 220, "RI": 190,
    "SC": 199, "SD": 138, "TN": 255, "TX": 203, "UT": 144, "VT": 213, "VA": 143, "WA": 215, "WV": 185, "WI": 306,
    "WY": 159
};
glob PREGNANCY_SOURCE: str = "KFF, Medicaid and CHIP income limits for pregnant women (January 2026)";

glob STATE_NAMES: dict = {
    "AL": "Alabama", "AK": "Alaska", "AZ": "Arizona", "AR": "Arkansas", "CA": "California", "CO": "Colorado",
    "CT": "Connecticut", "DE": "Delaware", "DC": "the District of Columbia", "FL": "Florida", "GA": "Georgia",
    "HI": "Hawaii", "ID": "Idaho", "IL": "Illinois", "IN": "Indiana", "IA": "Iowa", "KS": "Kansas",
    "KY": "Kentucky", "LA": "Louisiana", "ME": "Maine", "MD": "Maryland", "MA": "Massachusetts",
    "MI": "Michigan", "MN": "Minnesota", "MS": "Mississippi", "MO": "Missouri", "MT": "Montana",
    "NE": "Nebraska", "NV": "Nevada", "NH": "New Hampshire", "NJ": "New Jersey", "NM": "New Mexico",
    "NY": "New York", "NC": "North Carolina", "ND": "North Dakota", "OH": "Ohio", "OK": "Oklahoma",
    "OR": "Oregon", "PA": "Pennsylvania", "RI": "Rhode Island", "SC": "South Carolina", "SD": "South Dakota",
    "TN": "Tennessee", "TX": "Texas", "UT": "Utah", "VT": "Vermont", "VA": "Virginia", "WA": "Washington",
    "WV": "West Virginia", "WI": "Wisconsin", "WY": "Wyoming", "GU": "Guam", "VI": "the U.S. Virgin Islands"
};

# SNAP gross-income limit by state, % of poverty (USDA's "Broad-Based
# Categorical Eligibility" chart, updated November 18, 2026). A household under
# its state's limit is categorically eligible: no net-income test, and no limit
# on savings outside SNAP_SAVINGS. States not listed (ID IN KS MO MS SD TN UT
# WY) use the federal tests; Idaho and Indiana left the chart in 2026. New York
# depends on the household (200% with dependent-care costs, 150% with
# earnings, else 130%); Arkansas is 165% only for elderly/disabled households.
glob SNAP_BBCE: dict = {
    "AL": 130, "AK": 200, "AZ": 200, "AR": 130, "CA": 200, "CO": 200, "CT": 200, "DE": 200, "DC": 200,
    "FL": 200, "GA": 130, "GU": 165, "HI": 200, "IL": 165, "IA": 160, "KY": 200,
    "LA": 200, "ME": 200, "MD": 200, "MA": 200, "MI": 200, "MN": 200, "MT": 200, "NE": 165, "NV": 200,
    "NH": 200, "NJ": 185, "NM": 200, "NY": 150, "NC": 200, "ND": 200, "OH": 130, "OK": 130, "OR": 200,
    "PA": 200, "RI": 185, "SC": 130, "TX": 165, "VT": 185, "VI": 200, "VA": 200, "WA": 200, "WV": 200,
    "WI": 200
};
glob SNAP_BBCE_SOURCE: str = "USDA broad-based categorical eligibility chart (November 18, 2026)";
# The states on the chart that still limit savings. Nebraska counts liquid
# assets, Texas leaves out most of one vehicle, Arkansas's limit is for twelve
# months, and Louisiana uses the federal limits (in SNAP_YEARS).
glob SNAP_SAVINGS: dict = {"AR": "$5,500", "NE": "$25,000", "TX": "$5,000", "LA": ""};
# States whose categorical-eligibility program keeps the net-income test
# (California: LA County CalFresh manual, MCE 200/130; the others as compiled
# from state manuals in PolicyEngine US). The second list is for households
# with someone elderly or disabled. Found by tools/oracle_policyengine.py.
glob SNAP_BBCE_NET_TEST: list = ["CA", "HI", "LA", "ND", "RI"];
glob SNAP_BBCE_NET_TEST_ED: list = ["AL", "CA", "HI", "LA", "MN", "ND", "NE", "OK", "RI"];
# State-funded minimum benefits: New Jersey $95 for every SNAP household,
# D.C. $30; Maryland $40 when someone is 62 or older.
glob SNAP_STATE_MIN: dict = {"NJ": 95, "DC": 30};
glob SNAP_MD_SENIOR_MIN: int = 40;

"""The savings that rule a household out of SNAP in this state, as words for a
sentence; "" where savings don't count."""
def snap_savings(state: str) -> str {
    if state in SNAP_BBCE and state not in SNAP_SAVINGS {
        return "";
    }
    (most, older) = snap_year()["savings"];
    return "savings over " + (str(SNAP_SAVINGS.get(state, "")) or f"${most:,} (${older:,} with someone 60 or older or disabled)") + " can rule you out";
}

"""SNAP gross-income limit (% of poverty) for this household's state, and a
sentence saying where it comes from. Unknown state: the federal 130%."""
def snap_gross_pct(profile: dict) -> tuple {
    state = str(profile.get("state", "") or "").upper();
    flags = list(profile.get("flags", []));
    if not state {
        return (130, "federal 130% test; most states go higher (up to 200%) — tell me your state");
    }
    name = str(STATE_NAMES.get(state, state));
    pct = int(SNAP_BBCE.get(state, 130));
    if state == "AR" and ("senior" in flags or "disabled" in flags) { pct = 165; }
    if state == "NY" and "unearned_income" in flags { pct = 130; }
    savings = snap_savings(state);
    if state not in SNAP_BBCE {
        return (130, name + " uses the federal 130% gross-income test, and " + savings);
    }
    if pct <= 130 {
        return (130, name + " keeps the 130% gross-income test" + (", and " + savings if savings else ""));
    }
    extra = " (200% with child- or dependent-care costs)" if state == "NY" else "";
    if state in SNAP_BBCE_NET_TEST {
        after = "; the net-income test still applies" + (", and " + savings if savings else "");
    } else {
        after = "; under it there's no net-income " + ("test, but " + savings if savings else "or asset test");
    }
    return (pct, name + " raises the gross-income limit to " + str(pct) + "% of poverty" + extra + after);
}

glob OBBBA_SNAP_DATE: str = "2025-07-04";
glob OBBBA_MEDICAID_DATE: str = "2026-10-01";
glob MEDICAID_WORK_DATE: str = "2027-01-01";

# rule_id → income basis + immigrant-status rule.
#   income: {basis: fpl|ami|medicaid|none, pct, note, typical}
#   status: snap | medicaid | hud | lsc | "" (no status test)
glob PROGRAMS: dict = {
    "section8-hcv-rule":     {"income": {"basis": "ami", "pct": 50, "note": "75% of new vouchers go to households under 30% of area median"}, "status": "hud"},
    "esg-shelter-rule":      {"income": {"basis": "none"}, "status": ""},
    "rrh-rule":              {"income": {"basis": "none", "note": "no income test to get in; ESG-funded programs recheck income against 30% of area median after a year"}, "status": ""},
    "liheap-rule":           {"income": {"basis": "fpl", "pct": 150, "note": "states may use 60% of state median income instead, if higher"}, "status": "liheap"},
    "public-housing-rule":   {"income": {"basis": "ami", "pct": 80}, "status": "hud"},
    "ndv-shelter-rule":      {"income": {"basis": "none"}, "status": ""},
    "coc-psh-rule":          {"income": {"basis": "none"}, "status": ""},
    "hud-vash-rule":         {"income": {"basis": "ami", "pct": 80, "note": "HUD has required the 80% limit for new HUD-VASH families since 2024; VA disability pay doesn't count"}, "status": "hud"},
    "salvation-army-th-rule": {"income": {"basis": "none", "note": "income rules vary by site"}, "status": ""},
    "cc-era-rule":           {"income": {"basis": "ami", "pct": 80, "typical": True, "note": "typical for emergency rental assistance; varies by diocese"}, "status": ""},
    "snap-rule":             {"income": {"basis": "fpl", "pct": 130, "note": "gross test; the state's limit replaces 130% (snap_gross_pct)"}, "status": "snap"},
    "wic-rule":              {"income": {"basis": "fpl", "pct": 185, "note": "automatically income-eligible if on SNAP, Medicaid or TANF"}, "status": ""},
    "feeding-america-rule":  {"income": {"basis": "none"}, "status": ""},
    "nslp-rule":             {"income": {"basis": "fpl", "pct": 185, "note": "free meals under 130%, reduced-price under 185%; community-eligibility schools serve everyone free"}, "status": ""},
    "mow-rule":              {"income": {"basis": "none"}, "status": ""},
    "tefap-rule":            {"income": {"basis": "fpl", "pct": 185, "typical": True, "note": "each state sets the TEFAP limit, commonly 185–300%"}, "status": ""},
    "sfsp-rule":             {"income": {"basis": "none"}, "status": "", "season": [6, 8], "season_note": "Summer meal sites run June–August; during the school year, school meals and food banks cover the same need"},
    "sfmnp-rule":            {"income": {"basis": "fpl", "pct": 185}, "status": ""},
    "fridge-rule":           {"income": {"basis": "none"}, "status": ""},
    "csfp-rule":             {"income": {"basis": "fpl", "pct": 150}, "status": ""},
    # Medicare Savings Programs: QMB to 100% of poverty, SLMB to 120%, QI to
    # 135%, each plus a $20 disregard, for one person or a couple (medicare.gov).
    # A {name} in a note is a yearly figure, filled in by yearly_figures().
    # Extra Help: under 150% of poverty, family size counted (SSA). Audit 2026-11-06, D9.
    "msp-rule":              {"income": {"basis": "fpl", "pct": 135, "max_household": 2, "note": "QMB covers up to 100% of poverty, SLMB up to 120% and QI up to 135%: about {qmb}, {slmb} and {qi} a month for one person by the {fpl_year} guidelines, with a {msp_year} savings limit of {msp_one} ({msp_couple} for a couple). Some states go higher or don't count savings"}, "status": ""},
    "extra-help-rule":       {"income": {"basis": "fpl", "pct": 150, "note": "under 150% of poverty, with a savings limit too; people on Medicaid, SSI or a Medicare Savings Program get it automatically"}, "status": ""},
    # 47 CFR 54.409: 135% of poverty, or on SNAP, Medicaid, SSI, federal housing aid or the Veterans Pension.
    "lifeline-rule":         {"income": {"basis": "fpl", "pct": 135, "note": "or you qualify by being on SNAP, Medicaid, SSI, federal housing aid or the Veterans Pension"}, "status": ""},
    "medicaid-rule":         {"income": {"basis": "medicaid", "pct": 138}, "status": "medicaid"},
    "chip-rule":             {"income": {"basis": "fpl", "pct": 255, "typical": True, "note": "state-set, from about 170% to 400%; 255% is the national median"}, "status": "medicaid"},
    "fqhc-rule":             {"income": {"basis": "none", "note": "sliding-scale discounts below 200% of poverty; no one is turned away for inability to pay"}, "status": ""},
    "988-rule":              {"income": {"basis": "none"}, "status": ""},
    "nrs-rule":              {"income": {"basis": "none"}, "status": ""},
    "childhelp-rule":        {"income": {"basis": "none"}, "status": ""},
    "nhth-rule":             {"income": {"basis": "none"}, "status": ""},
    "rainn-rule":            {"income": {"basis": "none"}, "status": ""},
    "samhsa-rule":           {"income": {"basis": "none"}, "status": ""},
    "ryan-white-rule":       {"income": {"basis": "fpl", "pct": 400, "typical": True, "note": "states set 300–500%"}, "status": ""},
    "needymeds-rule":        {"income": {"basis": "none"}, "status": ""},
    "dental-clinic-rule":    {"income": {"basis": "fpl", "pct": 200, "typical": True, "note": "typical for charitable clinics; varies"}, "status": ""},
    "eyecare-america-rule":  {"income": {"basis": "none"}, "status": ""},
    "cmhc-rule":             {"income": {"basis": "none", "note": "sliding-scale fees"}, "status": ""},
    "lsc-rule":              {"income": {"basis": "fpl", "pct": 125, "note": "up to 200% with allowable expenses"}, "status": "lsc"},
    "imm-legal-rule":        {"income": {"basis": "none"}, "status": ""},
    "pd-rule":               {"income": {"basis": "fpl", "pct": 125, "typical": True, "note": "indigency standards vary by county"}, "status": ""},
    "tenant-rights-rule":    {"income": {"basis": "none"}, "status": ""},
    "dv-legal-rule":         {"income": {"basis": "none"}, "status": ""},
    "dr-rule":               {"income": {"basis": "none"}, "status": ""},
    "cfpb-rule":             {"income": {"basis": "none"}, "status": ""},
    "whd-rule":              {"income": {"basis": "none"}, "status": ""},
    "nche-rule":             {"income": {"basis": "none"}, "status": ""},
    "poison-rule":           {"income": {"basis": "none"}, "status": ""},
    "tanf-rule":             {"income": {"basis": "none", "varies": True, "far_over_pct": 150, "far_over_text": "In the latest federal survey (July 2023), no state let a family of three earn more than about 130% of poverty and still get cash aid", "note": "Each state sets its own limit and amount"}, "status": "tanf"},
    "ssi-rule":              {"income": {"basis": "none", "varies": True, "note": "The {ssa_year} payment is up to {ssi_one} a month for one person or {ssi_couple} for a couple, and some income isn't counted; savings must be under $2,000 or $3,000"}, "status": "ssi"},
    "ssdi-rule":             {"income": {"basis": "none", "varies": True, "note": "It depends on your work history, and earning over {sga} a month in {ssa_year} ({sga_blind} if blind) usually rules it out"}, "status": ""},
    "ccdf-rule":             {"income": {"basis": "none", "varies": True, "far_over_pct": 500, "far_over_text": "Federal child care aid stops at 85% of state median income, well under this income in every state", "note": "Each state sets its limit, up to 85% of state median income, and many have waiting lists"}, "status": "childcare"},
    "ui-rule":               {"income": {"basis": "none", "varies": True, "note": "It depends on your past wages and your state's rules"}, "status": "ui"},
    "eitc-rule":             {"income": {"basis": "eitc"}, "status": "ssn"},
    "vita-rule":             {"income": {"basis": "flat", "limit": 70244, "label": "the usual limit for VITA sites", "source": "IRS, Free tax preparation", "note": "sites can set their own limit"}, "status": ""},
    "aca-rule":              {"income": {"basis": "fpl", "pct": 400, "note": "savings run from 100% to 400% of poverty; below 100% most people need Medicaid, and above 400% you can still buy a plan at full price"}, "status": "aca"},
    "expungement-rule":      {"income": {"basis": "fpl", "pct": 200, "typical": True, "note": "varies by clinic"}, "status": ""},
    "aba-fla-rule":          {"income": {"basis": "fpl", "pct": 250, "typical": True, "note": "each state sets the limit"}, "status": ""},
    "law-clinic-rule":       {"income": {"basis": "fpl", "pct": 200, "typical": True, "note": "varies by clinic"}, "status": ""}
};

"""Today's date for effective-dated rules (CIVICMESH_POLICY_DATE=YYYY-MM-DD overrides, for tests)."""
def policy_today -> str {
    forced = str(os.environ.get("CIVICMESH_POLICY_DATE", "")).strip();
    return forced if forced else datetime.date.today().isoformat();
}

glob SNAP_TIME_LIMIT_NOTE: str = "Time limit: adults 18–64 without a child under 14 at home may get SNAP for only 3 months in 3 years unless they work, volunteer or train 80 hours a month or are exempt, e.g. unable to work or pregnant (P.L. 119-21 §10102; the SNAP office decides exemptions)";

# The Medicaid work rule, state by state (KFF's map data, 2026-12-21). HOLD: the
# state won't deny or end coverage over it for applications and renewals through
# HOLD_UNTIL. NONE: no adults there who have to show hours (Tennessee's small
# waiver group qualifies automatically). Every other state enforces it from its
# start date. Alaska and Virginia have approved exemptions; Nebraska, Montana
# and Iowa began early (KFF on Nebraska, the other two states' own pages).
glob MEDICAID_WORK_HOLD: list = [
    "AZ", "CA", "CO", "CT", "DE", "DC", "GA", "HI", "IL", "KY", "LA", "ME", "MD", "MA", "MI", "MN",
    "NV", "NH", "NJ", "NM", "NY", "NC", "OH", "OR", "PA", "RI", "VT", "VA", "WA", "WV", "WI"
];
glob MEDICAID_WORK_HOLD_UNTIL: str = "2027-06-30";
glob MEDICAID_WORK_NONE: list = ["AL", "FL", "KS", "MS", "SC", "TN", "TX", "WY"];
glob MEDICAID_WORK_START: dict = {"NE": "2026-05-01", "MT": "2026-07-01", "IA": "2026-12-01", "VA": "2027-03-01", "AK": "2027-07-01"};

"""2027-01-01 → January 1, 2027."""
def _long_date(iso: str) -> str {
    d = datetime.date.fromisoformat(iso);
    return d.strftime("%B") + " " + str(d.day) + ", " + str(d.year);
}

"""Medicaid work-rule note for a state on the policy date (P.L. 119-21 §71119).
Where coverage is safe for now, that comes first: "80 hours" alone could stop
someone from applying."""
def medicaid_work_note(state: str = "") -> str {
    if state in MEDICAID_WORK_NONE { return ""; }
    today = policy_today();
    start = str(MEDICAID_WORK_START.get(state, MEDICAID_WORK_DATE));
    rule = ("From " + _long_date(start) + ", adults" if today < start else "Adults") + " 19–64 covered through the expansion have to show 80 hours a month of work, school or volunteering (or $580 a month in earnings) unless exempt, e.g. parents of a child 13 or younger, pregnant or medically frail (P.L. 119-21 §71119)";
    if today > MEDICAID_WORK_HOLD_UNTIL { return rule; }
    pause = " chosen not to deny or end coverage over the new work rule for applications and renewals through " + _long_date(MEDICAID_WORK_HOLD_UNTIL) + " (KFF, December 21, 2026)";
    if state in MEDICAID_WORK_HOLD {
        place = str(STATE_NAMES.get(state, state));
        return place[0].upper() + place[1:] + " has" + pause + ", so still apply, and answer any letter that asks about it. " + rule;
    }
    if not state { return "Most states have" + pause + "; tell me your state to check yours. " + rule; }
    return rule;
}

"""65 or over, or "I'm a senior" with no age: most people who say so are 65+."""
def medicaid_by_age(profile: dict) -> bool {
    age = int(profile.get("age", 0) or 0);
    return age >= 65 or (age <= 0 and "senior" in list(profile.get("flags", [])));
}

"""A parent the work rules can still reach: P.L. 119-21 exempts parents only
while a child is under 14, and the engine isn't told the ages. So the note is a
condition ("if your youngest child is 14 or older"), never this parent's limit."""
def _work_rule_from_14(profile: dict, lo: int) -> bool {
    flags = list(profile.get("flags", []));
    if "children" not in flags or "pregnant" in flags or "disabled" in flags { return False; }
    age = int(profile.get("age", 0) or 0);
    return (lo <= age and age <= 64) if age > 0 else "senior" not in flags;
}

"""Whether a work rule's note should be shown: an adult of working age with
no exemption the conversation has revealed. Only decides a note, never a tier.
"""
def _work_rule_applies(profile: dict, lo: int) -> bool {
    flags = list(profile.get("flags", []));
    if "children" in flags or "pregnant" in flags or "disabled" in flags {
        return False;
    }
    age = int(profile.get("age", 0) or 0);
    if age > 0 {
        return lo <= age and age <= 64;
    }
    # "Retired" or "elderly" with no age given: most people who say so are 65+.
    return "senior" not in flags;
}

"""The newest row whose "from" date has come. Rows run newest first."""
def in_force(rows: list) -> dict {
    today = policy_today();
    for y in rows {
        if today >= str(y["from"]) { return y; }
    }
    return rows[-1];
}

"""The poverty guidelines a program uses on the policy date."""
def fpl_row(rule_id: str = "") -> dict {
    day = FPL_STARTS.get(rule_id);
    return in_force([dict(y, **{"from": str(y["year"]) + "-" + str(day)}) for y in FPL_YEARS] if day else FPL_YEARS);
}

"""HHS poverty guideline for a household size and state."""
def fpl_annual(household: int, state: str = "", rule_id: str = "") -> int {
    tab = fpl_row(rule_id);
    row = tab.get(str(state or "").upper(), tab["default"]);
    n = max(1, int(household));
    return int(row[0]) + int(row[1]) * (n - 1);
}

"""The yearly dollar figures the program notes quote, for the policy date."""
def yearly_figures(state: str = "") -> dict {
    ssa = in_force(SSA_YEARS);
    sav = in_force(MSP_SAVINGS);
    line = fpl_annual(1, state, "msp-rule");
    out = {
        "fpl_year": str(fpl_row("msp-rule")["year"]), "ssa_year": str(ssa["from"])[:4], "msp_year": str(sav["from"])[:4]
    };
    # Monthly, rounded up, plus the $20 that isn't counted.
    for (k, pct) in [("qmb", 100), ("slmb", 120), ("qi", 135)] { out[k] = f"${int(math.ceil(line * pct / 1200)) + 20:,}"; }
    for (k, n) in [
        ("ssi_one", ssa["ssi"][0]), ("ssi_couple", ssa["ssi"][1]), ("sga", ssa["sga"][0]), ("sga_blind", ssa["sga"][1]),
        ("msp_one", sav["limit"][0]), ("msp_couple", sav["limit"][1])
    ] { out[k] = f"${int(n):,}"; }
    return out;
}

"""HUD income limit at `pct` of median for a household size (national median; rounded up to $50)."""
def ami_limit(pct: float, household: int) -> int {
    n = max(1, int(household));
    adj = HUD_SIZE_ADJ[n - 1] if n <= 8 else 1.32 + 0.08 * (n - 8);
    raw = HUD_MFI * (float(pct) / 100.0) * adj;
    return int(math.ceil(raw / 50.0) * 50);
}

"""Resolve a program's income limit for this profile.

Returns {} when the program has no income test, else
{limit, label, per_person, assumed_household, source, note, typical, blocked}.
`blocked` is a reason string when the rule itself excludes the person (e.g.
childless adults in a state that did not expand Medicaid).
"""
def income_limit(rule_id: str, profile: dict, flat_fallback: int = 0) -> dict {
    pol = PROGRAMS.get(str(rule_id));
    if not pol {
        if flat_fallback > 0 {
            return {"limit": flat_fallback, "label": "the program's " + "$" + f"{flat_fallback:,}" + " limit", "per_person": 0, "assumed_household": False, "source": "catalog", "note": "", "typical": True, "blocked": ""};
        }
        return {};
    }
    inc = pol["income"];
    basis = str(inc.get("basis", "none"));
    state = str(profile.get("state", "") or "").upper();
    note = str(inc.get("note", ""));
    if "{" in note { note = note.format(**yearly_figures(state)); }
    # Former foster youth: Medicaid to 26 at any income, from the state that
    # had them in foster care at 18 (42 CFR 435.150; audit 2026-11-06, D7).
    if str(rule_id) == "medicaid-rule" and "former_foster" in list(profile.get("flags", [])) and int(profile.get("age", 0) or 0) < 26 {
        return {"none": True, "note": "if you were in foster care at 18 and on Medicaid then, you can keep Medicaid until 26 at any income. Apply in the state that had you in foster care; if you've moved, ask your new state too", "source": "42 CFR 435.150"};
    }
    if str(rule_id) == "nslp-rule" and state in UNIVERSAL_SCHOOL_MEALS {
        return {"none": True, "note": str(STATE_NAMES.get(state, state)) + " gives every public-school student free breakfast and lunch, at any income"};
    }
    if basis == "none" {
        income = int(profile.get("income_annual", -1) or 0) if profile.get("income_annual", -1) != -1 else -1;
        if inc.get("far_over_pct") and income > 0 {
            hh_far = int(profile.get("household_size", 0) or 0);
            if hh_far <= 0 { hh_far = 3 if "children" in list(profile.get("flags", [])) else 1; }
            if income > fpl_annual(hh_far, state) * float(inc["far_over_pct"]) / 100.0 {
                return {"none": True, "varies": True, "note": note, "far_over": str(inc["far_over_text"])};
            }
        }
        return {"none": True, "note": note, "varies": bool(inc.get("varies", False))};
    }
    if basis == "eitc" {
        kids = "children" in list(profile.get("flags", []));
        # How many children and how they file aren't known: under `sure` every
        # family qualifies, over `ceiling` (three children, filing jointly) none does.
        return {
            "sure": 51593 if kids else 19540, "ceiling": 70244 if kids else 26820, "from_work": True,
            "limit": 62974 if kids else 19540,
            "label": "the 2026 limit for a single filer with " + ("three or more children" if kids else "no children"),
            "per_person": 0, "assumed_household": False, "typical": True, "blocked": "",
            "source": "IRS Rev. Proc. 2025-32",
            "note": ("$51,593 with one child and $58,629 with two; " if kids else "") + "about $7,270 higher for a married couple filing jointly, and you need income from work"
        };
    }
    if basis == "flat" {
        return {
            "limit": int(inc["limit"]), "label": str(inc["label"]), "per_person": 0, "assumed_household": False,
            "source": str(inc.get("source", "")), "note": note, "typical": True, "blocked": ""
        };
    }
    hh = int(profile.get("household_size", 0) or 0);
    assumed = hh <= 0;
    n = 1 if assumed else hh;
    # Limits set for one person or a couple only (Medicare Savings Programs).
    mh = int(inc.get("max_household", 0) or 0);
    if mh > 0 and n > mh { n = mh; }
    pct = float(inc.get("pct", 100));
    typical = bool(inc.get("typical", False));
    # A pregnant woman counts as herself plus the expected child for Medicaid
    # (42 CFR 435.603(b)), for CHIP, which uses the same rule (42 CFR 457.315(a)),
    # and for WIC (7 CFR 246.7(d)(2)(viii)).
    pregnant = "pregnant" in list(profile.get("flags", [])) and str(rule_id) in ["medicaid-rule", "wic-rule", "chip-rule"];
    if pregnant { n = n + 1; }
    if str(rule_id) == "chip-rule" and state in CHILD_COVERAGE_PCT {
        pct = float(CHILD_COVERAGE_PCT[state]);
        note = str(STATE_NAMES.get(state, state)) + " covers children up to " + str(int(pct)) + "% of poverty through Medicaid or CHIP";
        typical = False;
    }
    if str(rule_id) == "chip-rule" and pregnant {
        # 435.603(b): for the rest of the family this is the state's choice.
        note = note + "; for children you already have, each state decides whether the baby on the way counts";
    }
    blocked = "";
    floor = 0;
    who = "a household of " + str(n) + (" (counting the baby on the way)" if pregnant else "");
    if basis == "ami" {
        loc = local_ami(str(profile.get("city", "")), pct, n);
        if loc {
            limit = int(loc["limit"]);
            per = int(local_ami(str(profile.get("city", "")), pct, n + 1)["limit"]) - limit;
            label = str(int(pct)) + "% of area median income for " + who + " in the " + str(loc["area"]) + " area";
            source = "HUD FY2026 Section 8 income limits, " + str(loc["area"]);
        } else {
            limit = ami_limit(pct, n);
            per = ami_limit(pct, n + 1) - limit;
            label = str(int(pct)) + "% of area median income for " + who + " (national estimate)";
            source = HUD_SOURCE;
            note = (note + "; " if note else "") + "HUD sets this limit by county or metro area; tell me your city for the exact figure";
        }
    } else {
        if basis == "medicaid" and pregnant {
            pct = float(PREGNANCY_MEDICAID_PCT.get(state, 200));
            typical = state not in PREGNANCY_MEDICAID_PCT;
            note = (str(STATE_NAMES.get(state, state)) + " covers pregnant women up to " + str(int(pct)) + "% of poverty through Medicaid; some states go higher through CHIP") if state in PREGNANCY_MEDICAID_PCT else "pregnancy limits are set by each state, from 138% to over 300% of poverty; 200% is typical — tell me your state";
        } elif basis == "medicaid" and medicaid_by_age(profile) {
            # Over-65s aren't in the expansion group (MACPAC Exhibit 37).
            pct = float(MEDICAID_65_PCT.get(state, 100));
            note = (("In " + str(STATE_NAMES.get(state, state)) + " the limit at 65 and over is about " + str(int(pct)) + "% of poverty for one person") if state in MEDICAID_65_PCT else "People 65 and over aren't in the Medicaid expansion; limits run from about 60% to 138% of poverty depending on the state") + ". Some income isn't counted, and there is a savings limit too in most states";
            if state in MEDICAID_SPEND_DOWN { note = note + ". If you're over, medical bills can bring you under the line"; }
            note = note + ". Ask about a Medicare Savings Program too, which reaches higher incomes";
            if state in MEDICAID_NOT_EXPANDED and "children" in list(profile.get("flags", [])) { pct = max(pct, float(MEDICAID_PARENT_PCT.get(state, 0))); }
            # Couples have their own line, a little higher per person.
            typical = state not in MEDICAID_65_PCT or n > 1;
        } elif basis == "medicaid" {
            flags = list(profile.get("flags", []));
            age = int(profile.get("age", 0) or 0);
            has_kids = "children" in flags or "pregnant" in flags or n >= 2 and "family" in flags;
            sname = str(STATE_NAMES.get(state, state));
            if 0 < age and age < 19 {
                pct = float(CHILD_COVERAGE_PCT.get(state, 255));
                typical = state not in CHILD_COVERAGE_PCT;
                note = (sname + " covers" if state in CHILD_COVERAGE_PCT else "States cover") + " children under 19 " + ("up to " + str(int(pct)) + "% of poverty" if state in CHILD_COVERAGE_PCT else "up to at least 133% of poverty, and most go past 200%,") + " through Medicaid or CHIP";
            } elif state in MEDICAID_NOT_EXPANDED and "disabled" in flags {
                # SSI-related Medicaid; Arkansas and Massachusetts, whose lines
                # differ for a disability, both expanded and use 138%.
                pct = float(MEDICAID_65_PCT.get(state, 75));
                if has_kids { pct = max(pct, float(MEDICAID_PARENT_PCT.get(state, 0))); }
                note = sname + " did not expand Medicaid. With a disability the limit is about " + str(int(pct)) + "% of poverty for one person; some income isn't counted, and there is a savings limit too in most states" + (". If you're over, medical bills can bring you under the line" if state in MEDICAID_SPEND_DOWN else "");
                typical = n > 1;
            } elif state == "GA" {
                pct = 100.0;
                note = "Georgia did not expand Medicaid" + (": parents qualify up to 29% of poverty" if has_kids else "") + ". Georgia Pathways covers adults 19–64 up to 100% of poverty who show 80 hours a month of work, school or volunteering, or are exempt" + (", and children usually qualify through Medicaid or CHIP" if has_kids else "");
            } elif state in MEDICAID_NOT_EXPANDED {
                if state == "WI" {
                    pct = 100.0;
                    note = "Wisconsin covers adults up to 100% of poverty without the ACA expansion";
                } elif has_kids {
                    pct = float(MEDICAID_PARENT_PCT.get(state, 40));
                    note = sname + " did not expand Medicaid: parents qualify up to " + str(int(pct)) + "% of poverty, and children usually qualify through Medicaid or CHIP";
                } else {
                    blocked = sname + " did not expand Medicaid, so adults without children, a disability or a pregnancy generally can't get it at any income. ACA Marketplace subsidies start at 100% of the poverty line; below that, a community health center (sliding-scale fees) is the fallback";
                    note = blocked;
                }
            } else {
                note = "ACA expansion adults; children and pregnant women qualify at higher incomes";
                work = medicaid_work_note(state) if _work_rule_applies(profile, 19) else "";
                if work { note = note + ". " + work; }
                elif _work_rule_from_14(profile, 19) {
                    start = str(MEDICAID_WORK_START.get(state, MEDICAID_WORK_DATE));
                    note = note + ". " + ("From " + _long_date(start) + ", if" if policy_today() < start else "If") + " your youngest child is 14 or older, the Medicaid work rule can apply to you too (P.L. 119-21 §71119)";
                }
            }
        }
        # Marketplace savings start at the poverty line itself (26 CFR 1.36B-2(b)(1)).
        if str(rule_id) == "aca-rule" { floor = int(round(fpl_annual(n, state, "aca-rule"))); }
        if str(rule_id) == "snap-rule" {
            (spct, snote) = snap_gross_pct(profile);
            pct = float(spct);
            note = snote + "; a household with someone 60+ or disabled skips the gross test (the net test still applies)";
            if _work_rule_applies(profile, 18) {
                note = note + ". " + SNAP_TIME_LIMIT_NOTE;
            } elif _work_rule_from_14(profile, 18) {
                note = note + ". If your youngest child is 14 or older, SNAP's time limit for adults can apply to you too (P.L. 119-21 §10102; the SNAP office decides exemptions)";
            }
        }
        limit = int(round(fpl_annual(n, state, str(rule_id)) * pct / 100.0));
        per = int(round(fpl_annual(n + 1, state, str(rule_id)) * pct / 100.0)) - limit;
        year = str(fpl_row(str(rule_id))["year"]);
        label = str(int(pct)) + "% of the " + year + " poverty line for " + who;
        source = "HHS " + year + " poverty guidelines" + (" (" + str(STATE_NAMES.get(state, state)) + " table)" if state in ["AK", "HI"] else "") + ("; " + SNAP_BBCE_SOURCE if str(rule_id) == "snap-rule" else "");
        if basis == "medicaid" and pregnant { source = source + "; " + PREGNANCY_SOURCE; }
        elif basis == "medicaid" and (medicaid_by_age(profile) or "With a disability" in note) { source = source + "; " + MEDICAID_65_SOURCE; }
        elif basis == "medicaid" and "Georgia Pathways" in note { source = source + "; " + GA_PATHWAYS_SOURCE; }
    }
    return {
        "floor": floor,
        "limit": limit, "label": label, "per_person": per, "assumed_household": assumed,
        "source": source, "note": note, "typical": typical, "blocked": blocked,
        "max_household": int(inc.get("max_household", 0) or 0)
    };
}

# Coverage from January 1, 2027 is what HealthCare.gov sells from November 1,
# 2026, so the new status list applies from then (P.L. 119-21 §71301).
glob ACA_2027_ENROLL_DATE: str = "2026-11-01";

"""Status tests for the cash, child care, tax and Marketplace programs. These
are not the SNAP and Medicaid rules, so they don't share that code's wording."""
def benefit_status(kind: str, st: str, flags: list, today: str, kids: bool) -> dict {
    lpr = st in ["citizen_or_lpr", "eligible_immigrant"];
    citizen_kids = "citizen_children" in flags;
    out = {"status": "unknown", "detail": "", "change_note": ""};
    if kind == "childcare" {
        if st == "non_citizen" and not citizen_kids {
            out["detail"] = "Only the child's status counts, not yours: a child born here can qualify";
        } else {
            out = {"status": "met", "detail": "Only the child's status counts, not the parent's", "change_note": ""};
        }
        out["source"] = "ACF, CCDF subsidy eligibility guidance";
    } elif kind == "tanf" {
        if lpr or st == "humanitarian" or st == "cuban_haitian_entrant" {
            out = {"status": "met", "detail": "Eligible immigrants can apply; some adults wait 5 years, and refugees and asylees don't", "change_note": ""};
        } elif st == "cofa" {
            out["detail"] = "Your state's TANF office decides for COFA citizens";
        } elif kids or citizen_kids {
            out["detail"] = "Parents without an eligible status can't get it for themselves, but a U.S.-citizen child can often get a child-only grant";
        } else {
            out = {"status": "unmet", "detail": "TANF needs citizenship or an eligible immigration status", "change_note": ""};
        }
        out["source"] = "PRWORA §§402-403";
    } elif kind == "ssi" {
        if lpr {
            out["detail"] = "Green-card holders usually need 40 work quarters (a spouse's or parent's can count) and a 5-year wait; Social Security decides";
        } elif st in ["humanitarian", "cuban_haitian_entrant"] {
            out["detail"] = "Refugees, asylees and some others can usually get SSI for 7 years from the date of their status; Social Security decides";
        } elif st == "cofa" {
            out["detail"] = "Social Security decides for COFA citizens";
        } elif kids or citizen_kids {
            out["detail"] = "SSI needs citizenship or an eligible status, but a U.S.-citizen child with a disability can still get it";
        } else {
            out = {"status": "unmet", "detail": "SSI needs citizenship or an eligible immigration status", "change_note": ""};
        }
        out["source"] = "SSA POMS SI 00502.100, SI 00502.106";
    } elif kind == "ssn" {
        if lpr {
            out = {"status": "met", "detail": "Green-card holders qualify with a Social Security number valid for work", "change_note": ""};
        } elif st == "non_citizen" {
            out = {"status": "unmet", "detail": "The EITC needs a Social Security number valid for work; an ITIN doesn't count, though you can still file with one", "change_note": ""};
        } else {
            out["detail"] = "You need a Social Security number valid for work; one issued only for benefits doesn't count";
        }
        out["source"] = "IRS, Who qualifies for the EITC";
    } elif kind == "ui" {
        if lpr {
            out = {"status": "met", "detail": "Green-card holders can file if they meet the state's wage rules", "change_note": ""};
        } elif st == "non_citizen" {
            out = {"status": "unmet", "detail": "Federal law requires work authorization for the job you lost and while claiming; a few states have separate funds, and legal aid can tell you", "change_note": ""};
        } else {
            out["detail"] = "You need work authorization for the job you lost and while claiming";
        }
        out["source"] = "26 U.S.C. 3304(a)(14)";
    } elif kind == "aca" {
        kid_note = "; U.S.-citizen children can still enroll" if kids or citizen_kids else "";
        if lpr or st in ["cuban_haitian_entrant", "cofa"] {
            out = {"status": "met", "detail": "Green-card holders, Cuban and Haitian entrants and COFA migrants qualify for savings", "change_note": ""};
        } elif st == "humanitarian" {
            if today < ACA_2027_ENROLL_DATE {
                out = {"status": "met", "detail": "Lawfully present immigrants qualify for savings in 2026", "change_note": "From January 1, 2027 savings go only to green-card holders, Cuban and Haitian entrants and COFA migrants"};
            } else {
                out = {"status": "unmet", "detail": "For coverage from January 1, 2027, savings go only to green-card holders, Cuban and Haitian entrants and COFA migrants; you may still buy a plan at full price" + kid_note, "change_note": ""};
            }
        } else {
            out = {"status": "unmet", "detail": "Marketplace plans need lawful presence, and DACA recipients aren't eligible" + kid_note, "change_note": ""};
        }
        out["source"] = "HealthCare.gov; P.L. 119-21 §71301";
    }
    return out;
}

# Coverage that doesn't follow the federal status list. Blind audit, 2026-11: these
# were hidden. Only states with a source here say more than "your state decides".
# CA: DHCS, the adult freeze "does not apply to children (0-18), pregnant".
# OR: Oregon Health Authority, "people of all ages ... no matter their immigration status".
# TX: Texas Works Handbook D-110, 1 TAC 370.401, CHIP Perinatal.
# NY: MetroPlus, NYC Health + Hospitals; the state says proof can be asked "in some cases".
glob STATE_COVERAGE: dict = {
    "CA": {"name": "Medi-Cal", "children": "met", "pregnant": "met", "adults": "unmet", "source": "California DHCS", "adult_note": "California froze new Medi-Cal enrollment for most adults 19 and over without an eligible status"},
    "OR": {"name": "the Oregon Health Plan", "children": "met", "pregnant": "met", "adults": "met", "source": "Oregon Health Authority", "adult_note": ""},
    "NY": {"name": "Child Health Plus", "children": "unknown", "pregnant": "", "adults": "", "source": "NYC Health + Hospitals", "adult_note": ""},
    "TX": {"name": "CHIP Perinatal", "children": "", "pregnant": "met", "adults": "", "source": "Texas Works Handbook D-110", "adult_note": "", "only": "chip-rule"}
};
glob CHIPRA_SOURCE: str = "CMS, Medicaid and CHIP Coverage of Lawfully Residing Children & Pregnant Women (updated April 2, 2026); CMS SHO #26-001";
glob CHIPRA_CHILDREN: list = ["AS", "AR", "CA", "CO", "CT", "MP", "DC", "DE", "FL", "GA", "HI", "IL", "IA", "KY", "LA", "ME", "MD", "MA", "MI", "MN", "MT", "NE", "NH", "NJ", "NM", "NY", "NV", "NC", "OH", "OR", "PA", "RI", "SC", "TX", "VI", "UT", "VT", "VA", "WA", "WV", "WI"];
glob CHIPRA_PREGNANT: list = ["AS", "AR", "CA", "CO", "CT", "MP", "DC", "DE", "GA", "HI", "KY", "ME", "MD", "MA", "MI", "MN", "NE", "NH", "NJ", "NM", "NY", "NV", "NC", "ND", "OH", "PA", "RI", "SC", "VI", "VT", "VA", "WA", "WV", "WI", "WY"];
glob STATE_COVERS_NOTE: str = "Some states cover children and pregnant people with their own funds, or under the federal CHIPRA option, whatever the federal list says. Your state's Medicaid office decides, so it's worth applying";

"""Coverage for a child or pregnant person whose status is outside the federal list."""
def state_coverage(rule_id: str, profile: dict, flags: list) -> dict {
    state = str(profile.get("state", "") or "");
    age = int(profile.get("age", 0) or 0);
    child = "child_status" in flags or (age > 0 and age < 19);
    pregnant = "pregnant" in flags;
    entry = STATE_COVERAGE.get(state, {});
    if entry and entry.get("only", rule_id) == rule_id {
        verdict = str(entry["pregnant"]) if pregnant else (str(entry["children"]) if child else str(entry["adults"]));
        if verdict {
            who = "pregnant people" if pregnant else ("children" if child else "adults");
            detail = str(entry["adult_note"]) if verdict == "unmet" else (str(entry["name"]) + " covers " + who + " who meet the income rules, whatever their immigration status" + (", though you may be asked for proof in some cases" if verdict == "unknown" else ""));
            if "children" in flags and not child and verdict == "unmet" {
                return {"status": "unknown", "detail": detail + ". Your children can still enroll, whatever your status", "change_note": "", "source": str(entry["source"])};
            }
            return {"status": verdict, "detail": detail, "change_note": "", "source": str(entry["source"])};
        }
    }
    if child or pregnant {
        detail = STATE_COVERS_NOTE;
        if state and state in STATE_NAMES {
            who_l = "pregnant people" if pregnant else "children";
            sname = str(STATE_NAMES[state]);
            if state in (CHIPRA_PREGNANT if pregnant else CHIPRA_CHILDREN) {
                detail = sname + " is on the federal list of states that cover lawfully present " + who_l + " with no 5-year wait. With no legal status, ask the Medicaid office about state-funded coverage";
            } else {
                detail = sname + " isn't on the federal list of states that cover lawfully present " + who_l + " with no 5-year wait. It may still have state-funded coverage, so it's worth applying";
            }
        }
        return {"status": "unknown", "detail": detail, "change_note": "", "source": CHIPRA_SOURCE};
    }
    return {};
}

"""Rules beyond income and status, each from the audit's sources: a full stop is
"unmet"; "unknown" means the office must decide, which caps the card at needs-info."""
def program_gates(rule_id: str, profile: dict) -> list {
    flags = list(profile.get("flags", []));
    age = int(profile.get("age", 0) or 0);
    has_kids = "children" in flags or "pregnant" in flags;
    state = str(profile.get("state", "") or "");
    out: list = [];
    if rule_id == "snap-rule" {
        if state == "PR" {
            out.append({"status": "unmet", "detail": "Puerto Rico has its own program, the Nutrition Assistance Program (NAP), separate from SNAP. Apply through ADSEF", "source": "USDA FNS, Puerto Rico NAP"});
        }
        if "college_student" in flags {
            out.append({"status": "unknown", "detail": "Most students at least half time can't get SNAP unless they work 20 hours a week, get work-study, or care for a young child", "source": "7 CFR 273.5"});
        }
        if "with_parents" in flags and age > 0 and age < 22 and not has_kids {
            out.append({"status": "unknown", "detail": "Under 22 and living with a parent, you usually have to apply together with them", "source": "7 CFR 273.1"});
        }
    }
    # Mixed-status households (USDA SNAP guidance on non-citizen eligibility; NILC).
    if rule_id in ["snap-rule", "medicaid-rule"] and "member_no_status" in flags {
        out.append({"status": "unknown", "detail": "Only the person without an eligible status is left out. Everyone else who qualifies, citizens and children included, can still get it, and someone who isn't applying doesn't have to give an immigration status or Social Security number", "source": ("USDA FNS, SNAP guidance on non-citizen eligibility; 7 CFR 273.4" if rule_id == "snap-rule" else "42 CFR 435.907(e): non-applicants need not give a Social Security number")});
    }
    if rule_id == "snap-rule" and "drug_felony" in flags {
        if state == "TX" {
            out.append({"status": "unknown", "detail": "Texas allows SNAP after a felony drug conviction if you keep to your parole or probation terms. A violation means a 2-year ban, and a new felony drug conviction while on SNAP means a lifetime ban", "source": "Texas Hum. Res. Code 33.018; Texas Works Handbook A-230"});
        } else {
            out.append({"status": "unknown", "detail": "Federal law bars SNAP after a felony drug conviction, but almost every state has lifted or eased that ban. The office can tell you how it applies, and others in your home can still apply", "source": "21 U.S.C. 862a; Collateral Consequences Resource Center survey"});
        }
    }
    if rule_id == "tanf-rule" and "drug_felony" in flags {
        if state == "TX" {
            out.append({"status": "unknown", "detail": "Texas keeps the federal ban on TANF after a felony drug conviction. Your children can still qualify", "source": "21 U.S.C. 862a; Collateral Consequences Resource Center survey"});
        } else {
            out.append({"status": "unknown", "detail": "Federal law bars TANF after a felony drug conviction, and many states have lifted or eased that ban. Your children can still qualify", "source": "21 U.S.C. 862a; Collateral Consequences Resource Center survey"});
        }
    }
    if rule_id == "eitc-rule" {
        if "itin" in flags {
            out.append({"status": "unmet", "detail": "The EITC needs a Social Security number valid for work; an ITIN doesn't count, though you can still file with one", "source": "IRS, Who qualifies for the EITC"});
        }
        if age > 0 and not has_kids and (age < 25 or age >= 65) {
            out.append({"status": "unmet", "detail": "Without a qualifying child, the EITC is for ages 25 to 64", "source": "IRS, Who qualifies for the EITC"});
        }
    }
    # Georgia Pathways asks for hours the engine isn't told about, so the state
    # decides. Parents under 29% of poverty don't need it.
    if rule_id == "medicaid-rule" and state == "GA" and "disabled" not in flags and "pregnant" not in flags and not medicaid_by_age(profile) and not (0 < age and age < 19) {
        inc_ga = int(profile.get("income_annual", -1));
        n_ga = max(1, int(profile.get("household_size", 0) or 0));
        if not ("children" in flags and 0 <= inc_ga and inc_ga <= fpl_annual(n_ga, "GA") * float(MEDICAID_PARENT_PCT["GA"]) / 100.0) {
            out.append({"status": "unknown", "detail": "Through Georgia Pathways you show 80 hours a month of work, school or volunteering, or that you're exempt. The state decides", "source": GA_PATHWAYS_SOURCE});
        }
    }
    if rule_id == "tanf-rule" and "no_children" in flags and not has_kids {
        out.append({"status": "unmet", "detail": "TANF requires a child in the home, or a pregnancy", "source": "45 CFR 260"});
    }
    if rule_id in ["section8-hcv-rule", "public-housing-rule"] {
        if "hud_meth_bar" in flags {
            out.append({"status": "unmet", "detail": "A conviction for making meth on assisted-housing property is a permanent federal bar. Legal aid can check how it applies to you", "source": "24 CFR 982.553, 960.204"});
        }
        if "sex_offender" in flags {
            out.append({"status": "unknown", "detail": "Housing offices must turn down anyone on a state's lifetime sex-offender registry; a fixed-term registration may differ. Legal aid can check yours", "source": "24 CFR 982.553, 960.204"});
        }
    }
    return out;
}

"""Immigrant-status test for a program, effective-dated.

status: citizen | eligible_immigrant (green card / LPR) | humanitarian
(refugee, asylee, parolee) | non_citizen | "" (unknown).
Returns {} when the program has no status test, else
{status: met|unmet|unknown, detail, change_note}.
"""
def status_rule(rule_id: str, profile: dict) -> dict {
    pol = PROGRAMS.get(str(rule_id));
    if not pol or not pol.get("status") {
        return {};
    }
    kind = str(pol["status"]);
    st = str(profile.get("citizenship", "") or "");
    today = policy_today();
    flags = list(profile.get("flags", []));
    kids = "children" in flags or "pregnant" in flags;
    if kind == "liheap" {
        if st != "non_citizen" { return {}; }
        if kids or "citizen_children" in flags {
            return {"status": "unknown", "detail": "Federal heating help needs someone in the home with an eligible status; a U.S.-citizen child can count. The state office decides", "change_note": "", "source": "ACF LIHEAP IM 1998-25"};
        }
        return {"status": "unmet", "detail": "Federal heating help needs someone in the home who is a citizen or has an eligible status", "change_note": "", "source": "ACF LIHEAP IM 1998-25"};
    }
    if not st {
        return {"status": "unknown", "detail": "Citizens, green-card holders and some other statuses qualify", "change_note": ""};
    }
    if st == "citizen" {
        return {"status": "met", "detail": "U.S. citizen", "change_note": ""};
    }
    if kind in ["childcare", "tanf", "ssi", "ssn", "ui", "aca"] {
        return benefit_status(kind, st, flags, today, kids);
    }
    # Children's programs follow the child's status: citizen children of a
    # parent with TPS or no papers can enroll.
    if str(rule_id) == "chip-rule" and "citizen_children" in flags {
        return {"status": "met", "detail": "Your children are U.S. citizens; their status is what counts", "change_note": ""};
    }
    # "Yes" to "Are you a U.S. citizen or permanent resident?"
    if st == "citizen_or_lpr" {
        return {"status": "met", "detail": "U.S. citizens and green-card holders qualify" + (" (a green card held under 5 years can mean a wait for adults)" if kind in ["snap", "medicaid"] else ""), "change_note": ""};
    }
    # P.L. 119-21 kept SNAP and Medicaid for Cuban/Haitian entrants and COFA
    # citizens (§10108, §71109; USDA FNS OBBB alien-eligibility guidance).
    if st in ["cuban_haitian_entrant", "cofa"] {
        if kind == "lsc" {
            return {"status": "unknown", "detail": "The legal-aid office checks which statuses it can serve", "change_note": ""};
        }
        who = "Cuban and Haitian entrants" if st == "cuban_haitian_entrant" else "Citizens of Micronesia, the Marshall Islands and Palau (COFA)";
        return {"status": "met", "detail": who + " still qualify under P.L. 119-21" + (", with no 5-year wait" if st == "cuban_haitian_entrant" else ""), "change_note": ""};
    }
    # The 5-year bar (PRWORA §403): adults with a green card under 5 years
    # wait for SNAP and federal Medicaid; children under 18 don't for SNAP,
    # and many states cover lawfully residing children and pregnant people.
    recent = st == "eligible_immigrant" and "lpr_recent" in flags and kind in ["snap", "medicaid"];
    if recent and not kids {
        return {"status": "unknown", "detail": "With a green card under 5 years most adults must wait for " + ("SNAP" if kind == "snap" else "federal Medicaid") + " (exceptions: refugee or asylee before the green card, veterans, disability benefits" + (", 40 quarters of work" if kind == "snap" else "") + "); some states cover you with their own funds", "change_note": ""};
    }
    if kind == "hud" {
        if st in ["eligible_immigrant", "humanitarian"] {
            return {"status": "met", "detail": "Green card, refugee and asylee status qualify for HUD programs", "change_note": ""};
        }
        # Mixed-status families get prorated aid today. HUD's February 2026 change
        # was still a proposal when this was written (NAHRO, NLIHC).
        if "citizen_children" in flags {
            return {"status": "met", "detail": "Your family can get prorated help: the amount is based on who has an eligible status, and your U.S.-citizen children count", "change_note": "HUD has proposed ending prorated help for mixed-status families; ask the housing office if that has changed", "source": "24 CFR 5.520; HUD proposed rule, February 2026"};
        }
        if kids {
            return {"status": "unknown", "detail": "A family with a child who is a citizen or has an eligible status can get prorated help; you don't need a status yourself", "change_note": "", "source": "24 CFR 5.520"};
        }
        return {"status": "unmet", "detail": "Needs an eligible immigration status; mixed-status families get prorated help", "change_note": ""};
    }
    if kind == "lsc" {
        if st in ["eligible_immigrant", "humanitarian"] or "dv" in flags {
            return {"status": "met", "detail": "LSC-funded offices can serve green-card holders, refugees, asylees and survivors of domestic violence", "change_note": ""};
        }
        return {"status": "unmet", "detail": "LSC-funded offices generally can't represent people without an eligible status (survivors of violence excepted)", "change_note": ""};
    }
    wait_note = " (adults may face a 5-year wait after getting the green card" + ("; children are exempt" if kind == "snap" else "") + ")";
    if kind == "snap" {
        if st == "eligible_immigrant" {
            return {"status": "met", "detail": "Green-card holders qualify" + wait_note, "change_note": ""};
        }
        if "citizen_children" in flags and st in ["humanitarian", "non_citizen"] {
            return {"status": "met", "detail": "Your U.S.-citizen children can get SNAP even if you can't. Apply for them, and you don't have to apply for yourself", "change_note": "", "source": "USDA FNS memo on P.L. 119-21 alien eligibility"};
        }
        if kids and st in ["humanitarian", "non_citizen"] {
            return {"status": "unknown", "detail": "Children who are U.S. citizens can get SNAP even if you can't, and so can children with a green card. You can apply just for them", "change_note": "", "source": "USDA FNS memo on P.L. 119-21 alien eligibility"};
        }
        if st == "humanitarian" {
            return {"status": "unmet", "detail": "Since July 4, 2025 (P.L. 119-21 §10108) refugees, asylees and parolees are no longer eligible for SNAP; after getting a green card they are again, with no 5-year wait", "change_note": ""};
        }
        return {"status": "unmet", "detail": "SNAP requires citizenship or a green card" + ("; U.S.-citizen children in the household can still get it" if kids else ""), "change_note": ""};
    }
    if kind == "medicaid" {
        if st == "eligible_immigrant" {
            return {"status": "met", "detail": "Green-card holders qualify" + wait_note, "change_note": ""};
        }
        if st == "humanitarian" {
            if today < OBBBA_MEDICAID_DATE {
                return {"status": "met", "detail": "Refugees and asylees qualify until September 30, 2026", "change_note": "From October 1, 2026 (P.L. 119-21 §71109) federally funded Medicaid/CHIP ends for refugees, asylees and parolees who don't have a green card"};
            }
            if "citizen_children" in flags {
                return {"status": "met", "detail": "Your U.S.-citizen children can enroll even if you can't", "change_note": "", "source": "CMS, Medicaid eligibility"};
            }
            covered = state_coverage(str(rule_id), profile, flags);
            if covered { return covered; }
            return {"status": "unmet", "detail": "Since October 1, 2026 (P.L. 119-21 §71109) refugees, asylees and parolees without a green card can't get federally funded Medicaid/CHIP; some states cover them with state funds", "change_note": ""};
        }
        if "citizen_children" in flags {
            return {"status": "met", "detail": "Your U.S.-citizen children can enroll even if you can't. For you, emergency Medicaid is available", "change_note": "", "source": "CMS, Medicaid eligibility"};
        }
        covered = state_coverage(str(rule_id), profile, flags);
        if covered { return covered; }
        if kids {
            return {"status": "unknown", "detail": "Children who are U.S. citizens can enroll whatever your status. For you, only emergency Medicaid is available in most states", "change_note": "", "source": "CMS, Medicaid eligibility"};
        }
        return {"status": "unmet", "detail": "Only emergency Medicaid is available without an eligible status, though a few states cover some adults with their own funds", "change_note": ""};
    }
    return {};
}

"""Short provenance line for the UI."""
def policy_sources -> list {
    fpl = fpl_row();
    return ["HHS " + str(fpl["year"]) + " poverty guidelines (from " + str(fpl["from"]) + ")", HUD_SOURCE + " (effective May 1, 2026)", "USDA SNAP " + str(snap_year()["fy"]) + " allotments (from " + str(snap_year()["from"]) + ")", "KFF state Medicaid expansion status (2026)", "P.L. 119-21 §10108 SNAP (Jul 4, 2025) · §71109 Medicaid/CHIP (Oct 1, 2026)"];
}

# ---------- SNAP benefit estimate ----------
# USDA's cost-of-living adjustments take effect every October 1. Each year:
# max allotment for 1–8 people + each extra person; standard deduction for
# 1–2, 3, 4, 5, 6+ people; the minimum benefit for 1–2 person households;
# the 18+ person cap (200% of the 4-person max over the 8-person max); savings
# allowed, and with someone 60 or older or disabled (USDA's asset limits).
# FY2027: USDA memo of 2026-08-21. FY2026 kept so earlier dates reproduce.
# Alaska is the urban column.
glob SNAP_YEARS: list = [
    {
        "fy": "FY2027", "from": "2026-10-01",
        "max": {
            "default": [306, 562, 808, 1023, 1217, 1463, 1616, 1841, 225],
            "AK": [392, 718, 1032, 1306, 1555, 1868, 2064, 2352, 287],
            "HI": [496, 910, 1307, 1655, 1969, 2367, 2615, 2979, 364]
        },
        "std": {
            "default": [217, 217, 217, 229, 268, 308],
            "AK": [371, 371, 371, 371, 371, 385],
            "HI": [306, 306, 306, 306, 309, 354]
        },
        "min": {"default": 25, "AK": 31, "HI": 40},
        "cap18": {"default": 3887, "AK": 4965, "HI": 6289},
        "savings": [3000, 4750]
    },
    {
        "fy": "FY2026", "from": "2025-10-01",
        "max": {
            "default": [298, 546, 785, 994, 1183, 1421, 1571, 1789, 218],
            "AK": [385, 707, 1015, 1285, 1529, 1838, 2031, 2314, 282],
            "HI": [506, 929, 1334, 1689, 2010, 2415, 2668, 3040, 371]
        },
        "std": {
            "default": [209, 209, 209, 223, 261, 299],
            "AK": [358, 358, 358, 358, 358, 374],
            "HI": [295, 295, 295, 295, 300, 344]
        },
        "min": {"default": 24, "AK": 31, "HI": 40},
        "cap18": {},
        "savings": [3000, 4500]
    }
];

"""The SNAP parameter year in force on the policy date."""
def snap_year -> dict {
    return in_force(SNAP_YEARS);
}

"""Estimated monthly SNAP benefit: max allotment − 30% of net income.

Net income = gross − 20% earned-income deduction (earnings only, so not for
Social Security, SSI or a pension) − standard deduction. USDA's formula
without the shelter, dependent-care and medical deductions, so rent,
childcare and a senior's medical costs usually raise it. Every household
must pass the net test (100% of poverty); only elderly or disabled
households skip the gross test (130%). Returns {} when income is unknown or
the household fails a test.
"""
def snap_estimate(profile: dict) -> dict {
    income = int(profile.get("income_annual", -1));
    if income < 0 {
        return {};
    }
    hh = int(profile.get("household_size", 0) or 0);
    assumed = hh <= 0;
    n = 1 if assumed else hh;
    state = str(profile.get("state", "") or "").upper();
    flags = list(profile.get("flags", []));
    elderly_disabled = "senior" in flags or "disabled" in flags;
    earned = "unearned_income" not in flags;
    gross = income / 12.0;
    (gpct, _gnote) = snap_gross_pct(profile);
    # Under the state's limit a household is categorically eligible (broad-
    # based categorical eligibility): no net test. Over it, only an elderly
    # or disabled household can still qualify, through the net test.
    categorical = state in SNAP_BBCE and gross <= fpl_annual(n, state, "snap-rule") * gpct / 100.0 / 12.0;
    if state in (SNAP_BBCE_NET_TEST_ED if elderly_disabled else SNAP_BBCE_NET_TEST) {
        categorical = False;
    }
    if gross > fpl_annual(n, state, "snap-rule") * max(1.30, gpct / 100.0) / 12.0 and not elderly_disabled {
        return {};
    }
    y = snap_year();
    region = state if state in ["AK", "HI"] else "default";
    mx = list(y["max"][region]);
    if n <= 8 {
        maxa = int(mx[n - 1]);
    } else {
        cap = int(y["cap18"].get(region, int(mx[7]) + 2 * int(mx[3])));
        maxa = min(int(mx[7]) + int(mx[8]) * (n - 8), cap);
    }
    sd = int(list(y["std"][region])[min(n, 6) - 1]);
    net = max(0.0, gross * (0.8 if earned else 1.0) - sd);
    if net > fpl_annual(n, state, "snap-rule") / 12.0 and not categorical {
        return {};
    }
    ben = int(round(maxa - 0.3 * net));
    if n <= 2 {
        ben = max(ben, int(y["min"][region]));
    }
    if state in SNAP_STATE_MIN {
        ben = max(ben, int(SNAP_STATE_MIN[state]));
    }
    age = int(profile.get("age", 0) or 0);
    if state == "MD" and (age >= 62 or (age == 0 and "senior" in flags)) {
        ben = max(ben, SNAP_MD_SENIOR_MIN);
    }
    if ben <= 0 {
        return {};
    }
    deds = ("the 20% earnings and $" + str(sd) + " standard deductions") if earned else ("the $" + str(sd) + " standard deduction; no earnings deduction for Social Security, SSI or pension income");
    raises = "Rent, childcare and medical costs usually raise it." if elderly_disabled else "Rent and childcare deductions usually raise it.";
    return {
        "monthly": ben, "max": maxa, "household": n, "assumed_household": assumed,
        "label": "≈ $" + f"{ben:,}" + "/mo",
        "basis": "USDA " + str(y["fy"]) + ": max $" + f"{maxa:,}" + " for " + str(n) + " − 30% of net income ($" + f"{int(net):,}" + "/mo after " + deds + "). " + raises,
        "source": "USDA SNAP " + str(y["fy"]) + " maximum allotments and deductions (from " + str(y["from"]) + ")"
    };
}

"""Seasonal programs: {} when always open, else {open, detail}."""
def season_rule(rule_id: str) -> dict {
    pol = PROGRAMS.get(str(rule_id));
    if not pol or not pol.get("season") {
        return {};
    }
    month = int(policy_today()[5:7]);
    lo = int(pol["season"][0]);
    hi = int(pol["season"][1]);
    return {"open": lo <= month and month <= hi, "detail": str(pol.get("season_note", ""))};
}
