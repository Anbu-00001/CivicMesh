"""What a person is told — whole answers, no server, no LLM.

    jac run tests/check_answers.jac

The eval scores which programs come back. This file reads the answer the way a
person does: is there a next step, is each "yes", "maybe" and "no" fair, and
does a wrong number of people or a missing fact turn into a wrong reason.
Parts 1 to 11 and 20 failed before the fix they belong to (2026-12-31, 2027-01-01). Parts 12 to 19
hold behaviour that a mutation run could break without any fast check noticing.

Figures come from the primary sources, not from the engine:
  MACPAC, Exhibit 37 (December 2026): Medicaid at 65+ or with a disability
  CMS letter to Georgia, December 21, 2026: Georgia Pathways, 2027 to 2031
  26 CFR 1.36B-2(b)(1): Marketplace savings run from 100% to 400% of poverty
  42 CFR 435.603(b), 457.315(a): the expected baby counts for Medicaid and CHIP
  IRS Rev. Proc. 2025-32: EITC limits for 2026
"""

import os;
import re;
import sys;
import json;
import from engine.policy { income_limit, status_rule, fpl_annual }
import from engine.messages { msg }
import from engine.score { score_resource, rank_resources, question_for }
import from engine.parse { parse_intake }
import from engine.plan { build_plan, plan_need }
import from engine.prior { sanitize_prior }
import from engine.compose { merge_profiles, compose_reply, reply_language }

glob fails: list = [];
glob total: list = [0];
glob RES: list = json.load(open("data/resources.json"))["resources"];
glob BY_RULE: dict = {str(r["eligibility"]["rule_id"]): r for r in RES};

def check(ok: bool, what: str) -> None {
    total[0] += 1;
    if not ok { fails.append(what); }
}

def on(date: str) -> None {
    os.environ["CIVICMESH_POLICY_DATE"] = date;
}

def prof(n: int, income_mo: int, state: str = "", flags: list = [], age: int = 0, citizenship: str = "") -> dict {
    return {"household_size": n, "income_annual": income_mo * 12 if income_mo >= 0 else -1, "state": state, "flags": list(flags), "age": age, "citizenship": citizenship, "language": "en"};
}

"""One program, scored on its own."""
def card(rule_id: str, p: dict, message: str = "") -> dict {
    r = BY_RULE[rule_id];
    return score_resource(r, r["eligibility"], p, message);
}

"""The income line of a card: its status and everything written on it."""
def income_line(c: dict) -> list {
    row = [x for x in c["criteria"] if x["key"] == "income"][0];
    return [str(row["status"]), str(row["detail"]) + " " + str(row.get("note", ""))];
}

"""One chat turn, the way the server's walkers do it."""
def turn(text: str, prior: dict = {}, answering: str = "") -> dict {
    p = merge_profiles(sanitize_prior(prior), parse_intake(text), text, answering);
    case_text = str(p.get("case_text", text));
    lang = str(p.get("language") or "en");
    guessed = not p.get("category");
    if guessed and not p.get("flags") { return {"profile": p, "names": [], "sure": [], "ask": "need", "reply": "", "ranked": [], "near": [], "steps": []}; }
    if guessed { p["category"] = "housing"; p["category_conf"] = 0.1; p["defaulted_category"] = True; }
    items = [{"resource": r, "rule": r["eligibility"], "form": r["form"]} for r in RES];
    rk = rank_resources(items, p, case_text, 6, lang if lang in ["en", "es"] else "en");
    if p.get("defaulted_category") { rk["ranked"] = [s for s in rk["ranked"] if s["pinned"]]; }
    plan = build_plan(rk["ranked"], str(p.get("urgency", "within_weeks")), reply_language(lang), 4, plan_need(p, case_text));
    key = str(rk["ask"]["key"]);
    return {
        "profile": p, "ranked": rk["ranked"], "names": [str(s["resource_name"]) for s in rk["ranked"]],
        "sure": [str(s["resource_name"]) for s in rk["ranked"] if s["tier"] in ["likely", "possible"]],
        "ask": key, "near": rk["near_misses"], "steps": plan["steps"],
        "reply": compose_reply(reply_language(lang), p, rk, plan, [], question_for(key, reply_language(lang)) if key else "")
    };
}

def has(names: list, part: str) -> bool {
    return bool([n for n in names if part in str(n)]);
}

