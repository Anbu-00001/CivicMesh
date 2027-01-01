# How the engine works

The parser, the eligibility engine and the graph, in detail. The README has the summary.

## How a message finds its language and its need

```mermaid
flowchart TD
    M[Message]:::io --> S{Non-Latin script?}:::det
    S -->|yes| SS[Script names the language<br/>split shared scripts by letters only one language uses<br/>Sorani ڕ ڵ · Pashto ټ ښ · Urdu ٹ ے · Kazakh қ · Serbian ђ<br/>written Cantonese 係 冇 · Tigrinya ኣነ · Karen letters]:::det
    S -->|no| LM{Latin script}:::det
    LM --> MY{Glottal apostrophes?<br/>tz' k' q' b'}:::det
    MY -->|yes| MAYAN[Mayan language]:::human
    MY -->|no| MK[Distinctive words + letters<br/>Romanian ș ț · Hausa ƙ ɗ · Yoruba ṣ ẹ<br/>Vietnamese ơ ư đ · one stray word is not evidence]:::det
    SS --> RT
    MK --> RT[Per-language lexicon<br/>negation · possession · need focus<br/>weak home words · crisis flags never negated]:::det
    RT --> Q{Need found?}:::det
    Q -->|yes| ANS[Deterministic answer]:::ok
    Q -->|no| ASK[Ask: what do you need help with?<br/>+ four quick replies<br/>the words are not sent to a model]:::ok
    ASK -.->|only if an operator opts in| LLM[Routing model · 3.5 s cap]:::llm
    ANS --> TIER{Support tier}:::det
    TIER -->|message catalog · 69| NATIVE[Composed in the language:<br/>answer · question · quick replies<br/>chips · labels · crisis lines]:::ok
    TIER -->|no catalog yet · 16| CARD2[Answer in English<br/>+ interpreter card]:::human
    TIER -->|spoken-only| CARD[Answer in Spanish / English<br/>+ interpreter card]:::human
    MAYAN --> CARD

    classDef io fill:#e0f2fe,stroke:#0284c7,color:#082f49
    classDef det fill:#dbeafe,stroke:#2563eb,color:#0b2545
    classDef ok fill:#dcfce7,stroke:#16a34a,color:#052e16
    classDef llm fill:#ede9fe,stroke:#7c3aed,color:#2e1065
    classDef mt fill:#fae8ff,stroke:#a21caf,color:#4a044e
    classDef human fill:#ffedd5,stroke:#ea580c,color:#431407
```

