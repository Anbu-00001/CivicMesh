"""Can this hosted model write the optional summary? Run it before listing one in data/models.json.

    CIVICMESH_LLM_MODELS=nvidia_nim/nvidia/some-model jac run tools/bench_models.jac
    CM_BENCH_FACTS_ONLY=1 jac run tools/bench_models.jac      (no model: prints what one would be sent)

Made-up messages go through the real engine; the model gets what the app would
send it, through the app's own stub (same prompt, limits and budget), and the
app's guards judge the result. Every summary is printed: read them all. On
2026-12-31 a model scored 28 out of 28 on automatic checks while telling a
Tagalog speaker to call an agency in the Philippines.
"""

import os;
import statistics;
import sys;
import time;
import from engine.parse { parse_intake }
import from engine.compose { merge_profiles }
import from engine.plan { build_plan, plan_need }
import from engine.score { rank_resources, question_for }
import from engine.narration_guard { first_program, invents_claims, names_first_step }
import from llm.stubs { narrate_turn }
import from walkers.eligibility { facts_for }
import from walkers.narrate { invents_numbers }
import from walkers.platform { load_catalog }

glob CASES: list = [
    "I'm a single mom with 2 kids in Houston. I earn $1,800 a month and we need food.",
    "I got an eviction notice in Chicago, I make 1500 a month, I live alone",
    "I'm 67 and can't afford my prescriptions, income 1100 a month",
    "I lost my job last week in Ohio and I have no money for rent",
    "We are refugees from Afghanistan, five people, we need a doctor in Sacramento",
    "I'm a veteran sleeping in my car in Phoenix",
    "I need help paying for child care, I make 2400 a month, two kids, Atlanta",
    "My landlord shut off the heat and I have a baby. Detroit",
    "I'm pregnant and have no insurance, Miami",
    "Need groceries this week, family of 6 in Fresno, $3,000 a month",
    "I'm undocumented and hungry in New York"
];

"""What the app sends for a first message: walkers/eligibility.jac, facts_for."""
def fact_sheet(text: str) -> str {
    profile = merge_profiles({}, parse_intake(text), text, "");
    ranking = rank_resources(load_catalog(), profile, text, 6, "en");
    question = question_for(str(ranking["ask"]["key"]), "en") if ranking["ask"]["key"] else "";
    return facts_for(ranking, build_plan(list(ranking["ranked"]), str(profile["urgency"]), "en", 4, plan_need(profile, text)), question, profile);
}

with entry {
    # CI runs this, so the tool still works on the day a model is retired.
    if str(os.environ.get("CM_BENCH_FACTS_ONLY", "")) == "1" {
        sheets = [fact_sheet(text) for text in CASES];
        for sheet in sheets { print(sheet + "\n"); }
        unnamed = [CASES[i] for i in range(len(CASES)) if not first_program(sheets[i])];
        print("FACTS " + str(len(CASES) - len(unnamed)) + " of " + str(len(CASES)) + " name a first program" + (": not " + str(unnamed) if unnamed else ""));
        sys.exit(1 if unnamed else 0);
    }
    print("model: " + str(os.environ.get("CIVICMESH_LLM_MODELS", "")).strip());
    passed = 0;
    times: list = [];
    for text in CASES {
        facts = fact_sheet(text);
        t0 = time.perf_counter();
        out = "";
        why = "";
        try {
            out = str(narrate_turn(language="English (en)", facts=facts) or "").strip();
        } except Exception as ex { why = type(ex).__name__; }
        times.append((time.perf_counter() - t0) * 1000.0);
        if out and not names_first_step(out, facts) { why = "doesn't name " + first_program(facts); }
        elif out and invents_numbers(out, facts, "") { why = "adds a number or a link"; }
        elif out and invents_claims(out, facts) { why = "adds a program or a promise"; }
        elif not out and not why { why = "empty"; }
        if not why { passed += 1; }
        print(("  ok   " if not why else "  DROP ") + str(round(times[-1])) + " ms  " + text + ("  [" + why + "]" if why else ""));
        print("       " + out.replace("\n", " "));
        # The trial API allows about 40 calls a minute.
        time.sleep(1.6);
    }
    print("SUMMARIES " + str(passed) + " of " + str(len(CASES)) + " pass, median " + str(round(statistics.median(times))) + " ms, slowest " + str(round(max(times))) + " ms. Now read them.");
    if passed < len(CASES) { sys.exit(1); }
}
