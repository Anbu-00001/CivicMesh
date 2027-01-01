"""Five read-only MCP tools over the typed library (casetools/).

The wrappers add what the protocol needs and nothing else: descriptions, the
crisis words as a block of their own, a question to the person when the client
can ask one, and a limit on calls. The engine decides. No model is called here,
nothing is stored or logged, and no connection is opened.
"""

from __future__ import annotations

import functools
import json
import logging
import re
import traceback
from collections.abc import Callable
from typing import Annotated, Any, Literal

from mcp.server.elicitation import AcceptedElicitation, ElicitationResult
from mcp.server.mcpserver import Context, MCPServer
from mcp.server.mcpserver.exceptions import ResourceNotFoundError, ToolError
from mcp.server.mcpserver.resolve import Elicit, Resolve
from mcp_types import Annotations, CallToolResult, TextContent, ToolAnnotations
from pydantic import BaseModel, ConfigDict, Field, ValidationError, WithJsonSchema, create_model

import casetools
from casetools.facts import DANGER, DangerSign, Facts, Income, Need
from casetools.results import Comparison, CrisisHelp, Explanation, ProgramList, Result, Safety, Screening, lean
from cmguard.limits import TokenBuckets
from engine.compose import reply_language
from engine.i18n import language_info
from engine.policy import policy_sources, policy_today

log = logging.getLogger("cmmcp")

VERSION = "1.0.0"
CALLS_PER_MINUTE = 120
READ_ONLY = ToolAnnotations(read_only_hint=True, destructive_hint=False, idempotent_hint=True, open_world_hint=False)

INSTRUCTIONS = """\
CivicMesh checks which U.S. benefits and services a household may qualify for: food, housing, health, legal help, cash. Dated rules decide, not a model, so don't change a verdict, add a program it didn't list, or promise a result.

1. Anything that could mean danger (suicide, violence, a child or older adult being hurt, an overdose) comes first: call crisis_lines and say its say_first word for word before anything else.
2. Otherwise ask what they need, then call screen_household with the facts they gave, and only those. Don't guess, and don't ask about immigration status, convictions or health unless next_question does. They can skip any question: put its key in declined.
3. Show what fits and why, with the phone number and the first step. likely: the rules we can check are met. possible: the office checks more than we can. needs_info: a missing fact decides. If there is a next_question, ask it, add what the answer `sets` to the facts, and screen again.
4. Keep safety.always and limits in what you tell them, and immigration_case when it is there. Don't store or repeat elsewhere a program marked sensitive_name.

CivicMesh stores and logs nothing and opens no connection. You can see what the person tells you; your own service's privacy terms apply to that."""

calls = TokenBuckets(CALLS_PER_MINUTE, 60.0)


def first_words(safety: Safety) -> list[TextContent]:
    """What has to be said before the answer, as a block of its own, ahead of the JSON."""
    if safety.danger:
        lines = ["SAY THIS FIRST, word for word:", safety.say_first]
        if safety.say_first_english:
            lines.append("In English: " + safety.say_first_english)
        lines += ["Lines to give, most urgent first:", *(f"- {x.name}: {x.phone or x.url}" + (f" ({x.what})" if x.what else "") for x in safety.lines)]
    elif safety.ask_first:
        lines = ["ASK THIS BEFORE ANYTHING ELSE:", safety.ask_first.text, *(f"- {o.label}" for o in safety.ask_first.options)]
    else:
        return []
    if safety.always != safety.say_first:
        lines.append(safety.always)
    return [TextContent(type="text", text="\n".join(lines), annotations=Annotations(audience=["user", "assistant"], priority=1.0))]


def answer(result: Result) -> CallToolResult:
    """The answer as data and as the same JSON in text, for clients that read only one."""
    data = lean(result)
    return CallToolResult(content=[*first_words(result.safety), TextContent(type="text", text=json.dumps(data, ensure_ascii=False))], structured_content=data)


