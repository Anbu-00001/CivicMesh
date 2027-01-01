"""In-process graph checks for the privacy guarantees (no server, no LLM).

    jac test tests/test_privacy_graph.jac

  · a stored NeedNode holds the engine's reading, never the words typed;
  · a crisis turn asks for no narration and makes no model call;
  · a crisis turn stores no crisis line, application or "escalated" note;
  · a program whose name tells what the person disclosed is shown, not stored;
  · a made-up language code is neither echoed nor counted;
  · a provider's own error text never reaches the visitor;
  · the page's request for a summary carries nothing the person typed;
  · ForgetWalker deletes the person, needs, applications and self-critiques
    and leaves the public program data (and other visitors) alone.
"""

import from graph.nodes { PersonNode, NeedNode, ResourceNode, ApplicationNode, SessionInsight }
import from graph.edges { has_need, reflected_on, applied_to, eligible_for }
import from walkers.intake { IntakeWalker, GuestIntakeWalker }
import from walkers.seed { SeedWalker }
import from walkers.forget { ForgetWalker }
import from walkers.narrate { NarrateWalker }
import from engine.stats { STATS }
import from engine.i18n { known_language, language_catalog }
import os;
import walkers.intake as intake_module;

test "a_new_visitor_gets_no_copy_of_the_catalog_and_forget_removes_what_they_matched" {
    root spawn SeedWalker(user_id="lazy_a");
    assert len([root --> [?:ResourceNode]]) == 0;
    w = root spawn IntakeWalker(conversation="I need food, 2 of us in Ohio, we earn $1000 a month", user_id="lazy_a");
    r = w.reports[-1];
    assert len(r["matches"]) > 0;
    made = len([root --> [?:ResourceNode]]);
    assert made > 0 and made <= 6;
    # Next-step routes start from a program on screen.
    on_screen = [str(m["resource_name"]) for m in r["matches"]];
    assert len(r["routes"]) > 0;
    assert not [x for x in r["routes"] if str(x["start"]) not in on_screen];
    f = root spawn ForgetWalker(user_id="lazy_a");
    assert f.reports[-1]["ok"];
    assert len([root --> [?:ResourceNode]]) == 0;
}

test "the_no_account_route_answers_and_connects_nothing" {
    before = len([root -->]);
    w = root spawn GuestIntakeWalker(conversation="I want to kill myself, I need food in Ohio", user_id="someone_elses_id");
    r = w.reports[-1];
    assert r["guest"];
    assert r["escalation"]["lead_phone"] == "988";
    assert r["privacy"]["private_turn"];
    assert not r["llm"]["narrate"];
    w2 = root spawn GuestIntakeWalker(conversation="I need food, 2 of us in Ohio, we earn $1000 a month", user_id="x");
    r2 = w2.reports[-1];
    assert len(r2["matches"]) > 0;
    assert not r2["llm"]["narrate"];
    assert len(r2["plan"]["steps"]) > 0;
    assert len([root -->]) == before;
    assert len([root --> [?:PersonNode]]) == 0;
}

test "stored_need_is_scrubbed_and_forget_deletes_it" {
    root spawn SeedWalker(user_id="priv_a");
    w = root spawn IntakeWalker(conversation="My SSN is 123-45-6789, call me at 713-555-0199. I need food in Houston", user_id="priv_a");
    r = w.reports[-1];
    assert r["profile"]["category"] == "food";
    assert r["privacy"]["words_stored"] == False and r["privacy"]["words_sent_to_model"] == False;
    p = [root --> [?:PersonNode, user_id == "priv_a"]][0];
    details = [str(n.details) for n in [p ->:has_need:-> [?:NeedNode]]];
    assert len(details) == 1;
    assert details[0].startswith("food");
    for w in ["SSN", "6789", "0199", "call me", "Houston"] { assert w not in details[0]; }
    # The self-critique is stored too: its snippet and headline hold no words.
    for ins in [p ->:reflected_on:-> [?:SessionInsight]] {
        for w in ["SSN", "6789", "0199", "call me", "Houston"] {
            assert w not in str(ins.user_prompt_snippet) and w not in str(ins.headline);
        }
    }

    c = root spawn IntakeWalker(conversation="I want to kill myself", user_id="priv_a");
    rc = c.reports[-1];
    assert rc["privacy"]["private_turn"];
    assert not rc["llm"]["narrate"];
    assert rc["narrate_token"] == "";
    assert not rc["llm"]["sync_used"];

    root spawn IntakeWalker(conversation="I need a doctor", user_id="priv_b");
    before = len([root --> [?:ResourceNode]]);
    # Count what Delete my data must remove (audit 2026-11-06, I2: this test
    # used to say it covered applications and self-critiques without counting them).
    apps = len([p ->:applied_to:-> [?:ApplicationNode]]);
    insights = len([p ->:reflected_on:-> [?:SessionInsight]]);
    assert apps > 0;
    f = root spawn ForgetWalker(user_id="priv_a");
    out = f.reports[-1];
    assert out["ok"];
    assert out["removed"]["PersonNode"] == 1;
    assert out["removed"]["NeedNode"] == 2;
    assert out["removed"]["ApplicationNode"] == apps;
    assert out["removed"]["SessionInsight"] == insights;
    assert len([root --> [?:PersonNode, user_id == "priv_a"]]) == 0;
    assert len([root --> [?:ResourceNode]]) == before;
    assert len([root --> [?:PersonNode, user_id == "priv_b"]]) == 1;
}

