"""Which hosted models the app may call, for what, and which of them still exist.

NVIDIA retired both of ours within a week (gpt-oss-20b on 2026-11-18, Gemma 4
31B on 2026-11-24) and nobody noticed for a month. Nothing looked broken,
because no answer waits for a model. So:

  * nothing a person needs comes from a model. The engine writes the whole
    answer, and why its first program fits, from the message catalogs.
  * data/models.json lists the models that may write the one optional extra, a
    short AI summary, best first. Each says when it was tested on made-up cases
    and its output read (tools/bench_models.jac), or that it wasn't. `languages`
    says in which languages somebody could check that output: English, for now.
  * at boot and every few hours the app reads the provider's public model list
    (no key needed). A listed model that is gone is skipped without a request,
    and the next one answers.
  * status() says what is left in one word. The Telemetry tab and /healthz show
    it, the log says so when it changes, and with nothing left the page stops
    promising a summary.
  * tools/check_models.py runs the same check every week in CI and opens an issue.

An operator can name their own models for either job; those serve every language.
"""

import json
import os
import sys
import threading
import time
import urllib.request

from cmguard import budget, telemetry

HERE = os.path.dirname(os.path.abspath(__file__))
TABLE = os.path.join(HERE, "..", "data", "models.json")
# summary: two sentences under the answer. translate: the answer in a language
# with no message catalog; no model we tried could be trusted with that, so its
# shipped list is empty and only an operator's own model does it.
JOBS = ("summary", "translate")
# Provider prefix (as litellm writes it) -> the variable that holds its key.
KEYS = {"nvidia_nim": "NVIDIA_NIM_API_KEY", "groq": "GROQ_API_KEY", "openai": "OPENAI_API_KEY",
        "featherless_ai": "FEATHERLESS_API_KEY"}
OVERRIDES = {"summary": "CIVICMESH_LLM_MODELS", "translate": "CIVICMESH_POLYGLOT_MODELS"}
NVIDIA_BASE = "https://integrate.api.nvidia.com/v1"
CHECK_EVERY_S = float(os.environ.get("CIVICMESH_MODEL_CHECK_S", "") or 21600)
# Only the app's process calls models, and /healthz is answered by the gateway's,
# so the app leaves its one word here for the gateway to read.
WORD_FILE = os.path.join(HERE, "..", ".jac", "data", "models.state")
STATES = ("off", "ok", "reduced", "none", "key_refused")

_LOCK = threading.Lock()
_STATE = {"checked": 0.0, "gone": set(), "watching": False, "said": "", "word": ""}


def table() -> dict:
    """data/models.json, read once. Without it there are no models, which is allowed."""
    if "table" not in _STATE:
        try:
            with open(TABLE, encoding="utf-8") as f:
                _STATE["table"] = json.load(f)
        except (OSError, ValueError):
            _STATE["table"] = {}
    return _STATE["table"]


def _rows(job: str) -> list:
    return [r for r in table().get(job, []) if r.get("model")]


def own_list(job: str) -> list:
    """The operator's own models for a job, best first; [] when they named none."""
    return [m.strip() for m in os.environ.get(OVERRIDES[job], "").split(",") if m.strip()]


def display_name(model: str) -> str:
    """'nvidia_nim/google/gemma-3-12b-it' -> the name in the table, or the last part."""
    for job in JOBS:
        for row in _rows(job):
            if row["model"] == model:
                return str(row.get("name") or model.split("/")[-1])
    return str(model).split("/")[-1]


def pool(job: str) -> list:
    """Models for a job, best first: the operator's own list, else the tested one."""
    rows = [str(r["model"]) for r in _rows(job)]
    # A model behind a key that isn't set would only fail.
    return own_list(job) or [m for m in rows if has_key(m)] or rows


def has_key(model: str) -> bool:
    name = KEYS.get(str(model).split("/")[0])
    return bool(name and os.environ.get(name, "").strip())


def _writes(job: str, model: str, lang: str) -> bool:
    """Did somebody check what this model writes in `lang`? The operator's own always count."""
    if not lang or own_list(job):
        return True
    return any(lang in r.get("languages", []) for r in _rows(job) if r["model"] == model)


