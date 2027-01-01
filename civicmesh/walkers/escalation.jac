"""EscalationWalker — deterministic crisis routing.

Fires when nothing credible matched, when the message shows self-harm or
domestic-violence risk, or when MemoryWalker sees every application denied.
The lead line is chosen in code (a self-harm message must get 988 first,
every time), crisis resources come from the live graph, and there is no LLM
on this path — a crisis reply can't wait on, or be improvised by, a model.
"""

import from graph.nodes { PersonNode, ResourceNode }
import from llm.stubs { EscalationContext }
import from engine.compose { span_begin, span_end }
import from engine.leads { LEADS, LEAD_ORDER, lead_key, lead_lines }
import from graph.catalog { shared_resources }

walker EscalationWalker {
    has category: str = "";
    has flags: list = [];
    has language: str = "en";
    has ranked: list = [];
    # Kept for MemoryWalker's all-denied path.
    has context: EscalationContext = EscalationContext();
    has trace: dict = {};
    has parent_span: str = "";
    has summary: dict = {};

    can escalate with PersonNode entry {
        sp = span_begin(self.trace, "EscalationWalker crisis_route", "INTERNAL", self.parent_span, {"gen_ai.agent.name": "EscalationWalker"}) if self.trace else {};
        cat = self.category if self.category else str(self.context.profile.category);
        flags = list(self.flags);
        key = lead_key(flags, cat);
        lead = LEADS[key];
        (lead_line, lead_line_en) = lead_lines(key, self.language);

        crisis: list = [];
        # A danger gets only the lines pinned for it: the DV box listed
        # HUD-VASH (veterans only) for a non-veteran (outside judge, 2026-10-28).
        pinned_names = [str(s["resource_name"]) for s in list(self.ranked) if s.get("pinned", False)];
        for r in shared_resources() {
            if str(r.capacity) == "closed" { continue; }
            name = str(r.agency_name);
            low = name.lower();
            if key in LEAD_ORDER {
                relevant = name in pinned_names;
            } else {
                relevant = ("hotline" in low or "lifeline" in low or "helpline" in low) or (str(r.category) == cat and str(r.capacity) == "open");
            }
            if relevant {
                crisis.append({"name": name, "phone": str(r.contact_phone), "category": str(r.category)});
            }
        }
        crisis.sort(key=lambda c: dict : (0 if ("hotline" in c["name"].lower() or "lifeline" in c["name"].lower()) else 1, c["name"]));
        near = [s["resource_name"] + ": " + str(s["counterfactual"]) for s in list(self.ranked) if s.get("counterfactual")][:3];

        payload = {
            "type": "escalation_complete",
            "trigger": str(self.context.trigger_reason) if self.context.trigger_reason else ("risk_flag" if key in LEAD_ORDER else "no_credible_match"),
            "is_emergency": key in LEAD_ORDER or "homeless" in flags,
            "danger": key in LEAD_ORDER,
            "lead_phone": str(lead[1]) if key in LEAD_ORDER else ("988" if "self_harm_concern" in flags else ("1-800-799-7233" if "dv_concern" in flags else "")),
            "lead_line": lead_line,
            "lead_line_en": lead_line_en,
            "personalized_message": lead_line,
            "crisis_resources": [c["name"] + ": " + c["phone"] for c in crisis[:5]],
            "appeal_options": near,
            "language": self.language
        };
        if sp { span_end(self.trace, sp, {"civicmesh.lead": lead[0]}); }
        self.summary = payload;
    }
}

sem EscalationWalker is "Deterministic crisis routing: picks the right 24/7 line in code (988 for self-harm, DV hotline, 211 by category) and lists open crisis resources from the graph.";
