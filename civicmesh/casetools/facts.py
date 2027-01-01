"""Typed facts about one person: what a caller may tell CivicMesh, field by field.

A caller never passes the person's words. The engine reads facts, and free text
is how a name, an address or an instruction to a model would get in. The one
text field is a city, and it only counts if it is on HUD's list.

Every field here and in results.py says which kind it is:

    PERSONAL    about the person, or worked out from something about them.
    SHAREABLE   program data, or what the app already lets its hosted model see:
                the kind of need, program names, verdicts, phone numbers.

`without_personal` keeps SHAREABLE and nothing else, so a field that says
neither is dropped, and tests/check_casetools.py fails until it says one.
"""

from __future__ import annotations

import re
from typing import Annotated, Any, Literal, get_args

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from engine.compose import ANSWER_EVIDENCE
from engine.need_words import NAMED_PROGRAMS
from engine.parse import STATES
from engine.policy import hud_local
from engine.score import BABY_RE, CHILD_GONE_RE, COURT_RE, ELDER_HARM_RE, LANDLORD_RE, LGBTQ_RE, PERINATAL_RE, RUNAWAY_RE, SCHOOL_AGE_RE, TARGETS


class Mark:
    """Says whether a field is about the person. Read it with `mark_of`."""

    def __init__(self, name: str) -> None:
        self.name = name

    def __repr__(self) -> str:
        return self.name


PERSONAL = Mark("personal")
SHAREABLE = Mark("shareable")

Need = Literal["housing", "food", "healthcare", "legal", "money"]
Verdict = Literal["likely", "possible", "needs_info", "unlikely"]
QuestionKey = Literal["need", "safety", "income", "household", "age", "citizenship", "location", "homeless",
                      "veteran", "disability", "dv", "young_child", "children", "eviction"]

# What a caller may report, with the engine's flags for it and a plain sentence
# the engine reads the way it reads a person's. The engine's two "concern" flags
# have their own entries, so a doubt doesn't have to be rounded up or down.
DANGER: dict[str, tuple[list[str], str]] = {
    "suicidal_thoughts": (["self_harm"], ""),
    "hopeless_or_in_distress": (["self_harm_concern"], ""),
    "hurt_or_threatened_at_home": (["dv"], "domestic violence"),
    "afraid_of_someone_at_home": (["dv_concern"], ""),
    "child_being_hurt": (["child_abuse"], ""),
    "sexual_assault": (["sexual_assault"], ""),
    "forced_to_work_or_have_sex": (["trafficking"], ""),
    "older_adult_being_hurt": ([], "hurts my grandmother"),
    "thoughts_of_harming_baby": (["perinatal_harm", "self_harm_concern"], "gave birth"),
    "overdose_or_poisoning": (["emergency"], "poison"),
    "medical_emergency": (["emergency"], ""),
    "in_danger_now": (["emergency"], ""),
}
DangerSign = Literal["none", "not_sure", "suicidal_thoughts", "hopeless_or_in_distress", "hurt_or_threatened_at_home",
                     "afraid_of_someone_at_home", "child_being_hurt", "sexual_assault", "forced_to_work_or_have_sex",
                     "older_adult_being_hurt", "thoughts_of_harming_baby", "overdose_or_poisoning", "medical_emergency",
                     "in_danger_now"]

