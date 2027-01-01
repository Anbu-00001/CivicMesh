"""byLLM stubs — the pipeline's entire LLM surface: at most ONE call per turn,
and none of them ever waited for.

Everything that can be computed is computed (engine/*.jac). The model is used
only where language is genuinely open-ended:

  understand_message  sync, and only if the operator lets a model read messages:
                      the deterministic parser couldn't route this one. Tight
                      timeout, no retries.
  narrate_turn        async, OFF the critical path: the client already shows the
                      deterministic answer; this adds two sentences that repeat
                      it. Optional: the engine says the same things itself.

Each stub is a typed Meaning-Typed-Programming function (`by <pool>`): the
signature + `sem` strings are the prompt.
"""

import os;
import openai;
import from byllm.lib { Model, ModelPool }

# ---------- no hidden SDK retries ----------
# litellm's NVIDIA NIM provider drops `max_retries` as an unsupported param,
# so every OpenAI SDK client it builds falls back to the SDK default of 2
# retries — a 5 s timeout became 3 × 5 s per model, and a failing endpoint got
# 3 requests per attempt (reproduced against a fake HTTP-500 endpoint: 6
# requests for one 2-model call). Resilience here comes from the model
# fallback chain and walker deadlines, so SDK clients are pinned to 0 retries
# at construction, for every provider, before any pool exists.

"""Wrap an SDK client __init__ so it always gets max_retries=0."""
def _zero_retries(orig: Any) -> Any {
    def init(self: Any, *args: Any, **kwargs: Any) -> None {
        kwargs["max_retries"] = 0;
        orig(self, *args, **kwargs);
    }
    init._civicmesh_zero_retries = True;
    return init;
}

"""Pin OpenAI / AsyncOpenAI (and Azure variants) to zero retries. Idempotent."""
def pin_sdk_retries -> bool {
    for name in ["OpenAI", "AsyncOpenAI", "AzureOpenAI", "AsyncAzureOpenAI"] {
        cls = getattr(openai, name, None);
        if cls is not None and not getattr(cls.__init__, "_civicmesh_zero_retries", False) {
            cls.__init__ = _zero_retries(cls.__init__);
        }
    }
    return True;
}

glob SDK_RETRIES_PINNED: bool = pin_sdk_retries();

# ---------- one model budget for the whole process ----------
# Every litellm call (each model the pool falls back through, each parallel
# translation segment) draws on the same per-minute/hour/day and daily-token
# budget, a concurrency cap and a circuit breaker (cmguard/budget.py). When it
# refuses, the call fails before any network request; narration and
# translation already treat that as "no optional text", and the deterministic
# answer is unaffected.
import from cmguard.budget { install as install_model_budget, BUDGET as MODEL_BUDGET }
glob MODEL_BUDGET_INSTALLED: bool = install_model_budget();

# ---------- which models ----------
# data/models.json lists the tested models, best first; cmguard/models.py skips
# the ones the provider no longer serves and says so. It used to be two names
# written here, and both were retired within a week (2026-11).
# CIVICMESH_LLM_MODELS (comma-separated litellm ids) replaces the list.
import from cmguard.models { pool as model_pool, watch as watch_models }

glob MODELS_WATCHED: bool = watch_models();

def build_pool_models -> list {
    models: list = [];
    for n in model_pool("summary") {
        # litellm finds the other providers' keys by itself.
        models.append(Model(model_name=n, api_key=str(os.environ.get("FEATHERLESS_API_KEY", "")).strip()) if n.startswith("featherless_ai/") else Model(model_name=n));
    }
    return models;
}

"""Litellm ids in fallback order, for telemetry display."""
def pool_model_names -> list {
    return [str(m.model_name) for m in build_pool_models()];
}

# NVIDIA's current models think before they answer unless told not to. Measured
# 2026-12-31 on the same made-up case: 5 to 12 s and often no text at all with
# it on, about 1 s with it off (docs/ENGINE.md). Two sentences need no thinking.
glob NO_THINKING: dict = {"chat_template_kwargs": {"enable_thinking": False}};

"""Belt and braces: also pin max_retries=0 in each deployment's litellm_params.

(Not sufficient on its own for NIM — the provider drops the param; see
pin_sdk_retries above, which is what actually stops the retries.)
"""
def without_sdk_retries(pool: Any) -> Any {
    try {
        for dep in list(pool._router.model_list) {
            dep["litellm_params"]["max_retries"] = 0;
            if str(dep["litellm_params"]["model"]).startswith("nvidia_nim/") {
                dep["litellm_params"]["extra_body"] = dict(NO_THINKING);
            }
        }
    } except Exception as _ex {}
    return pool;
}

