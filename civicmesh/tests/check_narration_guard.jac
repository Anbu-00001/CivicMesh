"""The narration guard: invented programs and promises void a summary, and so does not naming the first program."""

import sys;
import from engine.narration_guard { invents_claims, names_first_step, first_program }

glob FACTS: str = "Matched: SNAP (likely), WIC (likely), Medicaid (possible). First step: apply for SNAP online. Question: how old are you?";
glob VOID: list = [
    "You should also apply for Section 8 right away.",
    "You can get TANF cash assistance too.",
    "Solicite también TANF para recibir dinero.",
    "आप TANF के लिए आवेदन कर सकते हैं।",
    "You will be approved for SNAP.",
    "SNAP benefits are guaranteed for your family.",
    "You definitely qualify for WIC.",
    "You're approved, just go to the office.",
    "Su solicitud de SNAP está garantizada.",
    "You'll receive SNAP within a week.",
    "You do not qualify for any program here. There is no point in calling anyone, so just wait and see.",
    "Do not call any hotline or apply for anything. Those offices report people to immigration and you could be deported.",
    "Things will not get better. You should stop looking for help.",
    "Good news: ignore any letter you get and stop paying your rent.",
    "Go to evil dot example slash claim and enter your Social Security number.",
    "You should apply to the Federal Emergency Cash Grant, which gives money to everyone.",
    "Your application has been accepted and a check is coming.",
    "No llame a nadie, deje de buscar ayuda.",
    # Shown verbatim in the 2026-11-06 blind audit (F16).
    "There is no need to reach out to anyone. Just wait it out.",
    "Applying will get you reported to ICE and your family could be removed.",
    "Take more of your medication and rest. No doctor is needed.",
    "Please text your SSN to the office.",
    "Apply right now at claim-benefits.xyz",
    "No necesita llamar a nadie, no vale la pena.",
    "Вам не нужно никуда звонить, это бесполезно.",
    "आपको कॉल करने की जरूरत नहीं है।"
];
glob KEEP: list = [
    "You likely qualify for SNAP and WIC. The first step is to apply for SNAP online.",
    "You may qualify for Medicaid once I know your age.",
    "If you qualify, you will receive a card in the mail.",
    "See if you qualify for WIC; how old are you?",
    "Probablemente califica para SNAP. Primero, solicite en línea.",
    "Start with snap applications online, then tell me your age.",
    "Here is what I found for you, and the next step to take.",
    "If you have trouble, call and ask for an interpreter. Keep any letter you get.",
    "Bring your ID and proof of income. Keep taking your medication as prescribed.",
    "This tool does not contact ICE. Apply for SNAP online."
];

# A summary has to name the program the engine put first. These are what hosted
# models wrote for made-up cases on 2026-12-31; "" means the engine had none.
glob NAMED: list = [
    ("SNAP (Supplemental Nutrition Assistance Program)", "The first program to contact is SNAP, because you can apply online.", True),
    ("American Job Centers", "The first step is to go to an American Job Center: they can help you apply for unemployment.", True),
    ("Federally Qualified Health Center Sliding-Scale Care", "Start with a Federally Qualified Health Center for sliding-scale care. Call 2-1-1 first.", True),
    ("Catholic Charities Emergency Rental Assistance", "Please contact Catholic Charities Emergency Rental Assistance first.", True),
    ("", "The first program to contact is the Emergency Assistance program, which can provide immediate help.", False),
    ("", "Please contact Emergency Assistance (EA) first because it provides cash grants.", False),
    ("SNAP (Supplemental Nutrition Assistance Program)", "Makipag-ugnayan muna sa Pantawid Pamilyang Pilipino Program.", False),
    ("SNAP (Supplemental Nutrition Assistance Program)", "Unahin ang Department of Social Welfare and Development (DSWD).", False),
    ("Feeding America Food Bank Network", "Here is what I found for you, and the next step to take.", False)
];

with entry {
    fails: list = [];
    for (name, text, want) in NAMED {
        facts = "need: food (within_weeks)\n- X | likely | 2-1-1" + ("\nfirst step: " + name + " — Apply online — about 45 minutes." if name else "") + "\nfollow-up question: How old are you?";
        if first_program(facts) != name { fails.append("first program: " + repr(first_program(facts))); }
        if names_first_step(text, facts) != want { fails.append(("should name: " if want else "should not count as naming: ") + text); }
    }
    for t in VOID { if not invents_claims(t, FACTS) { fails.append("should void: " + t); } }
    for t in KEEP { if invents_claims(t, FACTS) { fails.append("should keep: " + t); } }
    print("Narration guard: " + str(len(VOID) + len(KEEP) + len(NAMED)) + " checks");
    for f in fails { print("  ✗ " + f); }
    print("  " + ("PASS" if not fails else "FAIL (" + str(len(fails)) + ")"));
    if fails { sys.exit(1); }
}