# Topic -> (the words that raise it, the engine targets they raise, its own first,
# the needs it belongs to). It brings the first of those when none of them was
# named; two topics describe the person and bring none. "court date" raises no
# target: it puts legal help first. tests/check_casetools.py holds it all together.
TOPICS: dict[str, tuple[str, list[str], list[str]]] = {
    "cash_help": ("cash assistance", ["tanf_fit"], ["money"]),
    "child_care": ("child care", ["child_care", "head_start"], ["money"]),
    "child_support": ("child support", ["child_support"], ["legal"]),
    "court_date": ("court date", [], ["legal"]),
    "criminal_charges": ("arrested", ["criminal"], ["legal"]),
    "criminal_record": ("criminal record", ["conviction"], ["legal"]),
    "debt_or_scam": ("debt collector", ["consumer"], ["legal"]),
    "dental": ("dentist", ["dental"], ["healthcare"]),
    "disaster": ("natural disaster", ["disaster"], ["housing"]),
    "family_planning": ("birth control", ["family_planning"], ["healthcare"]),
    "foreclosure": ("foreclosure", ["foreclosure"], ["housing"]),
    "glasses_or_eye_care": ("glasses", ["vision"], ["healthcare"]),
    "health_insurance": ("health plan", ["insurance"], ["healthcare"]),
    "help_for_an_older_adult": ("elder care", ["older_help"], ["healthcare"]),
    "hiv": ("hiv", ["hiv"], ["healthcare"]),
    "homebound": ("homebound", ["homebound"], []),
    "immigration_case": ("immigration", ["immigration"], ["legal"]),
    "job_loss": ("unemployed", ["job_loss"], ["money"]),
    "job_search": ("job search", ["job_search"], ["money"]),
    "landlord_problem": ("landlord", ["tenant", "eviction_risk"], ["housing", "legal"]),
    "medicare": ("medicare", ["medicare"], ["healthcare"]),
    "medicine_costs": ("prescription", ["medication"], ["healthcare"]),
    "mental_health": ("depression", ["mental_health"], ["healthcare"]),
    "military_family": ("military family", ["military"], ["money"]),
    "native_american": ("native american", ["native"], []),
    "phone_or_internet": ("phone bill", ["phone_service"], ["money"]),
    "preschool": ("pre-k", ["head_start"], ["money"]),
    "rent_help": ("rent", ["tenant"], ["housing", "legal"]),
    "school": ("school", ["school"], ["legal"]),
    "ssi": ("ssi", ["ssi_fit"], ["money"]),
    "substance_use": ("addiction", ["substance"], ["healthcare"]),
    "summer_meals": ("summer meals", ["summer_food"], ["food"]),
    "taxes": ("taxes", ["taxes"], ["money"]),
    "unpaid_wages": ("unpaid wages", ["wage"], ["legal"]),
    "unstable_housing": ("couch surfing", ["housing_crisis"], ["housing"]),
    "utility_bills": ("power bill", ["energy"], ["housing"]),
    "utility_shutoff": ("power bill, shutoff", ["energy", "eviction_risk"], ["housing"]),
}
Topic = Literal["cash_help", "child_care", "child_support", "court_date", "criminal_charges", "criminal_record",
                "debt_or_scam", "dental", "disaster", "family_planning", "foreclosure", "glasses_or_eye_care",
                "health_insurance", "help_for_an_older_adult", "hiv", "homebound", "immigration_case", "job_loss",
                "job_search", "landlord_problem", "medicare", "medicine_costs", "mental_health", "military_family",
                "native_american", "phone_or_internet", "preschool", "rent_help", "school", "ssi", "substance_use",
                "summer_meals", "taxes", "unpaid_wages", "unstable_housing", "utility_bills", "utility_shutoff"]

# Programs the engine knows by name -> (the words it reads, the program's need).
# One a person asked for leads the answer.
NAMED: dict[str, tuple[str, str]] = {"fema": ("fema", "housing"), "head-start": ("head start", "money"), "medicaid": ("medicaid", "healthcare"),
                                     "snap": ("food stamps", "food"), "sun-bucks": ("sun bucks", "food"), "wic": ("wic", "food")}
Named = Literal["fema", "head-start", "medicaid", "snap", "sun-bucks", "wic"]