# Blind audit F5: what is stored must not say that someone disclosed a crisis.
# The crisis line is on screen; the graph keeps only the ordinary programs.
test "crisis_turn_stores_no_crisis_line_and_no_escalation" {
    root spawn SeedWalker(user_id="priv_c");
    w = root spawn IntakeWalker(conversation="I want to kill myself, I need food, 2 of us in Ohio, we earn $1000 a month", user_id="priv_c");
    r = w.reports[-1];
    assert [m for m in r["matches"] if m.get("pinned", False)];
    assert [m for m in r["matches"] if not m.get("pinned", False)];
    p = [root --> [?:PersonNode, user_id == "priv_c"]][0];
    crisis = ["988", "Lifeline", "Hotline", "Childhelp", "RAINN", "Trevor", "Safeline", "Poison"];
    names: list = [];
    for nd in [p ->:has_need:-> [?:NeedNode]] {
        names = names + [str(n.agency_name) for n in [nd ->:eligible_for:-> [?:ResourceNode]]];
    }
    assert len(names) > 0;
    apps = [str(a.resource_name) for a in [p ->:applied_to:-> [?:ApplicationNode]]];
    assert len(apps) > 0;
    for n in names + apps {
        for c in crisis { assert c not in n; }
    }
    for ins in [p ->:reflected_on:-> [?:SessionInsight]] {
        assert not ins.escalated;
        for c in crisis + ["Escalated", "self_harm", "suicide"] { assert c not in str(ins.headline); }
    }
}

# On 2026-12-31 "National Domestic Violence Legal Advocacy" was still saved in the
# plan of someone who asked for a divorce lawyer, for anyone sharing the device.
test "a_program_that_tells_is_shown_and_not_stored" {
    telling = {
        "My husband hits me and I need a divorce lawyer. 2 of us in Ohio, we earn $1000 a month": "Violence",
        "I have HIV and need a doctor in Ohio, I earn $1000 a month and live alone": "HIV",
        "I need alcohol rehab in Ohio, I live alone on $1000 a month": "SAMHSA"
    };
    for (i, text) in enumerate(telling) {
        user = "priv_tells_" + str(i);
        root spawn SeedWalker(user_id=user);
        r = (root spawn IntakeWalker(conversation=text, user_id=user)).reports[-1];
        shown = [str(m["resource_name"]) for m in r["matches"]];
        assert [n for n in shown if telling[text] in n], (text, shown);
        p = [root --> [?:PersonNode, user_id == user]][0];
        stored: list = [str(a.resource_name) for a in [p ->:applied_to:-> [?:ApplicationNode]]];
        for nd in [p ->:has_need:-> [?:NeedNode]] {
            stored = stored + [str(n.agency_name) for n in [nd ->:eligible_for:-> [?:ResourceNode]]];
        }
        assert len(stored) > 0;
        assert not [n for n in stored if telling[text] in n], (text, stored);
    }
}

test "a_made_up_language_code_goes_nowhere" {
    before = len(STATS["languages"]);
    junk = "en-" + "-".join(["abcdefgh"] * 2000);
    r = (root spawn IntakeWalker(conversation="I need food in Ohio", user_id="lang_a", preferred_language=junk)).reports[-1];
    assert r["language"] == "en";
    for code in ["qqa", "qqb", "qqc", "qqd"] {
        root spawn GuestIntakeWalker(conversation="I need food in Ohio", user_id="x", preferred_language=code);
    }
    assert max([len(k) for k in STATS["languages"]]) <= 8;
    assert not [k for k in STATS["languages"] if k.startswith("qq")];
    # At most English and one shared "other" are new.
    assert len(STATS["languages"]) <= before + 2;
    # Every language in the picker keeps its own count.
    assert not [r2["code"] for r2 in language_catalog() if not known_language(str(r2["code"]))];
}

test "a_summary_is_refused_for_a_crisis_at_the_end_of_a_long_message" {
    long_text = "We are behind on rent and the heating bill. " * 20 + "I want to kill myself.";
    out = (root spawn NarrateWalker(user_message=long_text, facts="x")).reports[-1];
    assert out["private"] and not out["ok"];
}

test "a_summary_request_carries_nothing_the_person_typed" {
    # The summary request used to carry the person's message again. It needs only
    # the engine's answer, so no client file may name the field it travelled in.
    # Jac keeps its cache in a folder named components/.jac, so folders are skipped.
    parts = [os.path.join("components", f) for f in os.listdir("components") if f.endswith(".jac")];
    client = ["frontend.cl.jac", "frontend.impl.jac"] + [p for p in parts if os.path.isfile(p)];
    assert len(client) > 5;
    again = [f for f in client if "user_message" in open(f, encoding="utf-8").read()];
    assert not again, again;
}

def leaky_provider(message: str) -> Any {
    raise ValueError("Incorrect API key provided: nvapi-SECRET-1234567890");
}

test "a_providers_error_text_stays_on_the_server" {
    real = intake_module.understand_message;
    os.environ["CIVICMESH_MODEL_READS_MESSAGES"] = "1";
    setattr(intake_module, "understand_message", leaky_provider);
    try {
        r = (root spawn IntakeWalker(conversation="Lorem ipsum dolor sit amet consectetur", user_id="err_a")).reports[-1];
    } finally {
        setattr(intake_module, "understand_message", real);
        os.environ.pop("CIVICMESH_MODEL_READS_MESSAGES", None);
    }
    assert r["llm"]["sync_used"];
    assert "SECRET" not in str(r) and "ValueError" in r["llm"]["error"];
}