| Tier | Languages | What happens |
|---|---|---|
| **Native** | **69** with a message catalog: English, Spanish, Chinese (Simplified), Cantonese (Traditional), Vietnamese, Korean, Tagalog, Russian, Ukrainian, Arabic, Persian, Haitian Creole, Portuguese, French, Polish, Hindi, Urdu, Bengali, Punjabi, Gujarati, Telugu, Tamil, Malayalam, Nepali, Japanese, Khmer, Hmong, Somali, Amharic, Tigrinya, Burmese, Thai, Lao, German, Italian, Greek, Armenian, Romanian, Turkish, Indonesian, Swahili, Pashto, Bosnian/Croatian/Serbian, Dutch, Czech, Slovak, Hungarian, Bulgarian, Lithuanian, Latvian, Albanian, Hebrew, Yiddish, Macedonian, Belarusian, Georgian, Kazakh, Kyrgyz, Uzbek, Tajik, Mongolian, Marathi, Kannada, Sinhala, Malay, Hindi in Latin letters, Cebuano, Yoruba, Central Kurdish (Sorani) | The first response is entirely in the language: the answer, plan steps, follow-up question, quick replies, chips, card labels and crisis lines |
| **Instant** | **75**: English, Spanish, Chinese (Mandarin and written Cantonese), Tagalog, Cebuano, Ilocano, Vietnamese, Arabic, French, Haitian Creole, Korean, Russian, Ukrainian, Portuguese, Cape Verdean Creole, German, Italian, Polish, Hindi, Urdu, Punjabi, Bengali, Gujarati, Telugu, Tamil, Malayalam, Kannada, Marathi, Nepali, Persian (Farsi/Dari), Pashto, Kurdish (Sorani and Kurmanji), Turkish, Hebrew, Yiddish, Greek, Armenian, Georgian, Romanian, Albanian, Bosnian/Croatian/Serbian (both scripts), Bulgarian, Czech, Slovak, Hungarian, Dutch, Kazakh, Uzbek, Mongolian, Japanese, Thai, Lao, Khmer, Burmese, Hmong, Indonesian, Amharic, Tigrinya, Oromo, Somali, Swahili, Kinyarwanda/Kirundi, Lingala, Yoruba, Igbo, Hausa, Twi, Wolof, Fula, Samoan, Tongan, Jamaican Patois, Quechua; plus romanized Hindi and Tamil | Language and need identified in a few milliseconds, with the user's own words highlighted |
| **English for now** | **16** without a catalog: Oromo, Kinyarwanda, Hausa, Igbo, Lingala, Ilocano, Samoan, Tongan, Twi, Wolof, Fula, Karen, Kurmanji Kurdish, Cape Verdean Creole, Jamaican Patois and Tamil in Latin letters | The answer in English, a line saying so, and an interpreter card that is already open. Ten had a draft that failed the check below; for six the drafting model said it couldn't write one. An operator who has a translation model they trust can name it in `CIVICMESH_POLYGLOT_MODELS`, and it then translates after the answer is on screen |
| **Interpreter card** | **26** mostly spoken languages without reliable machine translation today: Mam, K'iche', Q'anjob'al, Q'eqchi', Kaqchikel, Akateko, Chuj, Ixil, Mixtec, Zapotec, Triqui, Nahuatl, Purépecha, Tseltal/Tsotsil, Garifuna, Quechua, Dinka, Nuer, Chuukese, Marshallese, Chamorro, Chin, Kachin, Bambara, Ewe, and "Mayan language (unspecified)" | The answer comes in the language most speakers also use (Spanish for Mesoamerican languages), plus a card to show staff: *"I speak Mam. Please get me a free Mam interpreter."* |

A picker in the chat header lists all 111 languages by their own names, for when detection guesses wrong or the language is spoken rather than written.

**Why a catalog instead of translating at runtime.** The first version translated the question, the chips and the full answer with Riva and Gemma after the answer appeared. On the live Space (NVIDIA NIM free tier: 40 requests a minute, shared GPUs) four parallel Riva calls all timed out at 9 s, the full-answer Gemma call timed out, and the follow-up strings arrived 18 s after the answer, so for that long a Chinese speaker saw English buttons. Everything the engine says is a template filled with facts, so the templates are translated once and composed at request time, the way software localization is normally done. This also follows federal guidance to have vital machine-translated content reviewed by people: the catalog is data a native speaker can read and correct.

- **One file per language** (`data/i18n/<code>.json`: questions, quick replies, chips, answer sentences, plan phrases, card labels and crisis lines). English is the source; every file is machine-drafted and marked for native review in its `_meta`.
- **Checked in CI** (`tests/check_messages.jac`): every key present, identical `{placeholders}`, identical numbers (`$1,000`, `5`, `211`, `24/7`), identical bold markers, and a round trip — the language detector must read each catalog's own questions as that language. That check found three detector bugs (French and Italian read as Spanish, Bosnian read as Vietnamese through the shared letter đ).
- **Plural-safe phrasing** where grammar needs it ("Найдено программ …: **3**"), so no plural rules are needed at runtime.
- **Chips and quick replies** show the catalog label but send the English payload the engine parses, with the case language pinned. Tapping one continues the same case in the same language.
- **Right-to-left scripts** get phone numbers wrapped in a left-to-right isolate, so "1-800-221-5689" is not reordered into "5689-221-800-1" in Arabic, Persian, Urdu or Pashto.
- **Crisis lines** are composed too, and for 988 and the domestic-violence hotline they add "interpreters are free: say *Chinese (Mandarin)* when someone answers" — both lines interpret 200+ languages.
- **A draft has to survive being read back.** For the 18 languages added in December 2026, one model wrote the draft and another, shown only the draft, put it back into English. A safety line that came back with a different meaning was reworded and read again by a model that hadn't seen it, and a language that still had a wrong one was left out: Hausa read back "First, your health", and Kinyarwanda a clinic "that pays according to income". This catches gross mistakes. It is machines checking machines, not a native review.

