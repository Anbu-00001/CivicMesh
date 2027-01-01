"""The app's walkers and the typed library (casetools/) give one person the same answer.

tests/check_casetools.py compares them case by case below the walkers; this runs
the walkers, so a rule added in one of them alone would show here.
"""

import from walkers.intake { IntakeWalker }
import from walkers.seed { SeedWalker }
import from casetools { screen_case, screen, from_profile }

test "walkers_and_library_agree" {
    root spawn SeedWalker(user_id="casetools");
    said = [
        "I'm 34, single mom with 2 kids in Ohio, $1,800 a month, I need food",
        "I lost my job and I got an eviction notice in Columbus, Ohio",
        "My mom is 70 and needs help paying for her medicine, $1,200 a month in Texas",
        "Necesito comida para mi familia, somos 4 y ganamos $2,500 al mes en Arizona",
        "my husband hits me and I need somewhere to stay with my son",
        "I want to kill myself"
    ];
    for (n, text) in enumerate(said) {
        intake = root spawn IntakeWalker(conversation=text, user_id="casetools_" + str(n));
        app = intake.reports[-1];
        profile = dict(app["profile"]);
        typed = screen_case(profile, text);
        again = screen(from_profile(profile, text));
        for (who, r) in [("as the app holds it", typed), ("as typed facts", again)] {
            mine = [m.name for m in r.programs];
            theirs = [str(m["resource_name"]) for m in app["matches"]];
            assert mine == theirs , text + " (" + who + "): " + str(mine) + " != " + str(theirs);
            for (a, b) in zip(r.programs, app["matches"]) {
                assert a.crisis_line or a.verdict == b["tier"] , text + ": " + a.name + " is " + str(a.verdict) + ", not " + str(b["tier"]);
            }
            assert [s.name for s in r.first_steps] == [str(s["agency_name"]) for s in app["plan"]["steps"]] , text + " (" + who + "): different first steps";
            for line in r.safety.lines {
                assert line.phone in str(app["reply"]) , text + ": the app's reply doesn't name " + line.phone;
            }
        }
    }
    print("✓ The walkers and the typed library agree on " + str(len(said)) + " cases");
}