def tool(body: Callable[..., Result]) -> Callable[..., CallToolResult]:
    """Count the call, and keep the person's facts out of errors and stderr."""

    @functools.wraps(body)
    def run(*args: Any, **kwargs: Any) -> CallToolResult:
        # Crisis lines are never refused.
        allowed, wait = (True, 0.0) if body.__name__ == "crisis_lines" else calls.take("all")
        if not allowed:
            raise ToolError(f"too many calls: wait {int(wait) + 1} seconds")
        try:
            return answer(body(*args, **kwargs))
        except (casetools.UnknownProgram, casetools.MissingFact) as e:
            raise ToolError(str(e)) from None
        except Exception as e:  # a bug here: say where it is, never what the facts were
            at = traceback.extract_tb(e.__traceback__)[-1]
            log.error("%s in %s, line %s", type(e).__name__, at.filename.rsplit("/", 1)[-1], at.lineno)
            raise ToolError("CivicMesh failed on this one, and nothing was checked") from None

    return run


def what_was_wrong(e: ToolError) -> str:
    """Which argument was refused and why, without the value that was sent."""
    if not isinstance(e.__cause__, ValidationError):
        return str(e)
    rows = []
    for err in e.__cause__.errors(include_url=False, include_input=False, include_context=False):
        at = ".".join(str(part) if re.fullmatch(r"\w{1,40}", str(part)) else "?" for part in err["loc"])
        rows.append(f"- {at or 'facts'}: {err['msg']}")
    return "\n".join(["Nothing was checked. Correct these arguments and call again:", *rows[:12]])


def danger_in(name: str, arguments: dict[str, Any]) -> tuple[list[str], str]:
    """The danger signs and language in arguments that may be wrong in any way.

    A sign in the caller's own words is still a sign, and so is a refused call for
    crisis lines: "not_sure" makes the safety question, with 911 and 988, come first."""
    facts = arguments.get("facts", arguments)
    try:
        facts = json.loads(facts) if isinstance(facts, str) else facts
        words = re.findall("[a-z_]+", re.sub("[ -]", "_", json.dumps(facts.get("danger_signs")).lower()))
    except (ValueError, AttributeError, RecursionError):  # not an object we can read
        facts, words = {}, []
    unnamed = name == "crisis_lines" or set(words) - {"none", "null"}
    language = facts.get("language")
    return ([s for s in DANGER if s in words] or (["not_sure"] if unnamed else []),
            language if isinstance(language, str) and re.fullmatch("[a-zA-Z-]{2,10}", language) else "en")


class CrisisFirst(MCPServer):
    """A refused call still says who to call: a typo in a state code must not hide a crisis line."""

    async def call_tool(self, name: str, arguments: dict[str, Any], context: Context | None = None) -> Any:
        try:
            return await super().call_tool(name, arguments, context)
        except ToolError as e:
            signs, language = danger_in(name, arguments)
            safety = casetools.crisis_help(signs or ["none"], language).safety
            content = [*first_words(safety), TextContent(type="text", text=what_was_wrong(e) + ("" if signs else "\n" + safety.always))]
            return CallToolResult(content=content, is_error=True)


class SafetyAnswer(BaseModel):
    """The person's own answer to "Are you safe right now?"."""

    model_config = ConfigDict(hide_input_in_errors=True)
    answer: DangerSign = "not_sure"


def _ask_form(language: str) -> tuple[str, type[SafetyAnswer]]:
    """The app's safety question, its words in the person's language."""
    q = casetools.question("safety", reply_language(language))
    options = [{"const": o.sets["danger_signs"][0], "title": o.label} for o in q.options]

    def choices(schema: dict[str, Any]) -> None:
        schema.pop("enum", None)
        schema.pop("default", None)
        schema.update({"type": "string", "title": q.text, "oneOf": options})

    values = tuple(o["const"] for o in options)
    return q.text, create_model("SafetyAnswer", __base__=SafetyAnswer, answer=(Literal[values], Field(json_schema_extra=choices)))


