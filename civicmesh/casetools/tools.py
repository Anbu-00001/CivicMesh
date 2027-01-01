"""The functions: screen, explain, compare, find, and crisis help.

Each one calls the engine the app runs (engine/*.jac) and returns a typed
answer. Nothing here keeps state, writes, logs, opens a connection or asks a
model. The MCP server (cmmcp/server.py) and the app can call the same functions.
"""

from __future__ import annotations

import functools
import json
import os
import re
from typing import Any

from casetools.facts import FACT_FOR, Facts, Income, to_profile
from casetools.results import (AtIncome, Change, Check, Comparison, CrisisHelp, Explanation, Line, Match, NearMiss,
                               Option, ProgramInfo, ProgramList, Question, Safety, Screening, Step, VerdictAt)
from engine.compose import first_line, reply_language
from engine.i18n import language_info
from engine.leads import INTERPRETED, LEAD_ORDER, LEADS, lead_key, lead_lines
from engine.messages import msg, quick_options
from engine.need_words import NAMED_PROGRAMS
from engine.plan import build_plan, plan_need
from engine.policy import income_limit, policy_today, snap_estimate
from engine.score import TARGETS, TELLING_NAMES, TELLING_TARGETS, already_said, question_for, rank_resources, score_resource


class UnknownProgram(ValueError):
    """No program has that id. The message never repeats the id."""


class MissingFact(ValueError):
    """The question can't be answered without a fact; the message names it."""


def _data(name: str) -> Any:
    here = os.path.dirname(os.path.abspath(__file__))
    with open(os.path.join(here, "..", "data", name), encoding="utf-8") as f:
        return json.load(f)


@functools.lru_cache(maxsize=1)
def catalog() -> list[dict[str, Any]]:
    """Every program as the engine reads it: {"resource", "rule", "form"}."""
    rows = []
    for r in _data("resources.json")["resources"]:
        resource = {k: v for k, v in r.items() if k not in ("eligibility", "form")}
        rows.append({"resource": resource, "rule": r["eligibility"], "form": r["form"]})
    return rows


@functools.lru_cache(maxsize=1)
def _by_id() -> dict[str, dict[str, Any]]:
    return {_id(i["rule"]["rule_id"]): i for i in catalog()}


@functools.lru_cache(maxsize=1)
def _id_of_name() -> dict[str, str]:
    return {str(i["resource"]["agency_name"]): _id(i["rule"]["rule_id"]) for i in catalog()}


@functools.lru_cache(maxsize=1)
def _sensitive() -> frozenset[str]:
    """Programs whose name alone says something private, by the engine's own test."""
    return frozenset(pid for pid, i in _by_id().items()
                     if set(i["rule"].get("targets") or []) & set(TELLING_TARGETS) or re.search(TELLING_NAMES, i["resource"]["agency_name"].lower()))


def _id(rule_id: str) -> str:
    return str(rule_id).removesuffix("-rule")


# What each answer to a question means as facts, in the order of
# engine/messages.jac's quick_options. Written out because two of the questions
# are asked in the negative: "no" to "a safe place to sleep tonight?" is homeless.
OPTION_FACTS: dict[str, list[dict[str, Any]]] = {
    "need": [{"needs": ["food"]}, {"needs": ["housing"]}, {"needs": ["healthcare"]}, {"needs": ["legal"]}, {"needs": ["money"], "topics": ["child_care"]}],
    "safety": [{"danger_signs": [s]} for s in ("in_danger_now", "hurt_or_threatened_at_home", "suicidal_thoughts", "child_being_hurt", "none")],
    "income": [{"income": {"amount": a, "per": "month"}} for a in (800, 1500, 2500, 3500, 0)],
    "household": [{"household_size": n} for n in (1, 2, 3, 4, 5)],
    "citizenship": [{"immigration_status": "us_citizen"}, {"immigration_status": "green_card"}, {"immigration_status": "refugee_asylee_or_parolee"},
                    {"immigration_status": "other_or_none"}, {"declined": ["citizenship"]}],
    "homeless": [{"homeless": False}, {"homeless": True}],
    "veteran": [{"veteran": True}, {"veteran": False}],
    "disability": [{"disabled": True}, {"disabled": False}],
    "dv": [{"danger_signs": ["none"]}, {"danger_signs": ["hurt_or_threatened_at_home"]}],
    "young_child": [{"pregnant_or_child_under_5": True}, {"pregnant_or_child_under_5": False}],
    "children": [{"children": True}, {"children": False}],
    "eviction": [{"rent_trouble": "eviction_notice"}, {"rent_trouble": "none"}],
}


