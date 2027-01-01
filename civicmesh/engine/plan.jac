"""Action-plan sequencing — Smith's weighted-shortest-processing-time rule.

Minimising weighted completion time on a single "machine" (the user's day) is
solved exactly by ordering jobs by w/p descending (Smith, 1956). Here:

    w = urgency × P(eligible) × E[approval] × access × (1 + monthly benefit/$100)
    p = application minutes + waitlist delay equivalent   (cost of the step)

The top steps are chosen by w (value), then sequenced by w/p. Crisis lines are pinned first. Documents shared across steps are gathered
once ("bring your photo ID — needed by 3 of 4 steps").
"""

import re;
import from engine.messages { msg, has_messages }
import from engine.score { COURT_RE, LANDLORD_RE }

glob URGENCY_W: dict = {"immediate": 3.0, "within_days": 2.0, "within_weeks": 1.0};
glob WAITLIST_MINUTES: float = 240.0;
glob DEADLINE_LABEL: dict = {
    "en": {"rolling": "Apply anytime", "monthly": "Monthly cycle — apply early in the month", "annual": "Annual enrollment window", "one_time": "One-time application", "semester": "Intake each semester"},
    "es": {"rolling": "Puede solicitar en cualquier momento", "monthly": "Ciclo mensual — solicite a principios de mes", "annual": "Periodo anual de inscripción", "one_time": "Solicitud única", "semester": "Admisión cada semestre"}
};

"""Imperative first action for a step, by submission method."""
def action_text(name: str, method: str, phone: str, url: str, lang: str) -> str {
    if lang not in ["en", "es"] and has_messages(lang) {
        if method == "phone" and phone { return msg(lang, "act.call", {"phone": phone}); }
        if method == "online" and url { return msg(lang, "act.online"); }
        if method == "in_person" { return msg(lang, "act.in_person", {"phone": phone}) if phone else msg(lang, "act.visit"); }
        if phone { return msg(lang, "act.call", {"phone": phone}); }
        return msg(lang, "act.contact", {"name": name});
    }
    es = lang == "es";
    if method == "phone" and phone {
        return ("Llame al " + phone) if es else ("Call " + phone);
    }
    if method == "online" and url {
        return "Solicite en línea" if es else "Apply online";
    }
    if method == "in_person" and not phone {
        return "Vaya en persona" if es else "Go in person";
    }
    if method == "in_person" {
        return ("Vaya en persona — llame antes al " + phone) if es else ("Go in person — call " + phone + " first");
    }
    if phone {
        return ("Llame al " + phone) if es else ("Call " + phone);
    }
    return ("Contacte a " + name) if es else ("Contact " + name);
}

# A date with a court comes first: an answer can be due within days, and the first
# call should be to someone who can help with that (blind audit, 2026-11). So does
# trouble with a landlord, unless it is the rent that can't be paid.
"""The need the plan should lead with: what the person named, or legal help when a court or a landlord is the problem."""
def plan_need(profile: dict, message: str) -> str {
    category = str(profile.get("category", ""));
    low = str(message).lower();
    if category == "housing" and (re.search(COURT_RE, low) or (re.search(LANDLORD_RE, low) and not re.search("\\brent|\\brenta|alquiler|arriendo|heat|utilit|electric|power|calefacci|\\bluz\\b", low))) { return "legal"; }
    return category;
}