def ask_if_unsure(facts: Facts | None, ctx: Context) -> SafetyAnswer | Elicit[SafetyAnswer]:
    """When the caller isn't sure the person is safe, ask the person, if the client can."""
    can = ctx.client_capabilities and ctx.client_capabilities.elicitation
    if facts is None or "not_sure" not in facts.danger_signs or not can:
        return SafetyAnswer()
    return Elicit(*_ask_form(facts.language))


Asked = Annotated[ElicitationResult[SafetyAnswer], Resolve(ask_if_unsure)]


def told(facts: Facts, asked: Any) -> Facts:
    """The facts with the person's own answer in place of "not_sure". No answer leaves it."""
    said = asked.data.answer if isinstance(asked, AcceptedElicitation) else "not_sure"
    if said == "not_sure":
        return facts
    signs = [s for s in facts.danger_signs if s != "not_sure"]
    return facts.model_copy(update={"danger_signs": [*signs, said] if said != "none" else signs or ["none"]})


# The full schema of the facts is 1,400 tokens, so only screen_household lists it.
# The other two take the same object and check it just as strictly.
SAME_FACTS = {"type": "object", "required": ["needs", "danger_signs"], "description": "The same facts object as in screen_household, whose schema lists the fields."}
SIZED_FACTS = {**SAME_FACTS, "required": ["needs", "danger_signs", "household_size"], "description": SAME_FACTS["description"] + " needs can be ['money'] if they named none."}

server = CrisisFirst("civicmesh", title="CivicMesh", version=VERSION, instructions=INSTRUCTIONS, log_level="ERROR",
                     description="Checks a household against U.S. benefit programs with dated, cited rules.")


@server.tool(title="Screen a household", annotations=READ_ONLY)
@tool
def screen_household(facts: Facts, asked: Asked, limit: Annotated[int, Field(ge=3, le=20, description="How many programs to list.")] = 6) -> Annotated[CallToolResult, Screening]:
    """Check one household against the U.S. benefit and help programs for its needs: what fits, which rule decides, the first steps with phone numbers, and the one question worth asking next.

    Send only facts the person gave. If they asked about a program by name, call explain_program too. Say safety.say_first first when it is there, and pass on `limits`. Nothing is stored or logged."""
    return casetools.screen(told(facts, asked), limit)


@server.tool(title="Explain one program", annotations=READ_ONLY)
@tool
def explain_program(program_id: Annotated[str, Field(max_length=40, description="An id from find_programs or screen_household, such as snap, wic, medicaid, liheap, section8-hcv, ssi or tanf.")], asked: Asked, facts: Annotated[Facts | None, WithJsonSchema(SAME_FACTS)] = None) -> Annotated[CallToolResult, Explanation]:
    """One program's rules, contact and papers to bring. With facts, also how each rule comes out for this household, the source of the rule, and the smallest change that would flip the verdict."""
    return casetools.explain(program_id, told(facts, asked) if facts else None)


@server.tool(title="Compare incomes", annotations=READ_ONLY)
@tool
def compare_incomes(facts: Annotated[Facts, WithJsonSchema(SIZED_FACTS)], incomes: Annotated[list[Income], Field(min_length=2, max_length=5, description="The incomes to compare, such as now and after a raise.")], asked: Asked) -> Annotated[CallToolResult, Comparison]:
    """The same household at two to five incomes: which programs it would gain or lose, at what yearly limit, and the SNAP estimate at each. For questions like "what happens if I take more hours?"."""
    return casetools.compare_incomes(told(facts, asked), incomes)


@server.tool(title="Find programs", annotations=READ_ONLY)
@tool
def find_programs(
    search: Annotated[str, Field(max_length=80, description="A program's name or what it helps with, such as food stamps or dentist. Not a person's story.")] = "",
    need: Annotated[Need | None, Field(description="Only programs for this need.")] = None,
    language: Annotated[str, Field(pattern="^[a-zA-Z-]{2,10}$")] = "en",
) -> Annotated[CallToolResult, ProgramList]:
    """Look up programs by name or need, with no facts about a person: what each one does, who it is for, how to reach it, and when its contact and rules were last checked."""
    return casetools.find_programs(search, need or "", language=language)


