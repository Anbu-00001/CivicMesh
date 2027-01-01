"""Runtime translation, only with a model the operator chose.

Languages with a catalog (engine/messages.jac, data/i18n) get the whole answer
composed natively and never come here. For the rest this can translate the
engine's English answer and its short strings after the answer is on screen,
but CivicMesh ships no model for it (data/models.json, `translate`). Those are
the smaller languages, and the best hosted model we could reach on 2026-12-31
misread most of them: when it translated our Oromo lines back into English, about
a fifth of the words matched. A wrong sentence about where to get help is
worse than an English one with an interpreter card. An operator who has a model
they trust names it in CIVICMESH_POLYGLOT_MODELS.

It used to be NVIDIA Riva Translate and Gemma 4; Gemma was retired on 2026-11-24.

Translation keeps numbers intact, so a guard rejects any output containing a
3+ digit number (phone, amount, ZIP — compared across scripts) that isn't in
the English source. Plain litellm calls, no SDK retries, per-attempt timeouts
and an overall budget.
"""

import re;
import time;
import litellm;
import from engine.i18n { language_info, ascii_digits }
import from llm.stubs { SDK_RETRIES_PINNED }
import from cmguard.budget { fallback_chain }
import from cmguard.models { usable as usable_models, display_name }

# This path is off the critical path: the answer is already on screen. The first
# model of several gets a shorter limit, so a slow one doesn't use up the budget
# (Gemma timed out on every call on 2026-10-29).
glob TEXT_TIMEOUT_S: float = 22.0;
glob STRINGS_TIMEOUT_S: float = 12.0;
glob LEAD_TIMEOUT_S: float = 10.0;
glob TRANSLATE_BUDGET_S: float = 35.0;

"""3+ digit runs after joining separators and mapping other scripts' digits."""
def number_set(t: str) -> set {
    joined = re.sub(r"(?<=\d)(?:\)\s?|[\-\.,])\(?(?=\d)", "", ascii_digits(str(t)));
    return set(re.findall(r"\d{3,}", joined));
}

"""Translation prompt (user turn only: some chat templates reject system roles)."""
def llm_prompt(text: str, name: str, code: str) -> str {
    return (
        "Translate the text below from English into " + name + " (" + code + "). "
        + "Keep every number, phone number, dollar amount and program name (SNAP, WIC, Medicaid, CHIP, Section 8, LIHEAP) exactly as written. "
        + "Keep the paragraph breaks. Output only the translation, nothing else.\n\n<text>\n" + text + "\n</text>"
    );
}

"""One chat-completion call; returns stripped text ('' on error)."""
def _call(model: str, messages: list, max_tokens: int = 900, timeout: float = 15.0) -> str {
    resp = litellm.completion(model=model, messages=messages, temperature=0.1, max_tokens=max_tokens, timeout=timeout, max_retries=0);
    txt = str(resp.choices[0].message.content or "").strip();
    return re.sub(r"^<text>\s*|\s*</text>$", "", txt).strip();
}

"""A model with another behind it waits at most LEAD_TIMEOUT_S."""
def lead_timeout(model: str, chain: list, seconds: float) -> float {
    return min(seconds, LEAD_TIMEOUT_S) if (model in chain and chain.index(model) < len(chain) - 1) else seconds;
}

"""True when `out` carries no 3+ digit number that `src` doesn't."""
def numbers_ok(src: str, out: str) -> bool {
    allowed = number_set(src);
    return len([n for n in number_set(out) if n not in allowed]) == 0;
}

"""Translate English text into `code`. Returns {ok, text, model, latency_ms, error, attempts}."""
def translate_text(text: str, code: str) -> dict {
    t0 = time.perf_counter();
    src = str(text).replace("**", "").strip();
    out: dict = {"ok": False, "text": "", "model": "", "error": "", "attempts": []};
    chain = usable_models("translate", str(code))[:3];
    if not src or not chain {
        out["error"] = "no translation model" if src else "empty text";
        return out;
    }
    prompt = llm_prompt(src, str(language_info(code)["name"]), str(code));
    for model in chain {
        if (time.perf_counter() - t0) > TRANSLATE_BUDGET_S { break; }
        try {
            with fallback_chain(chain) as _c {
                txt = _call(model, [{"role": "user", "content": prompt}], 1400, lead_timeout(model, chain, TEXT_TIMEOUT_S));
            }
            if txt and numbers_ok(src, txt) {
                out["ok"] = True;
                out["text"] = txt;
                out["model"] = display_name(model);
                break;
            }
            out["attempts"].append(display_name(model) + (": guard" if txt else ": empty"));
        } except Exception as ex {
            out["attempts"].append(display_name(model) + ": " + type(ex).__name__);
        }
    }
    if not out["ok"] {
        out["error"] = "; ".join(out["attempts"])[:240];
    }
    out["latency_ms"] = round((time.perf_counter() - t0) * 1000.0, 1);
    return out;
}

"""Translate short UI strings (follow-up question, quick replies, chips).

One call with numbered lines (cheap on rate limits), parsed back by number; a
missing or number-changing line stays English. Order preserved.
"""
def translate_strings(strings: list, code: str) -> dict {
    t0 = time.perf_counter();
    items = [str(x) for x in strings];
    res: dict = {"ok": False, "strings": list(items), "model": "", "translated": 0};
    chain = usable_models("translate", str(code))[:3];
    if not items or not chain {
        return res;
    }
    numbered = "\n".join([str(i + 1) + ". " + items[i] for i in range(len(items))]);
    prompt = (
        "Translate each numbered line from English into " + str(language_info(code)["name"]) + " (" + str(code) + "). "
        + "Keep the numbering: exactly one output line per input line, same count, same order. "
        + "Keep numbers, dollar amounts and program names (SNAP, WIC, Medicaid, CHIP, Section 8) unchanged. "
        + "These are buttons and questions shown to a person asking for help; keep them short and natural. "
        + "Output only the numbered lines.\n\n" + numbered
    );
    got: dict = {};
    for model in chain {
        try {
            if (time.perf_counter() - t0) > TRANSLATE_BUDGET_S { break; }
            with fallback_chain(chain) as _c {
                txt = _call(model, [{"role": "user", "content": prompt}], 700, lead_timeout(model, chain, STRINGS_TIMEOUT_S));
            }
            for line in txt.splitlines() {
                m = re.match(r"^\s*(\d+)[\.\)、:]\s*(.+?)\s*$", line);
                if m {
                    i = int(m.group(1)) - 1;
                    if 0 <= i and i < len(items) and numbers_ok(items[i], m.group(2)) { got[i] = m.group(2); }
                }
            }
            if len(got) >= len(items) {
                res["model"] = display_name(model);
                break;
            }
        } except Exception as _ex {}
    }
    res["strings"] = [str(got.get(i, items[i])) for i in range(len(items))];
    res["translated"] = len(got);
    res["ok"] = len(got) > 0;
    res["latency_ms"] = round((time.perf_counter() - t0) * 1000.0, 1);
    return res;
}