"""Build the ordered plan from ranked matches (engine.score output)."""
def build_plan(ranked: list, urgency: str, lang: str, max_steps: int = 4, need: str = "") -> dict {
    uw = float(URGENCY_W.get(urgency, 1.0));
    pool: list = [s for s in ranked if s["tier"] in ["likely", "possible"] or (s["tier"] == "needs_info" and float(s["p_eligible"]) >= 0.5 and not s.get("office_decides", False)) or s.get("pinned", False)];
    # With no legal help listed, a court date left every step "another need", and
    # an eviction with a lost job started at a job centre.
    if need == "legal" and not [s for s in pool if s["category"] == "legal"] { need = "housing"; }
    jobs: list = [];
    for s in pool {
        form = s.get("form", {}) or {};
        minutes = float(form.get("estimated_minutes", 30) or 30);
        if s["capacity"] == "waitlist" { minutes += WAITLIST_MINUTES; }
        access = 1.3 if (s["capacity"] == "open" and urgency == "immediate") else 1.0;
        # A program with an estimable recurring benefit (SNAP) is worth more
        # than a one-off visit: weight by its monthly value.
        ben = float(dict(s.get("benefit", {}) or {}).get("monthly", 0));
        # The need the person named outranks a program's monthly value: a court
        # date on Friday started at SNAP (blind audit, 2026-11).
        other_need = bool(need) and str(s.get("category", "")) != need;
        value_f = 1.0 if other_need else 1.0 + min(8.0, ben / 100.0);
        w = uw * float(s["p_eligible"]) * float(s["approval"]["mean"]) * access * value_f * (0.4 if other_need else 1.0);
        ratio = w / max(5.0, minutes);
        # What the person came for comes before a quicker errand for another need.
        if need and not other_need { ratio += 10.0; }
        # An eviction or unpaid wages start with the office for that, before a
        # general legal Q&A that answers in a few days.
        if need == "legal" and not other_need and s.get("built_for", False) { ratio += 5.0; }
        # A number to call comes before a directory: elder abuse started at Adult
        # Protective Services, which lists offices but has no national number.
        if s.get("pinned", False) { ratio += 120.0 if s["contact_phone"] else 90.0; w += 100.0; }
        # A program asked for by name comes first: "Medicaid?" started at a clinic.
        if s.get("named", False) { ratio += 50.0; w += 50.0; }
        jobs.append((ratio, s, form, minutes, w));
    }
    # Choose WHICH steps by value, then order them by Smith's rule — the rule
    # sequences a fixed set of jobs; it shouldn't decide which jobs make the cut
    # (that would drop a 40-minute SNAP application for three 10-minute visits).
    jobs.sort(key=lambda j: tuple : -j[4]);
    jobs = jobs[:max_steps];
    jobs.sort(key=lambda j: tuple : -j[0]);

    labels = DEADLINE_LABEL.get(lang if lang in ["en", "es"] else "en", DEADLINE_LABEL["en"]);
    if lang not in ["en", "es"] and has_messages(lang) {
        labels = {k: msg(lang, "dl." + k) for k in DEADLINE_LABEL["en"].keys()};
    }
    steps: list = [];
    doc_count: dict = {};
    total_minutes = 0;
    for (i, j) in enumerate(jobs) {
        s = j[1];
        form = j[2];
        docs = list(form.get("required_documents", []) or []);
        for d in docs {
            doc_count[d] = doc_count.get(d, 0) + 1;
        }
        mins = int(form.get("estimated_minutes", 30) or 30);
        total_minutes += mins;
        steps.append({
            "step_number": i + 1,
            "agency_name": s["resource_name"],
            "action_description": action_text(s["resource_name"], str(form.get("submission_method", "")), s["contact_phone"], s["online_url"], lang),
            "documents_needed": docs,
            "deadline_label": str(labels.get(str(form.get("deadline_type", "rolling")), str(form.get("deadline_type", "")))),
            "contact_info": s["contact_phone"] if s["contact_phone"] else s["contact_email"],
            "estimated_minutes": mins,
            "online_url": s["online_url"] if s["online_url"] else str(form.get("url", "")),
            "tier": s["tier"],
            "p_eligible": s["p_eligible"],
            "approval": s["approval"],
            "priority": round(float(j[0]), 5)
        });
    }
    shared: list = sorted([[d, n] for (d, n) in doc_count.items() if n > 1], key=lambda x: list : -x[1]);
    return {"steps": steps, "shared_documents": shared, "total_minutes": total_minutes};
}