@server.tool(title="Crisis lines", annotations=READ_ONLY)
@tool
def crisis_lines(
    danger_signs: Annotated[list[DangerSign], Field(min_length=1, max_length=6, description="What may be happening, to them or someone else. ['not_sure'] lists every line.")],
    language: Annotated[str, Field(pattern="^[a-zA-Z-]{2,10}$", description="Language code for the words to say.")] = "en",
    age: Annotated[int | None, Field(ge=1, le=120, description="Their age, if they said it.")] = None,
    native_american: Annotated[bool, Field(description="They said they are Native American or Alaska Native.")] = False,
    lgbtq: Annotated[bool, Field(description="They said they are LGBTQ+.")] = False,
) -> Annotated[CallToolResult, CrisisHelp]:
    """Who to call right now, and the exact words to say first. Call this at once, before any other tool, when anyone may be in danger: suicidal thoughts, violence at home, a child or older adult being hurt, sexual assault, trafficking, an overdose, a medical emergency."""
    return casetools.crisis_help(danger_signs, language, age, native_american, lgbtq)


@server.resource("civicmesh://programs", title="Every program", mime_type="application/json", annotations=Annotations(audience=["assistant"], priority=0.5))
def programs() -> str:
    """Every program in the catalog: its id, name, need and who it is for."""
    rows = [{"program_id": p.program_id, "name": p.name, "need": p.need, "who": p.who} for p in casetools.find_programs(limit=1000).programs]
    return json.dumps({"rules_as_of": policy_today(), "programs": rows}, ensure_ascii=False)


@server.resource("civicmesh://programs/{program_id}", title="One program", mime_type="application/json")
def program(program_id: str) -> str:
    """One program: rules, contact, papers to bring, and when each was last checked."""
    try:
        return json.dumps(lean(casetools.explain(program_id).program), ensure_ascii=False)
    except casetools.UnknownProgram as e:
        raise ResourceNotFoundError(str(e)) from None


@server.resource("civicmesh://sources", title="Dated rule sources", mime_type="application/json")
def sources() -> str:
    """The yearly figures behind the rules, and the date they are applied for."""
    return json.dumps({"rules_as_of": policy_today(), "sources": policy_sources()}, ensure_ascii=False)


@server.resource("civicmesh://about", title="What CivicMesh does and doesn't do", mime_type="text/markdown")
def about() -> str:
    """Limits and privacy, in plain words."""
    return """# CivicMesh

It compares published program rules with the facts given and says likely, possible, unlikely, or which fact is missing. Each rule names its source and date.

**What it can't do.** Only the program's own office can decide. It doesn't apply for anything, see anyone's file, or know a county's own rules. No crisis counselor, benefits lawyer or native speaker has reviewed it yet. Most of the sentences in other languages were drafted by a model.

**Privacy.** The server runs on your machine, keeps nothing between calls, writes no log and opens no connection. The assistant calling it is usually a model run by a company: what a person tells that assistant is covered by that company's terms, not by CivicMesh.

**In danger?** Call 911, or call or text 988.
"""


@server.prompt(title="Check what help someone may qualify for")
def benefits_intake(language: Annotated[str, Field(description="Language code for the conversation, such as en or es.")] = "en") -> str:
    """A short interview that starts with safety, asks only what changes the answer, and ends with a first step."""
    name = str(language_info(reply_language(language if re.fullmatch("[a-zA-Z-]{2,10}", language) else "en"))["name"])
    return f"""Help me find out which U.S. benefits and services I may qualify for. Talk with me in {name}, in short, plain sentences.

1. Ask what I need help with, and whether I am safe right now. If anything I say could mean danger, call crisis_lines and say its say_first before anything else.
2. Call screen_household with the facts I give you. Don't guess the ones I leave out.
3. Tell me which programs fit and the rule behind each, in order. Then ask the one next_question it returns, add my answer, and check again. I can skip any question.
4. Stop when there is no next question, or when I say so. Finish with my first step: who to call, the number, and what to bring.

These are published rules, not a decision. Don't promise me a result."""