def usable(job: str, lang: str = "") -> list:
    """Models for a job (in a language) that have a key and haven't been retired."""
    out = set(budget.retired_models())
    return [m for m in pool(job) if has_key(m) and m not in out and _writes(job, m, lang)]


def _list_url() -> str:
    return (os.environ.get("NVIDIA_NIM_API_BASE", "").strip() or NVIDIA_BASE).rstrip("/") + "/models"


def fetch_live(timeout: float = 8.0) -> "set | None":
    """Model ids the provider serves now, or None when the list can't be read."""
    try:
        req = urllib.request.Request(_list_url(), headers={"accept": "application/json", "user-agent": "civicmesh-model-check"})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            ids = {str(m["id"]) for m in json.loads(r.read(2_000_000))["data"]}
        return ids or None
    except Exception:
        return None


def refresh(live: "set | None" = None) -> list:
    """Compare our models with the provider's list; returns the ones that are gone.

    An unreadable list changes nothing: a network fault isn't a retirement.
    """
    live = fetch_live() if live is None else live
    if not live:
        return sorted(_STATE["gone"])
    ours = {m for job in JOBS for m in pool(job) if m.startswith("nvidia_nim/")}
    gone = {m for m in ours if m.split("/", 1)[1] not in live}
    with _LOCK:
        back = _STATE["gone"] - gone
        _STATE["gone"], _STATE["checked"] = gone, time.time()
    for m in gone:
        budget.retire(m, CHECK_EVERY_S * 2)
    for m in back:
        budget.unretire(m)
    _say()
    return sorted(gone)


def shared_word() -> str:
    """The app's last word on its models, read by the gateway for /healthz."""
    try:
        with open(WORD_FILE, encoding="utf-8") as f:
            word = f.read(20).strip()
        return word if word in STATES else "unknown"
    except (OSError, ValueError):
        return "unknown"


def _say() -> None:
    """One log line when the picture changes: model names only."""
    s = status()
    if s["state"] != _STATE["word"]:
        try:
            with open(WORD_FILE, "w", encoding="utf-8") as f:
                f.write(s["state"])
            _STATE["word"] = s["state"]
        except OSError:
            pass  # no data folder yet, or a full disk: tried again next time
    line = s["state"] + ("; gone: " + ", ".join(s["gone"]) if s["gone"] else "")
    if line != _STATE["said"]:
        _STATE["said"] = line
        telemetry.count("models:" + s["state"])
        print("civicmesh_models: " + line, file=sys.stderr if s["state"] in ("none", "key_refused") else sys.stdout, flush=True)


def status() -> dict:
    """What a person running the app needs to know, in one word and a few names.

    off          no key: no AI summary. Nothing is wrong.
    ok           every tested model is there
    reduced      some were retired; the next one in the list answers
    none         every one was retired: replace them (docs/MAINTENANCE.md)
    key_refused  the provider turned the key down on the last call
    """
    jobs = {job: usable(job) for job in JOBS}
    listed = [m for job in JOBS for m in pool(job) if has_key(m)]
    gone = sorted(set(listed) & set(budget.retired_models()))
    if not listed:
        state = "off"
    elif budget.key_refused():
        state = "key_refused"
    elif not any(jobs.values()):
        state = "none"
    else:
        state = "reduced" if gone else "ok"
    return {"state": state, "summary": [display_name(m) for m in jobs["summary"]],
            "translate": [display_name(m) for m in jobs["translate"]], "gone": [display_name(m) for m in gone],
            "checked": time.strftime("%Y-%m-%dT%H:%MZ", time.gmtime(_STATE["checked"])) if _STATE["checked"] else ""}


def ready(job: str, lang: str = "") -> bool:
    """Is it worth offering this extra at all? False means don't show a spinner."""
    _say()
    return bool(usable(job, lang)) and not budget.key_refused()


def watch() -> bool:
    """Check now and every few hours, off the request path. Idempotent."""
    with _LOCK:
        if _STATE["watching"] or CHECK_EVERY_S <= 0:
            return False
        _STATE["watching"] = True
    _say()

    def loop():
        while True:
            try:
                refresh()
            except Exception as ex:
                print("civicmesh_models_check_failed: " + type(ex).__name__, file=sys.stderr, flush=True)
            time.sleep(CHECK_EVERY_S)

    threading.Thread(target=loop, daemon=True, name="cm-models").start()
    return True