def question(key: str, lang: str = "en") -> Question | None:
    """A question as the app asks it, with what each answer means as facts."""
    if not key:
        return None
    options = [Option(label=o[0], sets=s) for o, s in zip(quick_options(key, lang), OPTION_FACTS.get(key, []))]
    return Question(key=key, text=question_for(key, lang), fact=FACT_FOR[key], options=options)


def _safety(flags: list[str], pinned: list[dict[str, Any]], lang: str, ask: bool = False) -> Safety:
    """What to say first. The same lines, in the same order, as the app's own answer."""
    key = lead_key(flags, "") if set(flags) & set(LEAD_ORDER) else "self_harm" if "self_harm_concern" in flags else "dv" if "dv_concern" in flags else ""
    first = first_line(pinned)
    say, english = "", ""
    if key:
        say, english = lead_lines(key, lang)
    elif first:
        say, english = (re.sub(r"\*\*", "", msg(x, "r.safety", {"name": first["resource_name"], "phone": first["contact_phone"]})) for x in (lang, "en"))
    elif pinned:
        say, english = (re.sub(r"\*\*", "", msg(x, "r.crisis_net")) for x in (lang, "en"))
    lines = [Line(name="911", phone="911", what=msg(lang, "esc.emergency"))] if "emergency" in flags else []
    # A number to call comes before a directory, and a line the words above don't
    # name says what it is for.
    for s in sorted(pinned, key=lambda s: not s["contact_phone"]):
        named = bool(s["contact_phone"]) and s["contact_phone"] in say
        lines.append(Line(name=s["resource_name"], phone=s["contact_phone"], url="" if s["contact_phone"] else s["online_url"], what="" if named else s["description"].split(". ")[0].rstrip(".")))
    return Safety(danger=bool(key or pinned), say_first=say, say_first_english="" if lang == "en" else english, lines=lines,
                  ask_first=question("safety", lang) if ask and not key and not pinned else None, always=_plain(msg(lang, "r.crisis_net")))


def _plain(text: str) -> str:
    return text.replace("**", "")


# Who the app shows its note on benefits and immigration cases to
# (components/ChatPane.impl.jac; tests/check_casetools.py compares the two).
CASE_STATUSES = ("eligible_immigrant", "humanitarian", "non_citizen", "cuban_haitian_entrant", "cofa")


def _immigration_case(profile: dict[str, Any], lang: str, safety: Safety) -> str:
    """The app's note on how benefits can weigh on a green card case."""
    asked = "public_charge_q" in profile.get("flags", []) or profile.get("citizenship") in CASE_STATUSES
    if not asked or safety.danger:
        return ""
    return f'{msg(lang, "ui.charge_body")} {msg(lang, "ui.charge_link")}: https://www.immigrationadvocates.org/nonprofit/legaldirectory/'


def _assumed(profile: dict[str, Any], cards: list[dict[str, Any]]) -> str:
    """A limit for "a household of 1" misleads a parent until the size is known, so say it is a stand-in."""
    if profile.get("household_size") or not [c for s in cards for c in s["criteria"] if re.search("per extra person|for a couple", str(c["detail"]))]:
        return ""
    return "Household size isn't known, so income limits are shown for one person, with the amount to add for each other person."