**Facts in the user's language.** Routing was multilingual, but income, household size, age, status and location were read with English and Spanish patterns only. A Chinese speaker who wrote "我住在休斯顿，每月收入1500美元，家里3个人" had the need routed and was then asked where they live. `engine/facts_i18n.jac` reads the same facts beyond English and Spanish: income and household size in about half the routed languages, age and status in fewer.

| Fact | How | Traps handled |
|---|---|---|
| Income | currency words (美元, 달러, đô, доллар, دولار, डॉलर …), pay-period words, income cues | "rent is $1,200" is not income; 万 / 만 multipliers; hourly and weekly pay; Arabic-Indic, Persian and full-width digits |
| Household | counts of people and children, with number words (两, 세, трое, dalawa …) | an abusive partner is not counted in the household; "2 children" ≠ "2 people" |
| Age | "I am N" phrasings (72岁, 75세, мне 68, मेरी उम्र 70) | a child's age ("我儿子5岁") is not the user's |
| Status | most specific rule first | "不是公民", "영주권이 없어요", "لست مواطن" read as *not* a citizen; asylum *seekers* vs granted asylum |
| Location | US city and state names in other scripts (休斯顿, 뉴욕, ديربورن, ਫਰਿਜ਼ਨੋ …) and Latin names inside other scripts ("我住在Houston") | Tamil case endings ("டல்லாஸில்") |

**Meaning, not keywords:**
- **Negation and possession cancel a keyword:** "we're not homeless", "I don't need a lawyer", "we have food", "no necesito comida", "我不需要食物", "खाना नहीं चाहिए".
- **Lacking something stays a need:** "no food", "haven't eaten", "no tengo casa", "我没有食物". "…but they ran out" undoes possession.
- **What the person asks for outweighs context:** "the shelter gave us a bed, now I need a doctor" routes to healthcare.
- **Generic "home" words are weak evidence** (घर, வீடு, بيت, bahay, ile, wasi), so "no food at home" stays food.

**What the hosted models are for.** One thing: an optional two- or three-sentence summary under an English answer. Three have been retired under us (Mistral-Nemotron, then gpt-oss-20b on 2026-11-18 and Gemma 4 on 2026-11-24), so none is allowed to carry anything a person needs. Tested on 2026-12-31 with made-up cases, thinking switched off (with it on they took 5 to 12 s and often returned nothing):

| Model | Role here | Median, slowest |
|---|---|---|
| Message catalog (data/i18n) | The whole answer in 69 languages, and in English for the rest. No model | none |
| Nemotron 3.5 Super VL 120B, 3 Ultra 550B, 3 Nano Omni 30B, 3.5 Lightning 30B (NVIDIA) | The summary, in this order. All four got 11 of 11 summaries through the guards | 0.9 to 1.2 s, 4.3 s |
| gpt-oss-20b on Groq | The summary, first, when an operator sets `GROQ_API_KEY`. Not run here | not measured |

Reading the output by hand mattered more than the automatic score. A model that passed all 28 checks told a Tagalog speaker to call an agency in the Philippines, a Korean summary said immigration status isn't important, and with no program to offer all four invented an "Emergency Assistance Program". So summaries are English only, need a first step from the engine, and are dropped unless they name it. The largest of them, asked to put our lines in the smaller languages back into English, got about a fifth of the words right in Oromo and a third in Hausa and Kinyarwanda, which is why none of them translates either. Meta's NLLB-200 covers 202 languages but is licensed for non-commercial use only (CC-BY-NC).

**Interpreter rights.** The March 2025 order naming English the official language (EO 14224) revoked the older federal language-access order (EO 13166), but not the laws:
- Title VI of the Civil Rights Act, with *Lau v. Nichols*, bars national-origin discrimination, including language, in federally funded programs.
- SNAP rules require bilingual staff or interpreters where many households speak a language (7 CFR 272.4(b)).
- ACA §1557 requires free interpreters in health programs.

The card says this plainly and adds "call 211 and ask for a ___ interpreter."

---


## Eligibility engine