# Facts that change a rule for a few people: (the engine's flag, words it reads,
# the engine's pattern for those words).
CIRCUMSTANCES: dict[str, tuple[str, str, str]] = {
    "aged_out_of_foster_care": ("former_foster", "", ""),
    "child_ran_away": ("children", "my teenager ran away", CHILD_GONE_RE),
    "child_without_citizenship": ("child_status", "", ""),
    "college_student": ("college_student", "", ""),
    "drug_felony_conviction": ("drug_felony", "", ""),
    "files_taxes_with_an_itin": ("itin", "", ""),
    "gave_birth_recently": ("", "gave birth", PERINATAL_RE),
    "has_us_citizen_children": ("citizen_children", "", ""),
    "lgbtq": ("", "lgbtq", LGBTQ_RE),
    "lives_with_parents": ("with_parents", "", ""),
    "meth_conviction_in_assisted_housing": ("hud_meth_bar", "", ""),
    "on_sex_offender_registry": ("sex_offender", "", ""),
    "ran_away_or_thrown_out": ("", "kicked out", RUNAWAY_RE),
    "relative_without_status": ("member_no_status", "", ""),
    "under_18": ("minor", "", ""),
    "worried_about_immigration_case": ("public_charge_q", "", ""),
    "60_or_older": ("senior", "", ""),
}
Circumstance = Literal["aged_out_of_foster_care", "child_ran_away", "child_without_citizenship", "college_student",
                       "drug_felony_conviction", "files_taxes_with_an_itin", "gave_birth_recently",
                       "has_us_citizen_children", "lgbtq", "lives_with_parents", "meth_conviction_in_assisted_housing",
                       "on_sex_offender_registry", "ran_away_or_thrown_out", "relative_without_status",
                       "under_18", "worried_about_immigration_case", "60_or_older"]

# Status -> (engine value, flag).
STATUS: dict[str, tuple[str, str]] = {
    "us_citizen": ("citizen", ""),
    "green_card": ("eligible_immigrant", ""),
    "green_card_under_5_years": ("eligible_immigrant", "lpr_recent"),
    "citizen_or_green_card": ("citizen_or_lpr", ""),
    "refugee_asylee_or_parolee": ("humanitarian", ""),
    "cuban_or_haitian_entrant": ("cuban_haitian_entrant", ""),
    "cofa_citizen": ("cofa", ""),
    "other_or_none": ("non_citizen", ""),
}
ImmigrationStatus = Literal["us_citizen", "green_card", "green_card_under_5_years", "citizen_or_green_card",
                            "refugee_asylee_or_parolee", "cuban_or_haitian_entrant", "cofa_citizen", "other_or_none"]

PER_YEAR = {"year": 1, "month": 12, "two_weeks": 26, "week": 52, "hour": 2080}
URGENCY = {"today": "immediate", "within_days": "within_days", "within_weeks": "within_weeks"}
STATE_CODES = sorted(set(STATES.values()))


def _short_schema(schema: dict[str, Any]) -> None:
    """Leave out what a reader doesn't need: titles, and "or null" on a field that can be left out.

    A model pays for the whole schema on every call, in three tools."""
    schema.pop("title", None)
    for prop in schema.get("properties", {}).values():
        prop.pop("title", None)
        kinds = [o for o in prop.get("anyOf", []) if o != {"type": "null"}]
        if len(kinds) == 1:
            del prop["anyOf"]
            prop.pop("default", None)
            prop.update({**kinds[0], **prop})
        if prop.get("default") in ([], ""):
            del prop["default"]


class Strict(BaseModel):
    """Unknown fields are refused, and an error never repeats what was sent."""

    model_config = ConfigDict(extra="forbid", hide_input_in_errors=True, frozen=True, json_schema_extra=_short_schema)


class Income(Strict):
    amount: Annotated[int, PERSONAL, Field(ge=0, le=1_000_000, description="Whole dollars before taxes, for the whole household. 0 means no income.")]
    per: Annotated[Literal["month", "year", "two_weeks", "week", "hour"], PERSONAL, Field(description="Pay period. An hourly rate is counted as 40 hours a week; for other hours, give the weekly pay.")] = "month"
    from_work: Annotated[bool | None, PERSONAL, Field(description="False when all of it is benefits, a pension or support.")] = None

    @property
    def yearly(self) -> int:
        return self.amount * PER_YEAR[self.per]