def _checks(criteria: list[dict[str, Any]], full: bool) -> list[Check]:
    """The rules that say something about this person. `full` adds living in the
    right place, notes and sources."""
    out = []
    for c in criteria:
        if c["status"] == "met" and (c["key"] == "residency" and not full or c["key"] == "situation" and str(c["detail"]).startswith("General program")):
            continue
        out.append(Check(rule=c["label"], status=c["status"], detail=c["detail"], note=str(c.get("note") or "") if full else "", source=str(c.get("source") or "") if full else ""))
    return out


def _match(s: dict[str, Any]) -> Match:
    pid = _id_of_name()[s["resource_name"]]
    return Match(program_id=pid, name=s["resource_name"], need=s["category"], verdict=None if s.get("pinned") else s["tier"], crisis_line=bool(s.get("pinned")),
                 sensitive_name=bool(s.get("pinned")) or pid in _sensitive(), waitlist=s["capacity"] == "waitlist", phone=s["contact_phone"], url=s["online_url"],
                 checks=_checks(s["criteria"], False), change=s["counterfactual"], estimate=str(dict(s.get("benefit") or {}).get("label", "")))


def _rules_language(lang: str) -> str:
    return lang if lang in ("en", "es") else "en"


def screen(facts: Facts, limit: int = 6) -> Screening:
    """Check the programs for these needs: what fits, why, and what to do first."""
    profile, text = to_profile(facts)
    return screen_case(profile, text, ask_safety="not_sure" in facts.danger_signs, limit=limit)


def screen_case(profile: dict[str, Any], text: str = "", items: list[dict[str, Any]] | None = None, ask_safety: bool = False, limit: int = 6) -> Screening:
    """`screen` for a case the app already holds: an engine profile and its text."""
    lang = reply_language(str(profile.get("language") or "en"))
    guessed = bool(profile.get("defaulted_category"))
    ranking = rank_resources(items or catalog(), profile, text, limit, _rules_language(lang))
    ranked = [s for s in ranking["ranked"] if s["pinned"] or not guessed]
    pinned = [s for s in ranked if s["pinned"]]
    flags = list(profile.get("flags", []))
    plan = build_plan(ranked, str(profile.get("urgency", "within_weeks")), lang, 4, plan_need(profile, text))
    steps = []
    for p in plan["steps"]:
        pid = _id_of_name()[p["agency_name"]]
        steps.append(Step(number=p["step_number"], program_id=pid, name=p["agency_name"], sensitive_name=pid in _sensitive() or p["agency_name"] in [s["resource_name"] for s in pinned],
                          action=p["action_description"], url=p["online_url"], phone=p["contact_info"] if "@" not in p["contact_info"] else "", bring=p["documents_needed"], minutes=p["estimated_minutes"], timing=p["deadline_label"]))
    safety = _safety(flags, pinned, lang, ask_safety or bool(profile.get("safety_check")))
    credible = ranking["tiers"]["likely"] + ranking["tiers"]["possible"]
    shown = {s["resource_name"] for s in ranked}
    return Screening(
        safety=safety, rules_as_of=policy_today(), assumed=_assumed(profile, ranked), immigration_case=_immigration_case(profile, lang, safety),
        programs=[_match(s) for s in ranked], first_steps=steps,
        next_question=None if safety.ask_first else question("need" if guessed else str(ranking["ask"]["key"]), lang),
        near_misses=[NearMiss(program_id=m.program_id, name=m.name, sensitive_name=m.sensitive_name, change=m.change)
                     for m in (_match(s) for s in ranking["near_misses"] if s["resource_name"] not in shown and not guessed)],
        programs_checked=ranking["all_count"], more_that_fit=max(0, credible - len([s for s in ranked if s["tier"] in ("likely", "possible")])),
        nothing_fits=lead_lines(lead_key([], str(profile.get("category", ""))), lang)[0] if credible == 0 and not guessed and not safety.danger else "")