```mermaid
flowchart TD
    F[Facts from the message<br/>income · household · age<br/>state · status · situation]:::det --> PT
    subgraph PT["policy.jac — effective-dated 2026 rules"]
        direction LR
        FPL[HHS poverty guideline<br/>$15,960 + $5,680 per person<br/>AK · HI tables]:::pol
        AMI[HUD FY2026 income limits<br/>by metro area for 106 cities<br/>national estimate elsewhere]:::pol
        MED[Medicaid expansion by state]:::pol
        IMM[P.L. 119-21 immigrant rules<br/>SNAP 2025-07-04 · Medicaid 2026-10-01]:::pol
    end
    PT --> CR[Per-program criteria<br/>met · unmet · unknown + reason + source]:::det
    CR --> SC["p = hard gates × weighted soft score<br/>logistic income curve · capped at 97%"]:::det
    SC --> TI{Tier from score bands}:::det
    TI --> LI[likely]:::ok
    TI --> PO[possible]:::ok
    TI --> NI[needs info]:::warn
    TI --> UN[unlikely + smallest fix]:::warn
    SC --> RK[Rank = p × capacity × fit × value<br/>SNAP ranked by its estimated $/month]:::det
    RK --> PL[Plan: pick top steps by value,<br/>order by Smith's rule]:::ok
    CR --> VQ[Value-of-information question]:::ok

    classDef det fill:#dbeafe,stroke:#2563eb,color:#0b2545
    classDef pol fill:#fef3c7,stroke:#d97706,color:#451a03
    classDef ok fill:#dcfce7,stroke:#16a34a,color:#052e16
    classDef warn fill:#ffedd5,stroke:#ea580c,color:#431407
    style PT fill:#fffbeb,stroke:#fcd34d
```

**How to read it:**
- **Amber** is the policy data: numbers with effective dates and sources, kept separate from the scoring code.
- **Blue** is the arithmetic: each program's criteria become an eligibility probability and a ranking.
- **Green and orange** are what the person sees: a tier, a reason, a plan, and one question.

| Rule | Value | Source |
|---|---|---|
| Poverty guideline | $15,960 + $5,680 per person (AK $19,950 + $7,100 · HI $18,360 + $6,530) | HHS 2026 poverty guidelines, Federal Register 2026-01-15 |
| Area median income | U.S. median family income $106,800; size factors 70/80/90/100/108/116/124/132% | HUD FY2026 Section 8 income limits (effective 2026-05-01) |
| Program limits | SNAP 130% · WIC 185% · school meals 130/185% · CSFP 150% · LIHEAP 150% · Medicaid expansion 138% · LSC legal aid 125% · Section 8 50% AMI · public housing 80% AMI | program rules; locally set limits labelled "typical" |
| Medicaid expansion | Not expanded: AL FL GA KS MS SC TN TX WI WY (WI covers adults to 100%). In those states childless adults are blocked, with the reason: Marketplace subsidies start at 100% of poverty, so below that a health center is the fallback. Georgia is the exception: Pathways covers adults 19–64 to 100% with 80 hours a month or an exemption, so the card says "needs info" and names it | KFF, Status of State Medicaid Expansion Decisions; CMS renewal letter to Georgia, 2026-12-21 |
| Medicaid at 65 and over, or with a disability | Each state's own line, 60% (Alaska) to 138% (California, New York) of poverty for one person, and whether medical bills can bring someone under it. With a disability and under 65, expansion states use 138% | MACPAC MACStats, Exhibit 37 (December 2026) |
| Marketplace savings | 100% to 400% of poverty. Under 100% the card says where savings start and is not a match | 26 CFR 1.36B-2(b)(1) |
| EITC | A yes up to $51,593 with children and $19,540 without; a question between that and the highest limit ($70,244 and $26,820, filing jointly), because the number of children and the filing status aren't known; a no above it. $0 or benefits alone is a question too: it takes income from work | IRS Rev. Proc. 2025-32 |
| Limits set locally ("typical") | A little over stays "possible"; more than twice over is a no | the program's own rules |
| Immigrant eligibility | SNAP: citizens, green-card holders, Cuban/Haitian entrants, COFA citizens (refugees, asylees and parolees out since 2025-07-04). Medicaid/CHIP: the same from 2026-10-01; the card warns before that date and flips after it | P.L. 119-21 §10108, §71109; USDA/FNS memo 2025-12-09 |
| SNAP estimate | max allotment − 30% of net income (20% deduction on earnings only, not Social Security or pensions; standard deduction). The gross limit is the state's, 130% to 200% of poverty (broad-based categorical eligibility); under it most states drop the net test and don't count savings (five keep the net test; Arkansas, Louisiana, Nebraska and Texas limit savings); over it only a household with someone 60+ or disabled can qualify, and the card says so instead of "possible". State minimums: NJ $95, DC $30, MD $40 at 62+. FY2027 from 2026-10-01: max $1,023 for 4, minimum $25 | USDA SNAP FY2027 COLA memo (2026-08-21); USDA BBCE state chart (updated 2026-11-18) |
| Work rules (notes, not scored) | SNAP: adults 18–64 without a child under 14 get 3 months in 3 years unless working 80 h/month or exempt. Medicaid expansion adults 19–64: 80 h/month of work, school or volunteering, by state. A parent is told what changes once the youngest child is 14. 31 states, counting D.C., won't end coverage over it before 2027-07-01, and the note says that first; Alaska starts 2027-07-01; the other expansion states enforce it from 2027-01-01 or earlier | P.L. 119-21 §10102, §71119; KFF state data, 2026-12-21 |
| Seasonal | Summer Food Service Program runs June–August | USDA SFSP |