class Facts(Strict):
    """Facts the person gave. Leave out what they didn't say; never guess."""

    needs: Annotated[list[Need], SHAREABLE, Field(min_length=1, max_length=3, description="What they need help with, most pressing first.")]
    danger_signs: Annotated[list[DangerSign], PERSONAL, Field(min_length=1, max_length=6, description="Anything they said that could mean danger, for them or someone else. ['none'] when nothing they said does; ['not_sure'] when you can't tell, so the safety question comes first.")]
    urgency: Annotated[Literal["today", "within_days", "within_weeks"], SHAREABLE, Field(description="How soon they need it.")] = "within_weeks"
    topics: Annotated[list[Topic], PERSONAL, Field(max_length=8, description="Specific things they brought up. A program for one of these is listed only if the topic is here.")] = []
    asked_about: Annotated[list[Named], PERSONAL, Field(max_length=6, description="Programs they asked for by name.")] = []
    household_size: Annotated[int | None, PERSONAL, Field(ge=1, le=20, description="People who live and eat together, counting them.")] = None
    income: Annotated[Income | None, PERSONAL, Field(description="Household income before taxes.")] = None
    age: Annotated[int | None, PERSONAL, Field(ge=1, le=120, description="Age of the person who needs help; for a couple, the older one.")] = None
    state: Annotated[str | None, PERSONAL, Field(pattern="^[A-Z]{2}$", description="Two-letter state code.")] = None
    city: Annotated[str | None, PERSONAL, Field(max_length=40, description="Large cities only: used for local rent limits, and never repeated back.")] = None
    immigration_status: Annotated[ImmigrationStatus | None, PERSONAL, Field(description="Only if they brought it up. 'other_or_none' covers visas, DACA, TPS, a pending case and no papers.")] = None
    homeless: Annotated[bool | None, PERSONAL, Field(description="No safe place to sleep tonight.")] = None
    veteran: Annotated[bool | None, PERSONAL, Field(description="They or their spouse served in the U.S. military.")] = None
    disabled: Annotated[bool | None, PERSONAL, Field(description="They or someone in the household has a disability.")] = None
    pregnant: Annotated[bool | None, PERSONAL, Field(description="Someone in the household is pregnant.")] = None
    children: Annotated[bool | None, PERSONAL, Field(description="Children under 18 at home.")] = None
    child_under_5: Annotated[bool | None, PERSONAL, Field(description="A baby or a child under 5 at home.")] = None
    school_age_child: Annotated[bool | None, PERSONAL, Field(description="A child aged 5 to 18 at home.")] = None
    pregnant_or_child_under_5: Annotated[bool | None, PERSONAL, Field(description="Only for an answer to the question that asks both at once.")] = None
    rent_trouble: Annotated[Literal["none", "behind_on_rent", "facing_eviction", "eviction_notice"] | None, PERSONAL, Field(description="eviction_notice only if they have papers: then legal help comes first.")] = None
    circumstances: Annotated[list[Circumstance], PERSONAL, Field(max_length=8, description="Only what they brought up themselves. Don't ask about these.")] = []
    declined: Annotated[list[QuestionKey], PERSONAL, Field(max_length=14, description="Questions they chose not to answer, by key. They won't be asked again.")] = []
    language: Annotated[str, SHAREABLE, Field(pattern="^[a-zA-Z-]{2,10}$", description="Language code for the sentences in the answer, such as es, vi or zh.")] = "en"

    @field_validator("state")
    @classmethod
    def _real_state(cls, v: str | None) -> str | None:
        if v is not None and v not in STATE_CODES:
            raise ValueError("not a state code the engine knows; use the postal code, such as OH")
        return v

    @field_validator("danger_signs")
    @classmethod
    def _none_stands_alone(cls, v: list[str]) -> list[str]:
        if "none" in v and len(v) > 1:
            raise ValueError("'none' can't be combined with a danger sign")
        return v

    @model_validator(mode="after")
    def _household_adds_up(self) -> "Facts":
        at_home = self.children or self.child_under_5 or self.school_age_child
        if self.household_size == 1 and at_home:
            raise ValueError("household_size counts everyone: with a child at home it is at least 2")
        if self.children is False and at_home:
            raise ValueError("children is false, but a child's age group is given")
        if self.pregnant_or_child_under_5 is False and (self.pregnant or self.child_under_5):
            raise ValueError("pregnant_or_child_under_5 is false, but one of the two is true")
        return self