def _info(pid: str, item: dict[str, Any]) -> ProgramInfo:
    r, rule, form = item["resource"], item["rule"], item["form"]
    seen = _checked().get(rule["rule_id"], {})
    manual = seen.get("contact_manual") or {}
    contact = max([d for d in (seen.get("contact_checked") if seen.get("contact_result") == "confirmed" else "", manual.get("checked")) if d], default="")
    rules = seen.get("rules") or {}
    # Five programs were compared with another rules engine by a script of ours.
    source = re.sub(r"^tools/.*", "PolicyEngine US, an independent rules engine", rules.get("source") or "")
    return ProgramInfo(program_id=pid, name=r["agency_name"], need=r["category"], sensitive_name=pid in _sensitive(), about=r["description"], who=rule.get("criteria_summary") or "",
                       exceptions=rule.get("exceptions") or "", phone=r.get("contact_phone") or "", url=r.get("online_url") or "", form=form.get("form_name") or "", form_url=form.get("url") or "",
                       how=str(form.get("submission_method") or "").replace("_", " "), bring=form.get("required_documents") or [], minutes=int(form.get("estimated_minutes") or 0),
                       waitlist=r.get("capacity") == "waitlist", contact_checked=contact, rules_checked=rules.get("checked") or "", rules_source=source)


@functools.lru_cache(maxsize=1)
def _checked() -> dict[str, Any]:
    return _data("verification.json")["programs"]


def _quiet_safety(lang: str = "en") -> Safety:
    return Safety(danger=False, always=_plain(msg(reply_language(lang), "r.crisis_net")))


def find_programs(search: str = "", need: str = "", limit: int = 8, language: str = "en") -> ProgramList:
    """Programs by name or need. No facts about a person are involved."""
    words = re.findall(r"[a-z0-9]+", str(search).lower())[:8]
    named = [_id(rid) for rid, rx in NAMED_PROGRAMS.items() if words and re.search(rx, str(search).lower())]
    scored = []
    for n, (pid, item) in enumerate(_by_id().items()):
        r = item["resource"]
        if need and r["category"] != need:
            continue
        name = re.findall(r"[a-z0-9]+", r["agency_name"].lower())
        rest = re.findall(r"[a-z0-9]+", (r["description"] + " " + str(item["rule"].get("criteria_summary") or "")).lower())
        points = 100 if pid in named or str(search).strip().lower() == pid else sum(5 if w in name or w in pid.split("-") else 1 if w in rest else 0 for w in words if len(w) > 2)
        if points or not words:
            scored.append((-points, n, _info(pid, item)))
    scored.sort(key=lambda x: x[:2])
    return ProgramList(safety=_quiet_safety(language), rules_as_of=policy_today(), programs=[x[2] for x in scored[:max(1, min(limit, 76))]], total=len(scored))


def explain(program_id: str, facts: Facts | None = None) -> Explanation:
    """One program: its rules, and with facts, how each rule comes out and what would change it."""
    pid = _id(str(program_id).strip().lower())
    item = _by_id().get(pid)
    if not item:
        raise UnknownProgram("no program has that id; find_programs lists the ids")
    if facts is None:
        return Explanation(safety=_quiet_safety(), rules_as_of=policy_today(), program=_info(pid, item))
    profile, text = to_profile(facts)
    lang = reply_language(facts.language)
    s = score_resource(item["resource"], item["rule"], profile, text, _rules_language(lang))
    missing = [a for a in s["asks"] if a not in profile["answered"] and not already_said(a, profile)]
    if s["tier"] == "unlikely":
        # "Only for people facing eviction" decides it, so ask about that first.
        deciding = [TARGETS[t][1] for t in item["rule"].get("targets") or []]
        missing.sort(key=lambda a: a not in deciding)
    benefit = dict(s.get("benefit") or {})
    safety = screen_case(profile, text, ask_safety="not_sure" in facts.danger_signs).safety
    return Explanation(safety=safety, rules_as_of=policy_today(), assumed=_assumed(profile, [s]), immigration_case=_immigration_case(profile, lang, safety), program=_info(pid, item), verdict=s["tier"], checks=_checks(s["criteria"], True), change=s["counterfactual"],
                       estimate=str(benefit.get("label", "")), estimate_basis=" ".join(x for x in (str(benefit.get("basis", "")), f"Source: {benefit['source']}." if benefit.get("source") else "") if x),
                       next_question=question(missing[0], lang) if missing and not safety.danger and not safety.ask_first else None)


