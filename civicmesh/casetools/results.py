"""Typed answers. Safety is the first field of every one, so it is the first
thing in the JSON, and each field says whether it is about the person (facts.py).

There are no percentages here. The engine's score orders the list; a model that
saw "85%" would tell someone they have an 85% chance, and nobody has measured that.
"""

from __future__ import annotations

from typing import Annotated, Any

from pydantic import Field

from casetools.facts import PERSONAL, SHAREABLE, Income, Need, QuestionKey, Strict, Verdict


class Line(Strict):
    name: Annotated[str, SHAREABLE]
    phone: Annotated[str, SHAREABLE]
    what: Annotated[str, SHAREABLE] = ""


class Option(Strict):
    label: Annotated[str, SHAREABLE, Field(description="What to show the person.")]
    sets: Annotated[dict[str, Any], PERSONAL, Field(description="The facts this answer stands for. Use them as they are.")]


class Question(Strict):
    key: Annotated[QuestionKey, SHAREABLE]
    text: Annotated[str, SHAREABLE]
    fact: Annotated[str, SHAREABLE, Field(description="The fact that answers it.")]
    options: Annotated[list[Option], SHAREABLE] = []


class Safety(Strict):
    danger: Annotated[bool, PERSONAL]
    say_first: Annotated[str, PERSONAL, Field(description="When not empty, say this before anything else, word for word.")] = ""
    say_first_english: Annotated[str, PERSONAL, Field(description="The same in English, when the answer is in another language.")] = ""
    lines: Annotated[list[Line], PERSONAL, Field(description="The lines for this danger, most specific first.")] = []
    ask_first: Annotated[Question | None, PERSONAL, Field(description="Ask the person this before going on.")] = None
    always: Annotated[str, SHAREABLE, Field(description="Keep this line in every answer.")]


class Check(Strict):
    """One rule, and what the facts say about it."""

    rule: Annotated[str, SHAREABLE]
    status: Annotated[str, PERSONAL, Field(description="met, unmet or unknown")]
    detail: Annotated[str, PERSONAL]
    note: Annotated[str, PERSONAL] = ""
    source: Annotated[str, SHAREABLE] = ""


class Match(Strict):
    """One program. `verdict`: likely = the rules we can check are met; possible =
    may fit, or the office checks more than we can; needs_info = a missing fact
    decides it; unlikely = a rule isn't met, and `change` says what would differ.
    A crisis line has no verdict: anyone can call."""

    program_id: Annotated[str, SHAREABLE]
    name: Annotated[str, SHAREABLE]
    need: Annotated[Need, SHAREABLE]
    verdict: Annotated[Verdict | None, SHAREABLE, Field(description="Empty for a crisis line: anyone can call.")] = None
    crisis_line: Annotated[bool, SHAREABLE, Field(description="Listed for the danger shown, not as a benefit.")] = False
    sensitive_name: Annotated[bool, SHAREABLE, Field(description="The name alone says something private. Don't store it or show it to others.")] = False
    waitlist: Annotated[bool, SHAREABLE] = False
    phone: Annotated[str, SHAREABLE] = ""
    url: Annotated[str, SHAREABLE] = ""
    checks: Annotated[list[Check], PERSONAL] = []
    change: Annotated[str, PERSONAL, Field(description="What would change the verdict.")] = ""
    estimate: Annotated[str, PERSONAL, Field(description="A rough monthly amount, when the engine can work one out.")] = ""


class Step(Strict):
    number: Annotated[int, SHAREABLE]
    program_id: Annotated[str, SHAREABLE]
    sensitive_name: Annotated[bool, SHAREABLE] = False
    name: Annotated[str, SHAREABLE]
    action: Annotated[str, SHAREABLE]
    contact: Annotated[str, SHAREABLE] = ""
    url: Annotated[str, SHAREABLE] = ""
    bring: Annotated[list[str], SHAREABLE] = []
    minutes: Annotated[int, SHAREABLE, Field(description="Rough time to apply.")] = 0
    timing: Annotated[str, SHAREABLE] = ""


class Result(Strict):
    """What every answer starts and ends with."""

    safety: Annotated[Safety, SHAREABLE]
    rules_as_of: Annotated[str, SHAREABLE, Field(description="The date whose rules were applied.")]
    limits: Annotated[str, SHAREABLE, Field(description="Pass this on.")] = "This compares published rules with the facts given. Only the program's own office can decide."


