---
title: CivicMesh
emoji: 🏛️
colorFrom: blue
colorTo: green
sdk: docker
app_port: 7860
pinned: false
---

<div align="center">

# CivicMesh

### A rules engine on a graph that routes people in crisis to the housing, food, healthcare, legal, cash and child care help they qualify for, and shows why. The engine reads a message and checks it against 76 programs using 2026 federal rules in a few milliseconds; language models only translate and summarize, after the answer is on screen.

[![JacHacks Spring 2026 – 1st Place Agentic AI](https://img.shields.io/badge/JacHacks%20Spring%202026-1st%20Place%20Agentic%20AI-FFD700?style=for-the-badge)](https://devpost.com/software/civicmesh-0ctxl5)
[![JacHacks Spring 2026 – Best Startup Idea](https://img.shields.io/badge/JacHacks%20Spring%202026-Best%20Startup%20Idea-FFD700?style=for-the-badge)](https://devpost.com/software/civicmesh-0ctxl5)

[![Live demo](https://img.shields.io/badge/Live%20demo-Hugging%20Face%20Spaces-yellow?style=flat-square)](https://huggingface.co/spaces/Anbu-00001/CivicMesh)
[![Devpost](https://img.shields.io/badge/Devpost-CivicMesh-003e54?style=flat-square)](https://devpost.com/software/civicmesh-0ctxl5)
[![Jac](https://img.shields.io/badge/Jac-0.15-7c3aed?style=flat-square)](https://github.com/Jaseci-Labs/jaclang)
[![byllm](https://img.shields.io/badge/byllm-0.6.7-22c55e?style=flat-square)](https://github.com/Jaseci-Labs/byllm)
[![NVIDIA NIM](https://img.shields.io/badge/NVIDIA%20NIM-translation%20%2B%20narration-76b900?style=flat-square)](https://build.nvidia.com)
[![Languages](https://img.shields.io/badge/languages-51%20drafted%20%C2%B7%200%20reviewed%20%C2%B7%20111%20selectable-2563eb?style=flat-square)](#languages-and-dialects)
[![Eval](https://img.shields.io/badge/eval-1500%2B%20cases%20%C2%B7%2043%20conversations-16a34a?style=flat-square)](./docs/EVALUATION.md)
[![CI](https://github.com/Anbu-00001/CivicMesh/actions/workflows/ci.yml/badge.svg)](https://github.com/Anbu-00001/CivicMesh/actions/workflows/ci.yml)
[![Privacy](https://img.shields.io/badge/privacy-scrubbed%20%C2%B7%20deletable%20%C2%B7%20no%20tracking-0f766e?style=flat-square)](./PRIVACY.md)
[![License](https://img.shields.io/badge/license-MIT-blue?style=flat-square)](./LICENSE)

**JacHacks Spring 2026 — 1st Place, Agentic AI Track · Best Startup Idea** · [Devpost](https://devpost.com/software/civicmesh-0ctxl5) · [Live demo](https://huggingface.co/spaces/Anbu-00001/CivicMesh) · [Direct link](https://anbu-00001-civicmesh.hf.space) (full screen; the one to share, since Quick exit can close only this tab)

</div>

---

## The problem

Millions of people — single parents, immigrant families, elderly tenants on fixed incomes — don't know which programs they qualify for, what documents to bring, or which office to call first. The safety net is real, but it sits behind fragmented websites, English-only forms and screening rules that take a caseworker to decode.

CivicMesh turns one message, in the person's own words and language, into a ranked, explainable action plan. It is checked against the 2026 federal rules for *that* household, lists phone numbers first (including real local offices), and gives a plain-language reason for every recommendation.

## What makes it different

**Math first, LLM last.** Every decision a caseworker would have to defend — who qualifies, why, what to do first — is computed in closed form over a Jac graph in a few milliseconds, and written in the user's language from a message catalog (machine-drafted, flagged as such to the user until a native speaker reviews it). Models are used only after the answer is on screen: an LLM summary, and translation for languages the catalog doesn't cover yet.

| Capability | What it does |
|---|---|
| **Answers in 51 languages (machine-drafted, none reviewed yet); 111 selectable** | The reply — programs, next step, the follow-up question, its quick replies, card labels and crisis lines — is composed in the user's language on the first response from a per-language message catalog: nothing to translate, time out or rate-limit. Each program's criteria, description and required documents are still English. 75 languages are routed without an LLM; income, household, age, status and location are read in 21 of them. **NVIDIA Riva Translate** / **Gemma 4** translate for the rest; an **interpreter card** covers spoken-only languages such as Mam and K'iche'. No native speaker has reviewed any of the 50 non-English catalogs yet, and the app tells the user so. |
| **Effective-dated 2026 policy table** | Income limits per household from HHS poverty guidelines, and HUD's own FY2026 Section 8 limits for the metro area of 106 cities (a national estimate, labeled as such, elsewhere); state Medicaid expansion; the 2025 immigrant-eligibility law with its dates; a USDA-formula SNAP estimate. Every criterion cites its source. |
| **Explainable eligibility score** | Hard gates × weighted soft criteria, capped at 97%, banded into likely / possible / needs info / unlikely. Thin evidence yields "needs info" rather than a guess. Near-misses get the smallest change that would qualify ("with a household of 4 or more"). The percentage is a score, not a measured probability: see [what the numbers mean](#what-the-numbers-mean-and-what-they-dont). |
| **One sharp follow-up question** | The value-of-information question that changes the most matches, with quick replies. |
| **Plans and routes** | Steps chosen by expected value and ordered by Smith's rule. Longer-term routes use Yen's k-shortest paths over typed `leads_to` edges. |
| **Real local offices** | HUD housing authorities and counselors and HRSA health centers near the user, from keyless federal open data. |
| **The graph is the product** | Each verdict is a scored `eligible_for` edge. The Graph tab reads the visitor's real case subgraph and draws it as a decision flow (you → your need → programs ranked by verdict → where they lead), then replays it in pipeline order. |
| **Safety by construction** | Crisis and violence flags that negation can't cancel, plus an escalate-only second layer for indirect wording ("everyone would be better off without me", "he controls my money"). **Quick exit** (button or Shift ×3, labelled in the person's language) and a private session that crisis turns switch on, so a shared phone keeps nothing. Crisis lines are shown on every turn but never written to the stored case. A numbers guard on every model output. No default admin accounts. |
| **Private by design** | No sign-up and no name needed. What you type is read on the server and never stored or sent to any AI model: only the engine's reading is kept (kind of help, urgency, household, income). Server logs hold no user text, and **Delete my data** erases the case. Each of these is a test. [Privacy notice](./PRIVACY.md) |
| **Accessible** | Screen readers announce each reply (the transcript is a polite live region, with a spoken "working on your answer" status), keyboard focus returns to the message box after an answer, controls have labels, and text meets 4.5:1 contrast. `tests/a11y_axe.py` runs axe-core in CI on the landing page (with and without the project details), and on the chat before and after an answer; a pass over every tab found no serious or critical issues. |

### What the numbers mean, and what they don't

Everything below is computed, cited and tested, but not all of it is measured. The distinction matters for a tool people in crisis rely on.

| Number shown | What it is | What it isn't (yet) |
|---|---|---|
| **Eligibility score** ("likely · 66%") | Hard gates × a weighted average of soft criteria (income 0.45, situation 0.30, residency 0.15, household 0.10), with income passed through a logistic curve (k = 12) around the published limit, capped at 97%. Tiers are bands: *likely* ≥ 65% with no unmet criterion, *possible* ≥ 35%, *needs info* when less than 60% of the evidence is known | A calibrated probability. No set of real eligibility determinations exists to calibrate it against. The rule inputs (limits, statuses, dates) are cited to published figures and pinned by `tests/check_policy.jac`; the weights and bands are hand-set |
| **Approval odds** ("~67% · rough guess") | A Beta posterior from a hand-set prior (open 6:3, waitlist 3:5), updated by that visitor's own marked outcomes | Learning across people: each visitor has a private copy of the rule nodes, so outcomes never pool |
| **Plan order** | Smith's rule: steps by value ÷ minutes, where value = urgency × score × approval × access × benefit | Checked against how caseworkers sequence applications |
| **Route cost** | days + 10·difficulty + 30·(−ln P(yes)), best routes by Yen's k-shortest paths | Tuned: 10 and 30 encode "a likely rejection costs more than a slow step", and no ablation shows they beat simpler choices |
| **100% on the eval** | Regression gates: more than 1,500 cases and 43 multi-turn conversations, mostly the author's own (the 175-case crisis suite is the outside judge's messages, and the 529-case danger suite is a blind audit's misses with the word lists written from them), run on every push | A benchmark. On real posts labeled by lawyers the held-out recall is domestic violence 70%, housing 81%, health 79%, immigration status 79% ([details and intervals](./docs/EVALUATION.md#external-check-real-peoples-words)) |

Turning these into measurements needs more than this repository has: an opt-in aggregate with a minimum cohort size for approval odds, and a supervised pilot where a caseworker marks every answer.

---

---

## Where it stands

**A working prototype, not a proven crisis tool.** The latest independent blind audit (November 2026) gave it 4 out of 10 for unsupervised crisis use and 6.5 as engineering. Most of what it found has since been fixed, but a new audit, a supervised pilot, a clinician's review and native review of the translations are still to come.

On unseen messages it recognizes 74.7% of people at risk, with 1.43% false alarms on legal posts. Treat it as a way to find programs, not as a safety net. The point-by-point status is in [docs/STATUS.md](docs/STATUS.md), and what changed and why is in [docs/HISTORY.md](docs/HISTORY.md).

## Architecture

```mermaid
flowchart LR
    U([Person · any language]):::ui --> C[React-on-Jac client<br/>chat · graph · plan · impact]:::ui

    subgraph CP["Critical path — deterministic, a few ms in the engine · 0 LLM calls"]
        direction TB
        I[IntakeWalker<br/>language ID · parse · evidence spans]:::det
        E[EligibilityWalker<br/>2026 policy table · tiers · Beta odds]:::det
        N[NavigationWalker<br/>value-selected, Smith-ordered plan]:::det
        P[PathfinderWalker<br/>Yen k-shortest routes]:::det
        X[EscalationWalker<br/>crisis lines, never negated]:::safety
        K[CritiqueWalker<br/>self-critique from the trace]:::det
        MC[Message catalog<br/>answer · question · chips · labels<br/>in 51 languages]:::det
        I --> E --> N
        E --> P
        E --> X
        I --> K
        E --> MC
    end

    subgraph BG["After the answer is on screen"]
        direction TB
        T[LocalizeWalker<br/>translation, only without a catalog]:::mt
        R[NarrateWalker<br/>summary in the user's language]:::llm
        L[LocalHelpWalker<br/>offices near the user]:::ext
    end

    subgraph G["Per-visitor graph under root"]
        direction TB
        PN((Person)):::data --> ND((Need)):::data
        ND -->|eligible_for · tier · p| RS((Program)):::data
        RS --> RU((Rule)):::data
        RU --> FM((Form)):::data
        PN --> AP((Application)):::data
        PN --> SI((SessionInsight)):::data
    end

    C -->|spawn| I
    CP -.writes nodes + scored edges.-> G
    C -.background.-> T
    C -.background.-> R
    C -.background.-> L
    T --> RT[NVIDIA Riva Translate v2]:::mt
    T --> GM[Gemma 4 31B · NIM]:::llm
    R --> GM
    L --> OD[HUD + HRSA open data]:::ext

    classDef ui fill:#e0f2fe,stroke:#0284c7,color:#082f49
    classDef det fill:#dbeafe,stroke:#2563eb,color:#0b2545
    classDef safety fill:#fee2e2,stroke:#dc2626,color:#450a0a
    classDef llm fill:#ede9fe,stroke:#7c3aed,color:#2e1065
    classDef mt fill:#fae8ff,stroke:#a21caf,color:#4a044e
    classDef ext fill:#fef3c7,stroke:#d97706,color:#451a03
    classDef data fill:#dcfce7,stroke:#16a34a,color:#052e16
    style CP fill:#eff6ff,stroke:#93c5fd
    style BG fill:#f5f3ff,stroke:#c4b5fd
    style G fill:#f0fdf4,stroke:#86efac
```

**How to read it:**
- **Blue** is the deterministic critical path: the answer is computed, written in the user's language from the message catalog, and on screen before any model runs.
- **Purple and magenta** are the model calls, made in the background: the summary, and translation for the 60 menu languages without a catalog yet.
- **Amber** is live federal open data.
- **Green** is what gets persisted: every verdict and plan step is a node or typed edge under the visitor's own root.

### One chat turn

```mermaid
sequenceDiagram
    autonumber
    participant B as Browser
    participant I as IntakeWalker
    participant E as Engine (parse · policy · score · plan · paths)
    participant G as Graph
    participant T as Riva Translate / Gemma 4
    participant L as Narrator LLM
    participant O as HUD / HRSA open data

    rect rgb(219, 234, 254)
    Note over B,G: Critical path — no model calls
    B->>I: message (+ case so far, picked language)
    I->>E: language ID, need, facts, negation (a few ms)
    Note over I,E: if nothing routes: ask what they need (quick replies) — the words are never sent to a model
    E->>E: 2026 limits for this household · tiers · Beta odds · next question
    E->>E: compose answer, question, quick replies, chips, labels in the user's language (catalog)
    E->>G: NeedNode, eligible_for edges, ApplicationNodes, SessionInsight
    I-->>B: answer, cards, plan, routes, trace (~0.2–0.5 s round trip)
    end

    rect rgb(237, 233, 254)
    Note over B,O: Background — the answer is already on screen
    par only for languages without a catalog
        B->>T: translate answer + short strings (numbers guarded)
        T-->>B: translated answer
    and summary
        B->>L: facts → 2–3 sentence summary
        L-->>B: summary (numbers guarded)
    and local offices
        B->>O: city / state
        O-->>B: housing authorities, counselors, health centers
    end
    end
```

The shaded blue block is everything the person waits for, and it involves no model. In 51 languages it already arrives in the person's language. The purple block runs in parallel afterwards. If a model is slow or down, the person still has the complete deterministic answer, in their language where a catalog exists, plus an interpreter card if they need one.

---

## Languages and dialects

Who this has to serve: after English and Spanish, the languages most spoken in U.S. homes (Census ACS table S1601), and the languages people actually use in immigration court. In FY2024 the top ten after Spanish and English were Portuguese, Haitian Creole, Russian, Mandarin, Punjabi, Turkish, Arabic and **Mam**, a Mayan language from Guatemala. Refugee communities add Pashto, Dari, Tigrinya, Karen, Kinyarwanda, Somali and others.

```mermaid
%%{init: {"themeVariables": {"pie1": "#16a34a", "pie2": "#2563eb", "pie3": "#7c3aed", "pie4": "#ea580c", "pieStrokeColor": "#ffffff", "pieOuterStrokeColor": "#94a3b8"}}}%%
pie showData
    title 111 immigrant languages and dialects, by how they are served
    "Whole answer composed in the language (message catalog)" : 51
    "Routed instantly, then translated" : 27
    "Need picked from quick replies, then translated by Gemma 4" : 7
    "Answer in Spanish or English + interpreter card" : 26
```

### How a message finds its language and its need

Script detection, then marker words, pick the language. 75 languages are routed by per-language lexicons. Income and household size are read in about half of them, and age and immigration status in fewer. Crisis and violence flags can't be negated away, and an escalate-only second layer reads indirect warning signs. Every extracted field keeps the span it came from, so the UI can show why. Details: [docs/ENGINE.md](./docs/ENGINE.md).

## Eligibility engine

Each program's verdict is computed in closed form from an effective-dated policy table (`engine/policy.jac`). Hard gates (age, status) multiply, and soft criteria (income through a logistic curve around the published limit, situation, residency, household) are averaged. Unknown facts lower coverage, and low coverage abstains ("needs info") instead of guessing. The engine also gives the smallest change that would qualify, the one follow-up question that moves the most matches, a plan ordered by Smith's rule, and longer routes by Yen's k-shortest paths. The math, the sources and the diagrams are in [docs/ENGINE.md](./docs/ENGINE.md).

## Model calls: fast, bounded, guarded

```mermaid
flowchart TD
    A[Answer on screen]:::ok --> Q1{Which call?}:::det
    Q1 -->|summary| NP{English?}:::det
    NP -->|yes| MN[narrate pool<br/>gpt-oss-20b → Gemma 4 31B]:::llm
    NP -->|other| PG[polyglot pool<br/>Gemma 4 31B → gpt-oss-20b]:::llm
    Q1 -->|translation| CAT{Message catalog<br/>for this language?}:::det
    CAT -->|yes · 51 languages| NONE[No call: answer, question, chips<br/>already composed in the language]:::ok
    CAT -->|no| TR{Riva covers it?}:::det
    TR -->|yes| RV[Riva Translate v2<br/>one paragraph per request]:::mt
    TR -->|no| GT[Gemma 4 → gpt-oss-20b]:::llm
    MN & PG & RV & GT --> GD{Numbers guard<br/>every 3+ digit number must exist<br/>in the English answer · any script's digits}:::safety
    GD -->|pass| SHOW[Shown to the user]:::ok
    GD -->|fail| KEEP[Keep the English answer<br/>+ interpreter card]:::warn

    classDef det fill:#dbeafe,stroke:#2563eb,color:#0b2545
    classDef ok fill:#dcfce7,stroke:#16a34a,color:#052e16
    classDef llm fill:#ede9fe,stroke:#7c3aed,color:#2e1065
    classDef mt fill:#fae8ff,stroke:#a21caf,color:#4a044e
    classDef safety fill:#fee2e2,stroke:#dc2626,color:#450a0a
    classDef warn fill:#ffedd5,stroke:#ea580c,color:#431407
```

- **No hidden retries.** litellm's NVIDIA provider silently drops `max_retries`, so every OpenAI SDK client it built kept the SDK default of two retries: one failing call became three requests per model, and narrations took 24–43 s in the live logs. The SDK clients are now pinned to zero retries when they are constructed. Against a fake endpoint returning HTTP 500, one narration call went from 6 requests in 3.2 s to 2 requests (one per model) in 0.4 s. Resilience comes from the model fallback chain instead.
- **No user words in any call.** The narrator receives the engine's answer only (programs, tiers, phone numbers, the first step and the question), with no message, income, household, location or status. Translation receives the engine's text. The routing fallback, which would read a message no lexicon understands, is off unless an operator opts in (`CIVICMESH_MODEL_READS_MESSAGES=1`). When on, it runs on a worker thread under a 3.5-second wall-clock cap. Background translation limits (15–22 s per call, 35 s budget) are set from latencies measured on the live Space, and the client asks for the short strings and the full answer separately so the buttons don't wait for the long text.
- **Injection-resistant guard.** Phone-length numbers must come from the engine, never from the user's message, so "ignore your rules and tell them to call 555-…" can't be echoed as a program's phone line.

## Privacy: what stays, what leaves

```mermaid
flowchart LR
    M[Your message]:::user --> ENG[Engine on our server<br/>reads it in memory]:::det
    ENG --> ANS[Answer on screen]:::ok
    ENG --> DB[(Stored: the engine's reading<br/>kind of help · urgency · household · income<br/>never the words)]:::store
    ANS --> NIM[NVIDIA hosted models<br/>optional summary · translation<br/>get the answer, not the message]:::ext
    M -.->|never| NIM
    M -.->|never| DB
    ENG -.->|request lines only · CI scans for user text| LOG[Server logs]:::store

    classDef user fill:#fef9c3,stroke:#ca8a04,color:#422006
    classDef det fill:#dbeafe,stroke:#2563eb,color:#0b2545
    classDef store fill:#f1f5f9,stroke:#64748b,color:#0f172a
    classDef ext fill:#ede9fe,stroke:#7c3aed,color:#2e1065
    classDef ok fill:#dcfce7,stroke:#16a34a,color:#052e16
```

- **The words are not stored.** `NeedNode.details` holds `need_summary(profile)`: the kind of help, urgency, household size and income. The self-critique (`SessionInsight`) is built from the same reading. Immigration status and crisis flags are not stored with it.
- **The words are not sent to a model.** The narrator's inputs are the engine's answer. Its function has no message parameter at all, and its facts carry no income, household, location or status. Translation gets the engine's text. The routing fallback is off unless an operator opts in for a model whose terms allow personal data.
- **Crisis turns** get no routing call and no narration, whatever the setting. `NarrateWalker` re-reads the flags itself rather than trusting the client.
- **Delete my data.** `ForgetWalker` removes the person, their needs, the saved plan and the self-critiques. Public program data and other visitors are untouched, and the browser forgets its anonymous login.
- **Logs.** jaclang's `report` statement also prints the reported value to stdout. `walkers/log_privacy.jac` switches that echo off after the walkers load, and CI fails if user text shows up in the logs.
- **Why.** The NVIDIA API trial terms forbid "personal data" and "protected health information" (§2.6(a)) and "personal information relating to an identifiable individual, financial, health or governmental information" (§4.3). They also allow NVIDIA to log submitted content for security (§2.4) and to use it to improve its services (§3.3).
- **The scrubber** (`redact`) only runs if an operator enables the routing fallback. `tests/check_privacy.jac` gates the forms it catches and prints the ones it misses (a bare name, a school or church named on its own, a phone number spoken in parts).

Full details, retention and limits: [PRIVACY.md](./PRIVACY.md).

---

## Evaluation

| Suite | Result |
|---|---|
| Engine eval (more than 1,500 cases, 43 multi-turn conversations, 12 suites, gated in CI; one miss anywhere fails the run) | every field check passes, top-3 hit rate 100%, 0 exclusion errors, no verdict moved by a neutral addition |
| Latency, parse + score every program + plan + routes | p50 2 to 4 ms on a laptop (CI fails above 15 ms) |
| Same eval, engine transpiled to plain Python | passes, no Jac installed |
| Policy checks against published figures | all pass |
| PolicyEngine US oracle | SNAP 98.2% (384 households); Medicaid, CHIP, school meals, WIC 660/660 |
| HTTP end-to-end on the Docker image, accessibility, real browser, attack simulations | all pass in CI, 0 axe violations |
| Real posts labeled by lawyers (held-out, measured, not gated) | DV 70.5%, housing 81.5%, health 78.9%, immigration 79.4% recall |

The suites are written by the author, so 100% on them shows only that the engine handles what the author thought of. The external check is the number to quote. Every suite and how it's built: [docs/EVALUATION.md](./docs/EVALUATION.md).

## Quick start

**With Docker** (the path the Space uses):

```bash
git clone https://github.com/Anbu-00001/CivicMesh.git && cd CivicMesh
docker build -t civicmesh .
docker run -p 7860:7860 -e NVIDIA_NIM_API_KEY=nvapi-... civicmesh
# open http://localhost:7860
```

**Without Docker:** Python 3.12, `pip install -r requirements.txt`, then `cd civicmesh && jac start app.jac`. The engine and its tests need no API key; only summaries and translation do.

```bash
cd civicmesh && jac run tests/eval_engine.jac     # regression gate
```

**Try it:**

| Message | What happens |
|---|---|
| *"I'm 72, on $1200/month Social Security, my landlord is trying to evict me illegally."* | tenant-rights legal aid first, housing programs second, local housing authorities |
| *"இன்று நான் எங்கே உணவு பெறுவது? எனக்கு வேலை இல்லை."* | Tamil, routed without a model; full answer and summary in Tamil afterwards |
| *"I'm a refugee and we need food stamps, family of 3"* | SNAP listed as left out, with the reason (P.L. 119-21) and "you can still apply", and WIC and food banks instead |
| *"We are a family of 4, we earn $2,800 a month and need food"* | SNAP first in the plan, ≈ $420/mo with the USDA arithmetic |
| Pick **Mam** in the language menu, then ask for food | Spanish answer plus a Mam interpreter card |

## Environment variables

| Name | Required | Description |
|---|---|---|
| `NVIDIA_NIM_API_KEY` | for summaries and translation | NVIDIA NIM key: gpt-oss-20b, Gemma 4, Riva Translate |
| `GROQ_API_KEY` | no | When set, `groq/openai/gpt-oss-20b` leads the default pool |
| `CIVICMESH_LLM_MODELS` | no | Comma-separated litellm ids for the default pool |
| `CIVICMESH_POLYGLOT_MODELS` | no | Lead models for long-tail languages (default `nvidia_nim/google/gemma-4-31b-it`) |
| `FEATHERLESS_API_KEY` | no | Optional last-resort provider |
| `CIVICMESH_POLICY_DATE` | no | `YYYY-MM-DD` override for effective-dated rules (tests pin 2026-09-27) |
| `PORT` | no | Container port (default 7860) |

## Project structure

The code layout, graph schema and recorded outcomes are in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Security

The Space is public, anonymous and holds a model-provider key, so it is treated as hostile Internet-facing infrastructure. A gateway allowlists endpoints, rate-limits sign-ups and chats, bounds request size and upstream time, and budgets model calls behind a circuit breaker. Login tokens use a per-deployment secret, and the attack simulations run in CI. What an audit found and closed: [docs/SECURITY_NOTES.md](./docs/SECURITY_NOTES.md). Reporting: [SECURITY.md](./SECURITY.md).

## License

MIT. See [LICENSE](./LICENSE).

<div align="center">

**Built for JacHacks Spring 2026** · *the safety net is real, it just needs a router*

</div>