Unknown household size? The limit is shown for one person with the per-person increment. A household that might qualify gets "needs info", not a no. An income over the line for eight people is a no that names the household size it would take.

"I have no money", with no lost job, tax question or disability named, fits none of the cash programs, which are each for one situation. The engine then ranks food help as a second need and asks about a disability, then children, since those open SSI, SSDI and TANF.

**What comes first.** Programs rank by score, capacity and value, and the plan takes its steps from that list. A few rules sit on top, each from a wrong first step someone would have been sent to:
- A legal problem starts at its own office. An eviction starts at the legal aid directory, not at an online service that answers in a few days or at a job center.
- Tenant legal help is listed for any problem with a landlord, such as a kept deposit or harassment. A housing need with such a problem is planned as a legal one, unless the message is about rent or a bill.
- A program with a rule the person doesn't meet ranks a tenth lower, unless they asked for it by name.
- The National Runaway Safeline is for a young person, someone who ran away or was thrown out, and someone with nowhere to sleep tonight. It no longer appears for a light bill or an eviction.
- A step with a phone number comes before a directory.
- "No" to the question about children also rules out cash aid for families. "I don't know" doesn't.

**Known gaps:**
- Area median income is HUD's local figure for 106 cities and a labeled national estimate elsewhere.
- The SNAP estimate leaves out the shelter, medical and dependent-care deductions, so it's a floor for most households.
- Work rules are shown as notes, not scored: the engine doesn't ask about hours worked.
- `tests/check_policy.jac` pins the dated rules and state limits to the published figures.