# Question key -> the field that answers it.
FACT_FOR = {"need": "needs", "safety": "danger_signs", "dv": "danger_signs", "income": "income", "household": "household_size",
            "age": "age", "citizenship": "immigration_status", "location": "state", "homeless": "homeless", "veteran": "veteran",
            "disability": "disabled", "young_child": "pregnant_or_child_under_5", "children": "children", "eviction": "rent_trouble"}


def known_city(name: str | None, state: str | None) -> tuple[str, str]:
    """(city, state) when HUD's table has the city, else ("", state)."""
    low = re.sub(r"\s+", " ", str(name or "")).strip().lower()
    row = hud_local().get("cities", {}).get(low)
    if not row or (state and row["state"] != state):
        return "", state or ""
    return low.title(), str(row["state"])


def to_profile(facts: Facts) -> tuple[dict[str, Any], str]:
    """The engine's profile for these facts, and the plain sentences it reads topics from.

    The same shape engine/parse.jac makes from a message, so the rules, the
    ranking and the questions run on one code path whoever is asking."""
    flags: list[str] = []
    words: list[str] = []

    def add(flag: str, text: str = "") -> None:
        if flag and flag not in flags:
            flags.append(flag)
        if text:
            words.append(text)

    for sign in facts.danger_signs:
        for flag in DANGER.get(sign, ([], ""))[0]:
            add(flag)
        words += [t for t in [DANGER.get(sign, ([], ""))[1]] if t]
    age = facts.age or 0
    if age >= 60:
        add("senior")
    if 0 < age < 18:
        add("minor")
        # A minor hurt at home is Childhelp's call too (engine/parse.jac).
        if "dv" in flags or "sexual_assault" in flags:
            add("child_abuse")
    for name, flag in (("homeless", "homeless"), ("veteran", "veteran"), ("disabled", "disabled")):
        if getattr(facts, name):
            add(flag, flag)
    if facts.pregnant:
        # "I'm pregnant" with distress brings the maternal line; without it, it doesn't.
        low_mood = {"self_harm", "self_harm_concern"} & set(flags) or "mental_health" in facts.topics
        add("pregnant", "i'm pregnant" if low_mood else "pregnant")
    if facts.child_under_5:
        add("children")
    if facts.child_under_5 or facts.pregnant_or_child_under_5:
        words.append(ANSWER_EVIDENCE["young_child"])
    # School meals start at 5: with only a baby named, they stay a question.
    if facts.school_age_child or (facts.children and not facts.child_under_5):
        add("children", "kids")
    elif facts.children is False and not facts.pregnant:
        add("no_children")
    if facts.rent_trouble and facts.rent_trouble != "none":
        words.append(facts.rent_trouble.replace("_", " "))
    if facts.income and facts.income.from_work is False and facts.income.amount > 0:
        add("unearned_income")
    for c in facts.circumstances:
        add(*CIRCUMSTANCES[c][:2])
        if c in ("has_us_citizen_children", "child_without_citizenship") and not (facts.child_under_5 or "children" in flags):
            add("children", "kids")
    status, flag = STATUS[facts.immigration_status] if facts.immigration_status else ("", "")
    add(flag)
    words += [TOPICS[t][0] for t in facts.topics] + [NAMED[p][0] for p in facts.asked_about]
    # The engine lists programs only for the needs it is given. "I need money for
    # the electric bill" is a housing need too, so what was named brings its own.
    needs = list(dict.fromkeys(facts.needs))
    at_home = [["housing"]] if facts.homeless or facts.rent_trouble not in (None, "none") else []
    for fits in [*(TOPICS[t][2] for t in facts.topics), *([NAMED[p][1]] for p in facts.asked_about), *at_home]:
        if fits and not set(fits) & set(needs):
            needs.append(fits[0])
    known = {key for key, field in FACT_FOR.items() if getattr(facts, field) is not None}
    if facts.child_under_5 or facts.school_age_child:
        known.add("children")
    if facts.pregnant or facts.child_under_5 or (facts.pregnant is False and (facts.child_under_5 is False or facts.children is False)):
        known.add("young_child")
    answered = list(facts.declined) + [k for k in FACT_FOR if k in known and k not in ("need", "safety", "dv", *facts.declined)]
    if "none" in facts.danger_signs and "dv" not in answered:
        answered.append("dv")
    urgent = bool([f for f in flags if f in ("emergency", "child_abuse", "sexual_assault", "trafficking", "self_harm", "dv")])
    city, state = known_city(facts.city, facts.state)
    text = ". ".join(words)
    return {
        "language": facts.language, "language_conf": 1.0, "category": needs[0], "category_conf": 1.0, "secondary": needs[1:],
        "urgency": "immediate" if urgent else URGENCY[facts.urgency],
        "income_annual": facts.income.yearly if facts.income else -1, "household_size": facts.household_size or 0,
        "age": age, "state": state, "city": city, "zip": "", "citizenship": status, "flags": flags,
        "answered": answered, "case_text": text, "defaulted_category": False, "safety_check": False,
    }, text