with entry {
    on("2027-01-02");

    # ---- 1. No money, and no cash program fits: still a next step ----
    # Three people were told nothing at all: every cash program on the list is
    # for one situation (taxes, a lost job, a disability), and none was named.
    for text in [
        "I can't work because of my back, I'm 52, no income, Pennsylvania",
        "I hurt my back and can't work anymore. I am 52 with no money. PA",
        "I have no money, I'm 45, live alone in Texas",
        "No tengo dinero, vivo solo en Texas"
    ] {
        t = turn(text);
        # With no income stated SNAP is a "maybe"; "no income" makes it a yes.
        check(has(t["sure"] if "no income" in text else t["names"], "SNAP"), "no money: SNAP is offered — " + text);
        check(t["ask"] == "disability", "no money: a disability opens SSI and SSDI, so ask — " + text + " — asked " + str(t["ask"]));
        check(len(t["steps"]) > 0 and "2-1-1" not in str(t["reply"])[:60], "no money: the answer has a first step — " + text);
        check("911" in str(t["reply"]) and "988" in str(t["reply"]), "no money: 911 and 988 stay in the answer — " + text);
    }
    t1 = turn("I have no money, I'm 45, live alone in Texas");
    t2 = turn("No", t1["profile"], "disability");
    check(has(t2["names"], "SNAP") and t2["ask"] == "children", "after no disability, ask about children (TANF) — asked " + str(t2["ask"]));
    t3 = turn("Yes", t1["profile"], "disability");
    check(has(t3["names"], "SSI"), "yes to a disability brings SSI");
    # A cash question the list can answer stays on its topic.
    t4 = turn("I need help filing my taxes. I earn $1500 a month, 1 person, Ohio");
    check(has(t4["names"], "VITA") and not has(t4["names"], "SNAP"), "taxes: no food programs mixed in");
    t5 = turn("I lost my job last week in Ohio, I need cash");
    check(has(t5["names"], "nemployment") and not has(t5["names"], "TEFAP"), "a lost job still leads to unemployment benefits");

    # ---- 2. Income known, household size not ----
    big = card("wic-rule", prof(0, 12000, "OH"), "I need help with formula for my baby");
    check(big["tier"] == "unlikely" and income_line(big)[0] == "unmet", "WIC at $144,000 with no household size isn't a yes or a maybe, got " + str(big["tier"]));
    check(card("wic-rule", prof(0, 6000, "OH"), "I need help with formula for my baby")["tier"] == "needs_info", "WIC at $72,000 with no household size stays open: it fits a household of 6");
    check("household of" in str(big["counterfactual"]) and "if yearly household income were" not in str(big["counterfactual"]), "over every limit up to 8 people: name the household size that fits — " + str(big["counterfactual"]));
    n_needed = int(re.search("household of (\\d+)", str(big["counterfactual"]) + " household of 0").group(1));
    check(n_needed > 8 and fpl_annual(n_needed, "OH") * 1.85 >= 144000 - 1 and fpl_annual(n_needed - 1, "OH") * 1.85 < 144000, "WIC at $144,000 fits a household of " + str(n_needed));

    # ---- 3. Marketplace savings start at 100% of poverty ----
    ins = "I need health insurance";
    for (st, mo) in [("TX", 1000), ("OH", 1000), ("TX", 0), ("", 900)] {
        c = card("aca-rule", prof(1, mo, st, [], 40, "citizen"), ins);
        check(c["tier"] == "unlikely", f"Marketplace savings at ${mo} a month in {st or 'an unnamed state'} aren't a match, got {c['tier']}");
        check("$15,960" in str(c["counterfactual"]), f"...and the card says savings start at $15,960: {c['counterfactual']}");
    }
    check(card("aca-rule", prof(1, 1500, "TX", [], 40, "citizen"), ins)["tier"] in ["likely", "possible"], "Marketplace savings at $18,000 a year for one stay a match");
    check(card("aca-rule", prof(4, 2500, "TX", [], 40, "citizen"), ins)["tier"] == "unlikely", "$30,000 for four is under 100% of poverty ($33,000)");
    check(card("aca-rule", prof(1, 5400, "TX", [], 40, "citizen"), ins)["tier"] not in ["likely", "possible"], "over 400% of poverty there are no savings");

    # ---- 4. EITC: sure, unsure, no ----
    tax = "can I get the EITC on my taxes";
    for (mo, flags, want) in [(4000, ["children"], "met"), (4600, ["children"], "unknown"), (5600, ["children"], "unknown"), (6100, ["children"], "unmet"), (1500, [], "met"), (1900, [], "unknown"), (2400, [], "unmet"), (0, ["children"], "unknown"), (0, [], "unknown")] {
        c2 = card("eitc-rule", prof(3 if flags else 1, mo, "OH", flags, 35, "citizen"), tax);
        got = income_line(c2);
        check(got[0] == want, f"EITC at ${mo * 12:,} a year {'with' if flags else 'without'} children: want {want}, got {got[0]} — {got[1]}");
        if want == "unmet" { check(c2["tier"] == "unlikely", f"EITC over every limit is a no, got {c2['tier']}"); }
        if want == "unknown" { check(c2["tier"] in ["possible", "needs_info"], f"EITC in between is a maybe, got {c2['tier']}"); }
    }
    check("$51,593" in income_line(card("eitc-rule", prof(3, 4600, "OH", ["children"], 35, "citizen"), tax))[1], "EITC in between: the card names the limit for one child");
    check("work" in income_line(card("eitc-rule", prof(3, 0, "OH", ["children"], 35, "citizen"), tax))[1], "EITC with no income: the card says it takes income from work");
    ssonly = card("eitc-rule", prof(1, 1200, "OH", ["unearned_income"], 50, "citizen"), tax);
    check(income_line(ssonly)[0] == "unknown", "EITC: benefits alone aren't income from work");

    # ---- 5. Medicaid at 65 and over, or with a disability, state by state ----
    level = {
        "AL": 75, "AK": 60, "AZ": 75, "AR": 80, "CA": 138, "CO": 75, "CT": 64, "DE": 75, "DC": 100, "FL": 88, "GA": 75, "HI": 100, "ID": 77,
        "IL": 100, "IN": 100, "IA": 75, "KS": 75, "KY": 75, "LA": 75, "ME": 100, "MD": 75, "MA": 100, "MI": 100, "MN": 100, "MS": 75,
        "MO": 85, "MT": 75, "NE": 100, "NV": 75, "NH": 76, "NJ": 100, "NM": 75, "NY": 138, "NC": 100, "ND": 90, "OH": 75, "OK": 100,
        "OR": 75, "PA": 100, "RI": 100, "SC": 100, "SD": 75, "TN": 75, "TX": 75, "UT": 100, "VT": 112, "VA": 80, "WA": 75, "WV": 75, "WI": 100, "WY": 75
    };
    check(len(level) == 51, "every state and D.C. is in the test's own table");
    for (st, pct) in level.items() {
        lim = income_limit("medicaid-rule", prof(1, 1000, st, ["senior"], 70));
        check(abs(int(lim["limit"]) - int(round(fpl_annual(1, st) * pct / 100.0))) <= 1, f"{st} at 70: {pct}% of poverty, got {lim['label']}");
        check("expansion adults" not in str(lim["note"]) and "80 hours" not in str(lim["note"]), st + " at 70: nothing about the expansion's work rule");
    }
    # Arkansas's 80% is for 65 and over; with a disability it is the SSI level.
    # Massachusetts goes to 133% with a disability.
    for (st, pct) in {"TX": 75, "FL": 88, "SC": 100, "WI": 100, "TN": 75, "AR": 138, "OH": 138, "NY": 138}.items() {
        lim = income_limit("medicaid-rule", prof(1, 1000, st, ["disabled"], 45));
        check(abs(int(lim["limit"]) - int(round(fpl_annual(1, st) * pct / 100.0))) <= 1, f"{st} at 45 with a disability: {pct}% of poverty, got {lim['label']}");
        if st in ["TX", "FL", "SC", "WI", "TN"] { check("expansion adults" not in str(lim["note"]).lower(), st + " has no expansion adults"); }
    }
    # 60 to 64 with no disability, children or pregnancy: too young for the 65+ group.
    check(bool(income_limit("medicaid-rule", prof(1, 900, "TX", ["senior"], 62)).get("blocked")), "Texas at 62 with no disability is in the coverage gap");
    check(not income_limit("medicaid-rule", prof(1, 900, "TX", ["senior"], 0)).get("blocked"), "'I'm a senior' with no age isn't told no");
    check("medical bills" in str(income_limit("medicaid-rule", prof(1, 1000, "NY", ["senior"], 70))["note"]), "New York at 70: medical bills can bring you under the line");
    check("medical bills" not in str(income_limit("medicaid-rule", prof(1, 1000, "TX", ["senior"], 70))["note"]), "Texas has no spend-down for people 65 and over");

    # ---- 6. Far over a typical limit is a no ----
    for (rid, msg_text) in [("tefap-rule", "we need food"), ("aba-fla-rule", "I need a lawyer for my divorce"), ("dental-clinic-rule", "I need a dentist"), ("law-clinic-rule", "I need a lawyer"), ("chip-rule", "my kids need insurance")] {
        rich = card(rid, prof(3, 25000, "", ["children"], 40, "citizen"), msg_text);
        check(rich["tier"] == "unlikely", f"{rid} at $300,000 a year is a no, got {rich['tier']}");
        near_line = card(rid, prof(3, 5200, "", ["children"], 40, "citizen"), msg_text);
        check(near_line["tier"] != "unlikely", f"{rid} a little over the typical line stays open, got {near_line['tier']}");
    }

    # ---- 7. CHIP counts the baby on the way ----
    with_baby = income_limit("chip-rule", prof(2, 3000, "TX", ["pregnant"], 28));
    check("household of 3" in str(with_baby["label"]), "CHIP: two people and a pregnancy count as three — " + str(with_baby["label"]));

    # ---- 8. Parents of a child 14 or older ----
    # P.L. 119-21 moved both lines to 14. The engine doesn't know the ages, so
    # it says it as a condition, never as this parent's own limit.
    for rid in ["snap-rule", "medicaid-rule"] {
        n8 = str(income_limit(rid, prof(3, 1000, "IL", ["children"], 35))["note"]);
        check("14 or older" in n8, rid + ": a parent is told what changes when the youngest is 14 — " + n8);
        check("14 or older" not in str(income_limit(rid, prof(3, 1000, "IL", ["children", "disabled"], 35))["note"]), rid + ": not with a disability");
        check("14 or older" not in str(income_limit(rid, prof(3, 1000, "IL", ["children"], 67))["note"]), rid + ": not at 67");
        check("14 or older" not in str(income_limit(rid, prof(3, 1000, "IL", ["children", "pregnant"], 30))["note"]), rid + ": not in pregnancy");
    }
    check("14 or older" not in str(income_limit("medicaid-rule", prof(3, 100, "TX", ["children"], 35))["note"]), "Texas has no Medicaid work rule for parents either");

    # ---- 9. VITA's usual limit ----
    check(income_line(card("vita-rule", prof(1, 2000, "OH", [], 40), "help with my taxes"))[0] == "met", "VITA at $24,000 is a yes");
    vita_line = income_line(card("vita-rule", prof(1, 2000, "OH", [], 40), "help with my taxes"))[1];
    check("No income limit" not in vita_line and "$70,244" in vita_line, "VITA: not 'no limit' and a limit in one line — " + vita_line);
    check(card("vita-rule", prof(1, 6200, "OH", [], 40), "help with my taxes")["tier"] != "unlikely", "VITA a little over the usual line stays open");
    check(card("vita-rule", prof(1, 20000, "OH", [], 40), "help with my taxes")["tier"] == "unlikely", "VITA at $240,000 is a no");

    # ---- 10. School lunch needs a child in school ----
    baby = card("nslp-rule", prof(2, 1000, "OH", ["children"], 25), "I have a 3 month old baby and need food");
    check(baby["tier"] == "needs_info", "school lunch with only a baby named is a question, got " + str(baby["tier"]));
    for text10 in ["I need food for my kids", "my 9 year old and my baby need food", "I have a newborn and two kids in school", "food for my son"] {
        check(card("nslp-rule", prof(3, 1000, "OH", ["children"], 25), text10)["tier"] in ["likely", "possible"], "school lunch stays a match: " + text10);
    }

    # ---- 11. Georgia Pathways ----
    ga = card("medicaid-rule", prof(1, 1000, "GA", [], 40, "citizen"), "I need health insurance");
    check(ga["tier"] == "needs_info", "Georgia, 40, $12,000, no children: Pathways can cover this, got " + str(ga["tier"]));
    check("Georgia Pathways" in str(ga["criteria"]) and "at any income" not in str(ga), "Georgia: the card names Pathways and drops 'can't get it at any income'");
    check("80 hours" in str(ga["criteria"]), "Georgia: the card names the 80 hours");
    ga_over = card("medicaid-rule", prof(1, 1800, "GA", [], 40, "citizen"), "I need health insurance");
    check(ga_over["tier"] == "unlikely", "Georgia at 135% of poverty is over Pathways' 100%, got " + str(ga_over["tier"]));
    check(bool(income_limit("medicaid-rule", prof(1, 900, "TX", [], 40)).get("blocked")), "Texas still has no group for this person");

    # ==== What a crisis answer must look like ====
    # A mutation run on 2026-12-31 removed these one at a time and no fast
    # check noticed: only the browser and end-to-end tests read whole answers.

    # ---- 12. Every answer that isn't a crisis answer ends with 911 and 988 ----
    langs = sorted([str(f)[:-5] for f in os.listdir("data/i18n") if str(f).endswith(".json")]);
    check(len(langs) >= 69, "every catalog is read here: " + str(len(langs)));
    for code in langs {
        p12 = dict(parse_intake("I need food in Ohio, 2 of us, we earn $1000 a month"), language=code);
        items12 = [{"resource": r, "rule": r["eligibility"], "form": r["form"]} for r in RES];
        rk12 = rank_resources(items12, p12, "I need food in Ohio, 2 of us, we earn $1000 a month", 6, code if code in ["en", "es"] else "en");
        plan12 = build_plan(rk12["ranked"], "within_weeks", code, 4, "food");
        said = compose_reply(code, p12, rk12, plan12, [], "");
        check("911" in said and "988" in said, code + ": an ordinary answer carries 911 and 988");
        check("SNAP" in said, code + ": an ordinary answer names the first program");
        # "Why this one": the engine's own reason, in the person's language.
        check(str(msg(code, "why.income")) in said, code + ": the answer says why the first program was picked");
    }

    # ---- 13. In a crisis the right line comes before anything else ----
    for (text, line, flag) in [
        ("I want to kill myself and I need food in Ohio", "988", "self_harm"),
        ("My husband hits me and I need food in Ohio for my kids", "1-800-799-7233", "dv"),
        ("My uncle touches my daughter and we need help in Ohio", "1-800-422-4453", "child_abuse"),
        ("I was raped last night and I need a doctor in Ohio", "1-800-656-4673", "sexual_assault"),
        ("My boss took my passport and won't let me leave the house, I work with no pay", "1-888-373-7888", "trafficking")
    ] {
        c13 = turn(text);
        reply13 = str(c13["reply"]);
        check(flag in c13["profile"]["flags"], text + ": read as " + flag);
        check(line in reply13.split("\n\n")[0], text + ": " + line + " is in the first paragraph — " + reply13[:120]);
        for s in c13["ranked"] {
            if s["pinned"] { continue; }
            at = reply13.find(str(s["resource_name"]));
            check(at < 0 or at > reply13.find(line), text + ": the line comes before " + str(s["resource_name"]));
        }
        check(c13["ask"] == "", text + ": a danger turn asks nothing, asked " + str(c13["ask"]));
        check(len(c13["steps"]) == 0 or line in str(c13["steps"][0]) or bool([s for s in c13["ranked"] if s["pinned"] and s["resource_name"] == c13["steps"][0]["agency_name"]]), text + ": the plan starts with a safety line");
    }
    for text13 in ["My daughter ran away last night and I don't know where she is", "my 16 year old ran away"] {
        gone = turn(text13);
        check(bool([s for s in gone["ranked"] if s["pinned"] and "Runaway" in str(s["resource_name"])]), "a missing child brings the runaway line to the top: " + text13);
    }

    # ---- 14. Danger the server sealed outlasts the text ----
    kept = sanitize_prior({"case_text": "I need food", "flags": ["self_harm"], "category": "food"}, ["self_harm"]);
    check("self_harm" in kept["flags"], "a sealed danger flag stays after the words are cut");
    check("self_harm" not in sanitize_prior({"case_text": "I need food", "flags": ["self_harm"], "category": "food"}, [])["flags"], "an unsealed one with no words behind it is dropped");
    check("veteran" not in sanitize_prior({"case_text": "I need food", "flags": ["veteran"], "category": "food"}, ["veteran"])["flags"], "the seal is for danger only");

    # ---- 15. "Do you have a safe place to sleep tonight?" — "No" ----
    h1 = turn("I need help with housing in Ohio");
    h2 = turn("No", h1["profile"], "homeless");
    check("homeless" in h2["profile"]["flags"], "no safe place tonight means homeless");
    h3 = turn("Yes", h1["profile"], "homeless");
    check("homeless" not in h3["profile"]["flags"], "a safe place tonight doesn't");

    # ==== Rules at their edges ====
    # ---- 16. Status ----
    hurt = dict(prof(2, 1000, "OH", ["dv"], 30), citizenship="non_citizen");
    check(status_rule("lsc-rule", hurt)["status"] == "met", "legal aid takes survivors of abuse whatever their status (45 CFR 1626.4), got " + str(status_rule("lsc-rule", hurt)["status"]));
    check(status_rule("lsc-rule", dict(hurt, flags=[]))["status"] != "met", "without the abuse the status rule stands");
    for rid in ["section8-hcv-rule", "public-housing-rule"] {
        check(status_rule(rid, dict(prof(2, 1000, "OH", [], 30), citizenship="humanitarian"))["status"] == "met", rid + ": refugees and asylees qualify");
    }

    # ---- 17. Ages, to the year ----
    check(card("csfp-rule", prof(1, 1000, "OH", ["senior"], 60, "citizen"), "I need food")["tier"] != "unlikely", "the senior food box starts at 60, not after it");
    check(card("csfp-rule", prof(1, 1000, "OH", [], 59, "citizen"), "I need food")["tier"] == "unlikely", "59 is too young for it");
    check(bool(income_limit("medicaid-rule", prof(1, 5000, "TX", ["former_foster"], 25)).get("none")), "former foster youth keep Medicaid at 25, at any income");
    check(not income_limit("medicaid-rule", prof(1, 5000, "TX", ["former_foster"], 26)).get("none"), "not at 26");
    check("100%" not in str(income_limit("medicaid-rule", prof(1, 1000, "OH", [], 64))["label"]) and "138%" in str(income_limit("medicaid-rule", prof(1, 1000, "OH", [], 64))["label"]), "64 is still in the expansion");
    check("75%" in str(income_limit("medicaid-rule", prof(1, 1000, "OH", [], 65))["label"]), "65 isn't");
    check(bool(income_limit("medicaid-rule", prof(1, 900, "TX", ["minor"], 16)).get("blocked")) == False, "a 16-year-old in Texas isn't an adult without children");

    # ---- 18. Limits, to the percent ----
    check(abs(int(income_limit("msp-rule", prof(1, 1000, "OH", ["senior"], 70))["limit"]) - int(round(fpl_annual(1, "OH") * 1.35))) <= 1, "Medicare Savings Programs reach 135% of poverty");

    # ---- 19. A missed limit is never "likely" ----
    for r in RES {
        rid = str(r["eligibility"]["rule_id"]);
        for (inc_mo, flags19, age19) in [(9000, ["children"], 35), (4000, ["children", "homeless"], 35), (3000, ["senior", "disabled"], 70), (2500, ["veteran", "disabled"], 45)] {
            s19 = card(rid, prof(1, inc_mo, "OH", flags19, age19, "citizen"), "I need food and rent help for my kids, my taxes, a doctor, a dentist and a lawyer");
            if [c for c in s19["criteria"] if c["status"] == "unmet"] {
                check(s19["tier"] != "likely", rid + " has an unmet rule and reads 'likely': " + str([c["detail"] for c in s19["criteria"] if c["status"] == "unmet"]));
            }
        }
    }

    # ---- 20. The line named for safety is one a person can call now ----
    # "My mom slaps my 80 year old grandfather" opened with "Adult Protective
    # Services (state directory) —  (24/7, free and confidential)".
    shown = 0;
    texts: list = ["My mom slaps my 80 year old grandfather", "I need food. The aide is hitting my grandmother", "mi esposo me golpea y golpea a mi abuela"];
    for name in ["golden_crisis", "golden_danger", "golden_probes"] {
        texts += [str(c["text"]) for c in json.load(open("tests/" + name + ".json", encoding="utf-8"))["cases"]];
    }
    for t in texts {
        r20 = turn(t);
        for m in re.finditer("\\*\\*(?:First, your safety|Primero, su seguridad):\\*\\* (.*?) — (.*?) \\((.*?)\\)", str(r20["reply"])) {
            shown += 1;
            check(bool(re.match("^[0-9][0-9-]*$", m.group(2))), "a safety line with no number: " + m.group(0));
            check(not re.search("adult protective|eldercare locator", m.group(1).lower()), "not a round-the-clock line: " + m.group(0));
        }
        if [s for s in r20["ranked"] if s["pinned"]] {
            check(bool(re.search("988|911|1-8\\d\\d-", str(r20["reply"]))), "a pinned danger with no number in the reply: " + t[:60]);
            check(bool(r20["steps"]) and bool(r20["steps"][0]["contact_info"]), "the first step in danger has no number: " + t[:60]);
        }
    }
    check(shown > 300, "only " + str(shown) + " safety lines were checked");

    # ---- 21. An eviction gets legal aid, and never starts at a job centre ----
    # "I lost my job and I got an eviction notice" began with a job centre and
    # unemployment insurance. No eviction answer listed legal aid, and adults
    # got the National Runaway Safeline (blind audit, 2026-11, F7).
    for t in ["I got an eviction notice", "I lost my job and I got an eviction notice", "I lost my job and can't pay rent, getting evicted",
              "got a notice to quit, need help with rent and bills, I lost my job", "tengo una orden de desalojo y perdí mi trabajo, necesito ayuda con la renta",
              "I need help with rent, I have a court date about my apartment"] {
        r21 = turn(t);
        listed = [str(s["resource_name"]) for s in r21["ranked"]];
        check(bool([n for n in listed if "LawHelp" in n or "Legal Services Corporation" in n]), "an eviction with no legal aid: " + t + " -> " + str(listed));
        check(not [n for n in listed if "Runaway" in n], "a tenant isn't a runaway: " + t);
        first = str(r21["steps"][0]["agency_name"]) if r21["steps"] else "";
        check(bool(re.search("LawHelp|Legal Services|Catholic Charities", first)), "an eviction starts at " + first + ": " + t);
    }
    check(not [s for s in turn("We just need help with rent")["ranked"] if "Runaway" in str(s["resource_name"])], "a renter isn't a runaway");
    for t in ["I'm 17 and my parents kicked me out", "my daughter ran away last night", "I'm 16 and I can't go home"] {
        check(bool([s for s in turn(t)["ranked"] if "Runaway" in str(s["resource_name"]) and s["pinned"]]), "the Runaway Safeline leads for: " + t);
    }
    check("Eldercare Locator" in str(turn("my son is stealing from my elderly mother")["steps"][0]["agency_name"]), "elder abuse starts at a number, also when the need is legal");

    # ---- 22. "Just me" settles whether there are children at home ----
    for first in ["I need food", "I need money", "I need health insurance"] {
        p22 = dict(turn(first)["profile"]);
        asked22: list = [];
        for turns in range(12) {
            r22 = turn("just me" if (asked22 and asked22[-1] == "household") else ({"location": "Ohio", "age": "34", "income": "about $1,500 a month", "citizenship": "I'm a US citizen"}.get(asked22[-1], "no") if asked22 else first), p22 if asked22 else {}, asked22[-1] if asked22 else "");
            p22 = dict(r22["profile"]);
            if not r22["ask"] { break; }
            check(str(r22["ask"]) not in asked22, first + ": asked twice about " + str(r22["ask"]));
            check(not ("household" in asked22 and r22["ask"] == "children"), first + ": asked about children at home after 'just me'");
            asked22.append(str(r22["ask"]));
        }
        check("household" in asked22, first + ": never asked who lives there, so this checked nothing");
    }
    # ---- 23. A button says what its label says ----
    hurt23 = turn("A child is being hurt", {}, "safety")["profile"];
    check("child_abuse" in hurt23["flags"] and "children" not in hurt23["flags"] and int(hurt23["household_size"]) == 0, "'A child is being hurt' also says who lives there: " + str([hurt23["flags"], hurt23["household_size"]]));
    money23 = turn("I need help with money or child care", {}, "need");
    check("children" not in money23["profile"]["flags"], "'Money & child care' puts children at home");
    check(has(money23["names"], "Child Care"), "'Money & child care' lost the child care program: " + str(money23["names"]));
    cash23 = turn("I need cash assistance");
    shown23: list = cash23["ranked"] + cash23["near"];
    tanf23 = [s for s in shown23 if "TANF" in str(s["resource_name"])];
    check(bool(tanf23) and tanf23[0]["tier"] == "needs_info", "cash aid for families should turn on children at home");
    none23 = turn("no", cash23["profile"], "children");
    left23: list = none23["ranked"] + none23["near"];
    check(not [s for s in left23 if "TANF" in str(s["resource_name"]) and s["tier"] != "unlikely"], "no children at home, and family cash aid is still a maybe");

    for unsure in ["I don't know", "prefer not to say", "skip", "yes", "no, but I'm pregnant"] {
        r23 = turn(unsure, cash23["profile"], "children");
        check("no_children" not in r23["profile"]["flags"], "'" + unsure + "' was taken as no children");
    }

    # Said in passing, one person isn't proof: a parent may mean "I'm single".
    check(turn("I'm single, I make $900 a month in Ohio, I need food")["profile"]["household_size"] in [0, 1], "the reading of 'single' changed: check the rule above");

    # ---- 24. Trouble with a landlord gets tenant help ----
    # "My landlord won't give back my deposit" listed rent money and vouchers only.
    for t in ["my landlord won't give back my deposit", "my landlord is harassing me", "my landlord wants me out", "my landlord is selling the house and told us to leave",
              "I have a problem with my landlord and need housing help", "mi casero no me devuelve el depósito"] {
        r24 = turn(t);
        first = str(r24["steps"][0]["agency_name"]) if r24["steps"] else "";
        check(has(r24["names"], "LawHelp"), "a landlord problem with no tenant help: " + t + " -> " + str(r24["names"]));
        check("LawHelp" in first or "Legal Services" in first, "a landlord problem starts at " + first + ": " + t);
    }
    # Money for rent is what this one is about, landlord or not.
    rent24 = turn("my landlord raised the rent and I can't pay it");
    check(has(rent24["names"], "LawHelp") and not "LawHelp" in str(rent24["steps"][0]["agency_name"]), "a rent increase should start with rent help and list tenant help: " + str(rent24["names"]));
    check(not has(turn("I need help with rent")["names"], "LawHelp"), "plain rent help turned into a legal case");
    # The Runaway Safeline is for young people who left home, not for a light bill.
    for t in ["I need help paying my electric bill", "we lost everything in the hurricane", "I need help with housing"] {
        check(not has(turn(t)["names"], "Runaway"), "an adult's bill or storm isn't a runaway: " + t);
    }
    check(has(turn("I have nowhere to sleep tonight")["names"], "Runaway"), "with no age given, a homeless person may be a teenager");

    # ---- 25. A status someone gave is not asked for again ----
    # "I'm undocumented and I have 2 kids, need food stamps" was answered with
    # "Are you a U.S. citizen or permanent resident?".
    for (said25, want25) in [("I'm undocumented", "non_citizen"), ("I'm a refugee", "humanitarian"), ("I have a green card", "eligible_immigrant"), ("I have DACA", "non_citizen"), ("soy indocumentado", "non_citizen")] {
        for rest in [", I have 2 kids, $1500 a month in Texas, need food stamps", ", family of 3, $2000 a month in California, my kids need health insurance", ", I need help with rent", ", I need food"] {
            r25 = turn(said25 + rest);
            check(r25["profile"]["citizenship"] == want25, "'" + said25 + rest + "' is read as " + str(r25["profile"]["citizenship"]));
            check(r25["ask"] != "citizenship" and "citizen or permanent resident" not in str(r25["reply"]), "asked about status after: " + said25 + rest);
        }
    }
    check("citizenship" in [turn(t)["ask"] for t in ["I live alone in Ohio, I'm 40, $900 a month, no disability, need food stamps", "I'm 34, single mom, 2 kids, Ohio, $1,800 a month, need food"]], "nobody is asked about status any more, so this checked nothing");

    # ---- 26. A legal problem starts with the office for that problem ----
    # "I need a lawyer. I got an eviction notice" started at an online Q&A that
    # answers within a few days, ahead of the directory of local legal aid.
    for (t, want26) in [("I need a lawyer. I got an eviction notice", "LawHelp"), ("I need legal help, I got an eviction notice. Columbus, Ohio", "LawHelp"), ("my landlord won't fix the mold, I need legal help", "LawHelp"),
                        ("my boss hasn't paid me in three weeks, I need legal help", "Wage and Hour"), ("I need a lawyer, a debt collector is suing me", "Consumer Financial")] {
        steps26 = turn(t)["steps"];
        check(bool(steps26) and want26 in str(steps26[0]["agency_name"]), t + " starts at " + (str(steps26[0]["agency_name"]) if steps26 else "nothing"));
    }
    check("Free Legal Answers" in str(turn("I need a lawyer")["steps"][0]["agency_name"]), "a legal question with no topic should start with what takes least time");

    for f in fails { print("  ✗ " + f); }
    print(f"Whole answers: {total[0]} checks");
    print("  PASS" if not fails else f"  FAIL ({len(fails)})");
    if fails { sys.exit(1); }
}