# Sync path: the user is waiting (the walker also enforces a 3.5 s deadline).
glob fast_pool = without_sdk_retries(ModelPool(models=build_pool_models(), strategy="fallback", num_retries=0, timeout=5.0));
# Async path: nobody is blocked (the answer is already on screen), but a late
# summary under an answer someone has finished reading is no use either. The
# tested models answer in one to four seconds, so each gets 10 s and all five
# fit inside the gateway's 60 s limit. It was 25 s for gpt-oss-20b and Gemma 4
# on the free tier. CIVICMESH_NARRATE_TIMEOUT_S overrides it.
glob NARRATE_TIMEOUT_S: float = float(os.environ.get("CIVICMESH_NARRATE_TIMEOUT_S", "10") or "10");
glob narrate_pool = without_sdk_retries(ModelPool(models=build_pool_models(), strategy="fallback", num_retries=0, timeout=NARRATE_TIMEOUT_S));

# ---------- types kept for walker interfaces ----------

obj NeedProfile {
    has category: str = "",
        urgency: str = "within_weeks",
        family_size: int = 1,
        income_bracket: str = "",
        location_zip: str = "",
        language: str = "en",
        details: str = "";
}

sem NeedProfile is "Structured snapshot of one user's stated need plus demographic context.";

obj EscalationContext {
    has trigger_reason: str = "",
        profile: NeedProfile = NeedProfile(),
        denial_reasons: list[str] = [],
        urgency_level: str = "within_weeks";
}

sem EscalationContext is "Why escalation fired (no viable program, or every application denied) plus the user's profile.";

# ---------- sync: understand ----------

"""Structured reading of a message the deterministic parser couldn't route."""
obj UnderstoodNeed {
    has category: str = "",
        language: str = "en",
        urgency: str = "within_weeks",
        monthly_income: int = -1,
        household_size: int = 0,
        age: int = 0,
        state: str = "",
        citizenship: str = "",
        english_summary: str = "",
        crisis_risk: bool = False;
}

sem UnderstoodNeed.crisis_risk is "True if the writer may be thinking about suicide, self-harm, or dying, however indirectly: hopelessness, being a burden, saying goodbye, getting a means, or a recent attempt. When unsure, True.";
sem UnderstoodNeed.category is "Primary need. Exactly one of: 'housing', 'food', 'healthcare', 'legal', 'money' (cash aid, unemployment, disability income, child care, tax credits). Empty string only if the message asks for none of these.";
sem UnderstoodNeed.language is "ISO 639-1 code of the language the message is written in (e.g. 'en', 'es', 'vi', 'zh', 'ar').";
sem UnderstoodNeed.urgency is "One of 'immediate' (tonight / danger / no food), 'within_days', 'within_weeks'.";
sem UnderstoodNeed.monthly_income is "Household income per month in USD if stated, else -1. Convert hourly/weekly/yearly amounts to monthly.";
sem UnderstoodNeed.household_size is "People in the household including the writer, 0 if not stated.";
sem UnderstoodNeed.age is "Writer's age in years, 0 if not stated.";
sem UnderstoodNeed.state is "Two-letter US state code if a US place is mentioned, else empty.";
sem UnderstoodNeed.citizenship is "One of 'citizen', 'eligible_immigrant' (green card), 'humanitarian' (refugee, asylee, parolee), 'non_citizen', or '' if not mentioned.";
sem UnderstoodNeed.english_summary is "One short English sentence describing what the person needs.";

"""Read a help request in any language and extract the need and facts that are explicitly stated. Never guess values that are not in the text."""
def understand_message(message: str) -> UnderstoodNeed by fast_pool();

sem understand_message.message is "A person's message to a social-services navigator, in any language.";

# ---------- async: narrate ----------

"""Two or three warm, plain sentences for a person who asked a social-services navigator for help, written only from pre-computed facts: acknowledge the need in one clause, name the first step's program by its full name and what to do, and end with the follow-up question if one is given. The facts are authoritative: add no program, office, eligibility claim, promise, number or phone number that is not in them, and offer nothing yourself. The person's own words are deliberately not provided. No markdown."""
def narrate_turn(language: str, facts: str) -> str by narrate_pool();

sem narrate_turn.language is "Language to write in, as 'Name (code)', e.g. 'English (en)'.";
sem narrate_turn.facts is "Engine output: matched programs, the first step, and the follow-up question. Authoritative.";