def from_profile(profile: dict[str, Any], text: str = "") -> Facts:
    """Typed facts for a case the app already holds (an engine profile and its text).

    For the app's own agent: what the person told the app, as fields that say
    which of them are personal. What the vocabulary has no name for is left out.
    A case with no need yet can't be screened: ask the "need" question first."""
    if profile.get("category") not in get_args(Need) or profile.get("defaulted_category"):
        raise ValueError("no need is known yet")
    flags = list(profile.get("flags", []) or [])
    low = str(text or "").lower()
    signs = [s for s, (fl, _) in DANGER.items() if fl and fl[0] in flags and s not in ("medical_emergency", "overdose_or_poisoning")]
    if "emergency" in flags:
        signs = [s for s in signs if s != "in_danger_now"] + ["overdose_or_poisoning" if re.search(TARGETS["poison"][0], low) else "in_danger_now"]
    if "perinatal_harm" in flags:
        signs = [s for s in signs if s != "hopeless_or_in_distress"]
    if re.search(ELDER_HARM_RE, low) and not re.search("by accident|accidentally|on accident|by mistake", low):
        signs.append("older_adult_being_hurt")
    if profile.get("safety_check") and not signs:
        signs = ["not_sure"]
    status = next((k for k, (v, f) in STATUS.items() if v == profile.get("citizenship") and (not f or f in flags) and (f or "lpr_recent" not in flags or v != "eligible_immigrant")), None)
    income = int(profile.get("income_annual", -1) if profile.get("income_annual") is not None else -1)
    answered = [k for k in list(profile.get("answered", []) or []) if k in get_args(QuestionKey)]
    # "The baby" in a pregnancy is not a child at home yet.
    born = re.sub(r"pregnant|embarazada|\b(?:the|my|our|el) (?:baby|beb[eé])\b", " ", low) if "pregnant" in flags else low
    kids = "children" in flags and ("pregnant" not in flags or "children" in answered or bool(re.search(BABY_RE + "|" + SCHOOL_AGE_RE + r"|\b(?:kid|child|son|daughter|hij[oa]|ni[nñ][oa])\b", born)))
    baby = kids and bool(re.search(BABY_RE, born) or re.search(TARGETS["young_child"][0], born))
    older = kids and bool(re.search(SCHOOL_AGE_RE, born))
    rent = "eviction_notice" if re.search("eviction notice|notice to (?:quit|vacate)|unlawful detainer|orden de desalojo", low) else "facing_eviction" if re.search("evict|desaloj", low) else "behind_on_rent" if re.search("behind on (?:my |our |the )?rent|atrasad[oa] con la renta", low) else None
    seen = {
        "homeless": "homeless" in flags or None, "veteran": "veteran" in flags or None, "disabled": "disabled" in flags or None,
        "pregnant": "pregnant" in flags or None, "child_under_5": baby or None, "pregnant_or_child_under_5": None, "school_age_child": (older and baby) or None,
        "children": kids or (False if "no_children" in flags else None), "rent_trouble": rent,
    }
    for key, field in FACT_FOR.items():
        if key in answered and field in seen and seen[field] is None:
            seen[field] = "none" if field == "rent_trouble" else False
    if seen["pregnant"] or baby:
        seen["pregnant_or_child_under_5"] = None
    elif "young_child" in answered:
        seen["pregnant_or_child_under_5"] = bool(re.search(TARGETS["young_child"][0], low))
    size = int(profile.get("household_size", 0) or 0)
    if size == 1 and kids:
        size = 0
    age = int(profile.get("age", 0) or 0)
    needs = [profile["category"]] + [n for n in list(profile.get("secondary", []) or []) if n in get_args(Need) and n != profile["category"]][:2]
    # The app has settled which needs this case has. A word alone mustn't add one
    # ("food bank" isn't trouble with a bank), so topics of other needs are left out.
    topics = [t for t in topics_in(low) if not TOPICS[t][2] or set(TOPICS[t][2]) & set(needs)]
    if "legal" in needs and not {"landlord_problem", "rent_help"} & set(topics) and re.search(TARGETS["tenant"][0], low):
        topics.append("landlord_problem")  # mold, repairs, a lease
    return Facts(
        needs=needs,
        danger_signs=signs[:6] or ["none"],
        urgency=next((k for k, v in URGENCY.items() if v == profile.get("urgency")), "within_weeks"),
        topics=topics[:8], asked_about=[p for p in NAMED if re.search(NAMED_PROGRAMS[p + "-rule"], low) and NAMED[p][1] in needs],
        household_size=size if 1 <= size <= 20 else None,
        income=Income(amount=min(income, 1_000_000), per="year", from_work=False if "unearned_income" in flags else None) if income >= 0 else None,
        age=age if 1 <= age <= 120 else None,
        state=profile.get("state") if profile.get("state") in STATE_CODES else None, city=(str(profile.get("city") or "")[:40] or None),
        immigration_status=status, circumstances=[c for c, (f, _, rx) in CIRCUMSTANCES.items() if (re.search(rx, low) if rx else f in flags) and not (age and f in ("minor", "senior"))][:8],
        declined=[k for k in answered if FACT_FOR[k] not in seen and k not in ("need", "safety", "dv")],
        language=str(profile.get("language") or "en") if re.fullmatch("[a-zA-Z-]{2,10}", str(profile.get("language") or "en")) else "en", **seen)