def compare_incomes(facts: Facts, incomes: list[Income]) -> Comparison:
    """The same household at several incomes: which verdicts change, and the SNAP estimate."""
    if facts.household_size is None:
        raise MissingFact("household_size is needed: every income limit depends on it")
    if not 2 <= len(incomes) <= 5:
        raise ValueError("give two to five incomes")
    runs = [to_profile(facts.model_copy(update={"income": i})) for i in incomes]
    changes, unchanged, snap = [], 0, [None] * len(incomes)
    for pid, item in _by_id().items():
        rid, flat = item["rule"]["rule_id"], int(item["rule"].get("income_limit_annual") or 0)
        limits = [income_limit(rid, p, flat) for p, _ in runs]
        if not any(x.get("limit") or x.get("far_over") for x in limits):
            continue
        cards = [score_resource(item["resource"], item["rule"], p, t, "en") for p, t in runs]
        if any(c["off_topic"] for c in cards):
            continue
        verdicts = [c["tier"] for c in cards]
        if pid == "snap":
            snap = [int(snap_estimate(p).get("monthly", 0)) if v != "unlikely" else None for (p, _), v in zip(runs, verdicts)]
        if len(set(verdicts)) == 1:
            unchanged += 1
            continue
        top = max(range(len(incomes)), key=lambda i: incomes[i].yearly)
        line = next((c for c in cards[top]["criteria"] if c["key"] == "income"), {})
        numbers = {int(x["limit"]) for x in limits if x.get("limit")}
        changes.append(Change(program_id=pid, name=item["resource"]["agency_name"], sensitive_name=pid in _sensitive(), verdicts=[VerdictAt(yearly=i.yearly, verdict=v) for i, v in zip(incomes, verdicts)],
                              yearly_limit=numbers.pop() if len(numbers) == 1 else None, rule="; ".join(str(line[k]) for k in ("detail", "note") if line.get(k))))
    profile, text = runs[0]
    safety = screen_case(profile, text, ask_safety="not_sure" in facts.danger_signs).safety
    return Comparison(safety=safety, rules_as_of=policy_today(), immigration_case=_immigration_case(profile, reply_language(facts.language), safety),
                      incomes=[AtIncome(amount=i.amount, per=i.per, yearly=i.yearly, snap_monthly=m) for i, m in zip(incomes, snap)], changes=changes, programs_unchanged=unchanged)


def crisis_help(danger_signs: list[str], language: str = "en", age: int | None = None, native_american: bool = False, lgbtq: bool = False) -> CrisisHelp:
    """Who to call, for the danger described. With nothing named, every national line."""
    danger_signs = [s for s in danger_signs if s != "none"] or ["none"]
    facts = Facts(needs=["healthcare"], danger_signs=danger_signs, age=age, language=language,
                  topics=["native_american"] if native_american else [], circumstances=["lgbtq"] if lgbtq else [])
    profile, text = to_profile(facts)
    lang = reply_language(language)
    safety = screen_case(profile, text, ask_safety="not_sure" in danger_signs).safety
    if not safety.danger:
        safety = safety.model_copy(update={"lines": [Line(name=LEADS[k][0], phone=LEADS[k][1], what=msg(lang, "esc." + k)) for k in LEAD_ORDER]})
    crisis = {"self_harm", "self_harm_concern"} & set(profile["flags"])
    key = lead_key(profile["flags"], "") if set(profile["flags"]) & set(LEAD_ORDER) else ""
    return CrisisHelp(safety=safety, rules_as_of=policy_today(), more=msg(lang, "r.more_lines") if crisis else "",
                      interpreters=msg(lang, "esc.interp", {"language": str(language_info(lang)["name"])}) if lang != "en" and (key in INTERPRETED or crisis) else "")