**Checked against PolicyEngine US.** [PolicyEngine US](https://github.com/PolicyEngine/policyengine-us) is an independent, open-source microsimulation of benefit rules. `tools/oracle_policyengine.py` runs the same 384 households through both (12 states spanning the 130–200% limits; 1, 2 and 4 people; 0–205% of poverty; working adults and seniors on Social Security) for October 2026:

| | First run | After the fixes it prompted |
|---|---|---|
| SNAP eligibility agrees | 94.8% (364/384) | **98.2%** (377/384) |
| Benefit within $5, when both say eligible | 173/237 | 188/238 |

It found two real errors in this engine: California keeps the net-income test under its 200% limit (confirmed in the LA County CalFresh manual), and New Jersey, D.C. and Maryland pay state-funded minimum benefits. The remaining differences are modeling choices, not errors. PolicyEngine adds the TANF cash aid or SSI a zero-income household would likely receive, and applies state utility allowances this estimate leaves out, so ours is lower for families at $0 and higher or lower for seniors on small Social Security checks. The 7 eligibility disagreements are seniors at 150–180% of poverty in IL, NY, GA and OH, where PolicyEngine applies state rules for elderly households that USDA's chart doesn't list; they're open leads, not fixed. A disagreement is a question for a caseworker, not ground truth for either side.

---


## Graph schema

```mermaid
erDiagram
    PersonNode ||--o{ NeedNode : "has_need"
    PersonNode ||--o{ ApplicationNode : "applied_to"
    PersonNode ||--o{ SessionInsight : "reflected_on"
    NeedNode ||--o{ ResourceNode : "eligible_for (tier, p_eligible, rank, benefit_monthly)"
    ResourceNode ||--|| EligibilityRuleNode : "governed_by"
    EligibilityRuleNode ||--|| FormNode : "requires_form"
    ResourceNode ||--o{ ResourceNode : "leads_to (days, difficulty, reason)"

    PersonNode {
        str user_id
        str language
        int family_size
    }
    NeedNode {
        str category
        str urgency
        str details
    }
    ResourceNode {
        str agency_name
        str category
        str capacity
        str contact_phone
    }
    EligibilityRuleNode {
        str rule_id
        bool citizenship_required
        int prior_attempts
        int prior_approvals
    }
    FormNode {
        str form_name
        list required_documents
        int estimated_minutes
    }
    ApplicationNode {
        str resource_name
        str status
    }
    SessionInsight {
        int quality_score
        list walkers_fired
        int llm_calls_est
    }
```

Every node, edge and walker field carries a `sem` string, which byllm uses as prompt context, so the schema doubles as the model's documentation. Each browser gets an anonymous account and its own root. The Graph tab is a single `GraphSnapshotWalker` query over this subgraph.


## The Graph tab: a decision flow, not a node soup

The first version drew every node as a colored sphere, eight colors for eight types, with rows of identical "rule" and "form" dots, and dashed application and route lines crossing each other. It was accurate and hard to read. The redesign keeps the same query and the same data, and changes only how they're drawn. It follows common guidance for knowledge-graph displays: collapse leaf nodes into their parent, show details on demand, use few shapes, and give color one meaning.

```mermaid
flowchart LR
    subgraph Y["1 · You"]
        direction TB
        P([You · EN · household 5]):::you --> N[Latest need<br/>food · immediate]:::need
    end
    subgraph R["2 · Programs scored for this need"]
        direction TB
        A["✓ Likely · SNAP · 86%<br/>rule · form 40 min · Applied"]:::likely
        B["✓ Likely · TEFAP · 95%<br/>rule · form 10 min"]:::likely
        C["? Needs info · Senior FMNP · 43%<br/>rule · form 15 min"]:::info
    end
    subgraph L["3 · Where they lead"]
        W["Later · WIC<br/>via SNAP · 14 d"]:::later
    end
    N ==>|eligible_for 0.86| A
    N ==>|0.95| B
    N -->|0.43| C
    B -->|leads_to 14 d| A
    A -->|leads_to 14 d| W

    classDef you fill:#fef9c3,stroke:#ca8a04,color:#422006
    classDef need fill:#f1f5f9,stroke:#64748b,color:#0f172a
    classDef likely fill:#dcfce7,stroke:#16a34a,color:#052e16
    classDef info fill:#ffedd5,stroke:#ea580c,color:#431407
    classDef later fill:#ffffff,stroke:#94a3b8,color:#334155,stroke-dasharray: 4 3
```

| Encoding | Meaning |
|---|---|
| Color, always with an icon and a word (✓ Likely, ~ Possible, ? Needs info, ✕ Unlikely) | The engine's verdict, and nothing else. The hues match the chat cards and stay distinguishable under common color-vision deficiencies |
| Line thickness from the need to a program | eligibility score |
| Arrow | `leads_to`: a program this one often opens up, with typical days. Between two programs on screen the arrow arcs along the right edge, further out for longer spans so arcs nest instead of crossing. Route cards sit at the average height of the programs that lead to them, which is one barycenter pass from a Sugiyama layout |
| Filled card / outlined card | Scored for this need / reachable later |
| `rule` · `form 40 min` chips and an **Applied** badge inside the card | The program's EligibilityRuleNode, FormNode and your ApplicationNode. They are leaves, so they stay inside their parent |

- Hovering, tapping or tabbing to a card traces its edges and fades the rest.
- The side panel shows the full program, its rule criteria, the form and documents, your application, and where it leads.
- **Schema** turns on node and edge type names and lists each node's raw edges, for anyone checking that the picture really is the graph.
- **Replay** walks the nodes in the order the walkers wrote them.
- Every card is a real button, so the graph works with a keyboard and a screen reader.
- On a phone the flow stacks into one column and routes become text.

---