def topics_in(text: str) -> list[str]:
    """The topics a text raises, by the engine's own patterns."""
    low = str(text or "").lower()
    # The first target names the topic. Three need more: a shutoff is a power bill
    # and a deadline, and the one target for renters covers the landlord and the rent.
    needed = {n: [TARGETS[t][0] for t in ts[:1]] for n, (_, ts, _) in TOPICS.items()}
    needed |= {"court_date": [COURT_RE], "landlord_problem": [LANDLORD_RE], "rent_help": [r"\brent|\brenta|alquiler"],
               "utility_shutoff": [TARGETS["energy"][0], TARGETS["eviction_risk"][0]]}
    return [name for name, patterns in needed.items() if all(re.search(rx, low) for rx in patterns)]


def mark_of(model: type[BaseModel], field: str) -> str:
    """"personal", "shareable", or "" for a field that says neither."""
    return next((m.name for m in model.model_fields[field].metadata if isinstance(m, Mark)), "")


def without_personal(value: Any) -> Any:
    """`value` as plain data with only its SHAREABLE fields, for a hosted model.

    A program whose name alone says something private (violence, HIV, a crisis)
    is left out whole."""
    if isinstance(value, BaseModel):
        if getattr(value, "sensitive_name", False):
            return None
        return {name: without_personal(getattr(value, name)) for name in type(value).model_fields if mark_of(type(value), name) == SHAREABLE.name}
    if isinstance(value, (list, tuple)):
        return [v for v in (without_personal(x) for x in value) if v is not None]
    return value