class Screening(Result):
    programs: Annotated[list[Match], SHAREABLE]
    first_steps: Annotated[list[Step], SHAREABLE]
    next_question: Annotated[Question | None, SHAREABLE, Field(description="The one fact that would settle the most. Ask it, add the answer to the facts and screen again.")] = None
    near_misses: Annotated[list[Match], SHAREABLE, Field(description="Programs a rule keeps out, with what would change that.")] = []
    checked: Annotated[int, SHAREABLE, Field(description="How many programs were checked.")]
    nothing_fits: Annotated[str, SHAREABLE, Field(description="Who to call when no program fits well.")] = ""


class ProgramInfo(Strict):
    """What the catalog says about a program, the same for everyone."""

    program_id: Annotated[str, SHAREABLE]
    name: Annotated[str, SHAREABLE]
    need: Annotated[Need, SHAREABLE]
    sensitive_name: Annotated[bool, SHAREABLE] = False
    about: Annotated[str, SHAREABLE]
    who: Annotated[str, SHAREABLE]
    exceptions: Annotated[str, SHAREABLE] = ""
    phone: Annotated[str, SHAREABLE] = ""
    url: Annotated[str, SHAREABLE] = ""
    form: Annotated[str, SHAREABLE] = ""
    form_url: Annotated[str, SHAREABLE] = ""
    how: Annotated[str, SHAREABLE, Field(description="online, phone, in person or mail")] = ""
    bring: Annotated[list[str], SHAREABLE] = []
    minutes: Annotated[int, SHAREABLE] = 0
    waitlist: Annotated[bool, SHAREABLE] = False
    contact_checked: Annotated[str, SHAREABLE, Field(description="When the contact was last confirmed on an official page; empty if never.")] = ""
    rules_checked: Annotated[str, SHAREABLE, Field(description="When the rules were last compared with an independent source; empty if never.")] = ""
    rules_source: Annotated[str, SHAREABLE] = ""


class ProgramList(Result):
    programs: Annotated[list[ProgramInfo], SHAREABLE]
    total: Annotated[int, SHAREABLE, Field(description="How many matched; the list holds the first ones.")]


class Explanation(Result):
    program: Annotated[ProgramInfo, SHAREABLE]
    verdict: Annotated[Verdict | None, SHAREABLE, Field(description="None when no facts were given.")] = None
    checks: Annotated[list[Check], PERSONAL] = []
    change: Annotated[str, PERSONAL] = ""
    estimate: Annotated[str, PERSONAL] = ""
    estimate_basis: Annotated[str, PERSONAL] = ""
    next_question: Annotated[Question | None, SHAREABLE, Field(description="A missing fact this program turns on.")] = None


class Change(Strict):
    """A program whose verdict differs between the incomes, in their order."""

    program_id: Annotated[str, SHAREABLE]
    name: Annotated[str, SHAREABLE]
    sensitive_name: Annotated[bool, SHAREABLE] = False
    verdicts: Annotated[list[Verdict], PERSONAL]
    yearly_limit: Annotated[int | None, PERSONAL, Field(description="The income limit for this household, when one number says it.")] = None
    rule: Annotated[str, PERSONAL, Field(description="The income rule, at the highest income compared.")] = ""


class Comparison(Result):
    incomes: Annotated[list[Income], PERSONAL]
    yearly: Annotated[list[int], PERSONAL]
    snap_monthly: Annotated[list[int | None], PERSONAL, Field(description="Estimated SNAP per month at each income; null when SNAP is unlikely.")]
    changes: Annotated[list[Change], PERSONAL]
    unchanged: Annotated[int, PERSONAL, Field(description="Programs with an income limit whose verdict stays the same.")]
    not_counted: Annotated[str, SHAREABLE] = ("Only income limits and the SNAP estimate are compared. Taxes, tax credits, child care costs and the other "
                                              "programs' amounts are not added up, and some programs shrink slowly or let people stay on for a while after a raise.")


class CrisisHelp(Result):
    more: Annotated[str, SHAREABLE, Field(description="Other ways to reach 988, when the danger is suicide or a crisis.")] = ""
    interpreters: Annotated[str, SHAREABLE] = ""
