"""Explainable eligibility engine — deterministic and under a millisecond.

The scores are hand-set weights over published rules, not calibrated
probabilities: no set of real eligibility decisions exists to calibrate
them against (README, "What the numbers mean").

Replaces one LLM call per resource with closed-form math over the typed graph
data (EligibilityRuleNode fields + resource descriptions):

  * Hard gates (citizenship, age) multiply; soft criteria (income, household,
    residency, situation fit) are a weighted mean. Every criterion reports
    met / unmet / unknown with a plain-language reason.
  * Income uses a logistic "soft threshold"  c = σ(k·(L − I)/L),  k = 12, so
    $50 over a limit reads as borderline (≈0.5) rather than a cliff, 10% under
    reads 0.77 and 25% under 0.95. L itself comes from engine/policy.jac: a
    percentage of the 2026 poverty line or HUD area median for this household.
  * Unknown ≠ fail: an unknown field contributes its prior expectation and
    lowers *coverage*. Low coverage triggers abstention — the tier
    becomes "needs_info" instead of a confident guess.
  * Approval odds come from a Beta-Binomial posterior: a hand-set,
    capacity-informed prior updated only by this visitor's own recorded
    outcomes (approved / denied), plus an 80% UCB exploration bonus for
    ranking. Nothing pools across visitors.
  * Counterfactuals: the smallest change that flips a resource to eligible
    ("you'd qualify if yearly income ≤ $30,000 — you're $2,400 over").
  * Value of information: which single unknown fact would move the most
    matches, so the agent asks one sharp question instead of a form.
"""

import math;
import re;
import from engine.policy { income_limit, status_rule, program_gates, snap_estimate, season_rule }
import from engine.messages { msg, has_messages }
import from engine.parse { fact_negated }
import from engine.need_words { NAMED_PROGRAMS }

glob INCOME_K: float = 12.0;
glob W_INCOME: float = 0.45;
glob W_SITUATION: float = 0.30;
glob W_RESIDENCY: float = 0.15;
glob W_HOUSEHOLD: float = 0.10;
glob UNKNOWN_HARD: float = 0.7;
glob UNKNOWN_INCOME: float = 0.55;
# Everyone applies in the state they live in, so an unstated state barely
# lowers eligibility; it is still asked for (it finds the local office).
glob UNKNOWN_RESIDENCY: float = 0.95;
# ~93% of U.S. residents are citizens or green-card holders (Census ACS /
# DHS estimates), so an unstated status is a mild, not a heavy, discount.
glob UNKNOWN_STATUS: float = 0.9;

# Capacity-informed Beta prior (pseudo-counts), updated by recorded outcomes.
glob CAPACITY_PRIOR: dict = {"open": [6.0, 3.0], "waitlist": [3.0, 5.0], "closed": [1.0, 6.0]};
glob CAPACITY_FACTOR: dict = {"open": 1.0, "waitlist": 0.72, "closed": 0.3};

# Situation targets, curated per program in data/resources.json
# (eligibility.targets). All listed targets must be evidenced in the user's
# words for a targeted program to count as a fit.
#   target: (user-evidence regex, question key, EN phrase, ES phrase)
glob TARGETS: dict = {
    "homeless": ("homeless|on the street|sleeping in (?:my|our|the|a) car|nowhere to (?:go|stay|sleep)|no place to (?:stay|sleep|live)|shelter tonight|kicked out|sin hogar|en la calle|sin techo|no tenemos d[oó]nde", "homeless", "people who are homeless tonight", "personas sin hogar esta noche"),
    "housing_crisis": ("homeless|on the street|sleeping in (?:my|our|the|a) car|nowhere to|couch|kicked out|evict|losing (?:my|our) (?:home|apartment)|sin hogar|desalo|en la calle", "homeless", "people who are homeless or about to lose housing", "personas sin hogar o a punto de perder su vivienda"),
    "veteran": ("veteran|army|navy|marines?|air force|military|served in|veteran[oa]|ej[eé]rcito", "veteran", "veterans", "veteranos"),
    "disability": ("disabilit|disabled|\\bssi\\b|ssdi|wheelchair|blind|deaf|discapacidad|discapacitad", "disability", "people with a disability", "personas con discapacidad"),
    "dv": ("domestic violence|abus(?:e|ed|ive)|hits me|beats me|hurts me|threatens me|safe house|violencia|maltrat|me golpea|fleeing", "dv", "survivors of domestic violence", "sobrevivientes de violencia doméstica"),
    "hiv": ("\\bhiv\\b|\\baids\\b|\\bvih\\b", "", "people living with HIV", "personas con VIH"),
    "criminal": ("arrested|charged with|criminal case|public defender|\\bjail\\b|court-appointed|arrestad|c[aá]rcel", "", "people facing criminal charges", "personas con cargos penales"),
    "conviction": ("conviction|criminal record|expunge|my record|felony|antecedentes", "", "people with a past conviction", "personas con antecedentes penales"),
    "young_child": ("pregnant|embarazada|\\bbaby\\b|infant|newborn|toddler|beb[eé]|breastfeed|under (?:5|five)", "young_child", "families with a baby, a child under 5, or a pregnancy", "familias con bebé, niño menor de 5 años o embarazo"),
    "children": ("\\bkids?\\b|children|\\bchild\\b|\\bsons?\\b|daughters?|hij[oa]s|ni[nñ][oa]s|teen", "children", "children and teens", "niños y adolescentes"),
    "minor": ("\\bminor\\b|under 18|menor de edad", "", "young people under 18", "jóvenes menores de 18 años"),
    "child_abuse": ("", "", "children being hurt, and adults worried about a child", "niños que sufren maltrato y adultos preocupados por un niño"),
    "trafficking": ("", "", "people forced or held to work or to have sex", "personas obligadas o retenidas para trabajar o tener sexo"),
    "sexual_assault": ("", "", "survivors of sexual assault", "sobrevivientes de agresión sexual"),
    "eviction_risk": ("evict|behind on rent|past due|shut ?off|disconnect|landlord|desalo|atrasad[oa] con la renta|corte de luz", "eviction", "people facing eviction or a utility shutoff", "personas ante desalojo o corte de servicios"),
    "immigration": ("immigra|deport|asylum|visa|green card|citizenship|undocumented|inmigra|asilo|papeles|indocumentad", "", "people with immigration questions", "personas con dudas de inmigración"),
    "poison": ("pills|tablets|meds\\b|medication|medicine|overdos|tylenol|advil|benadryl|painkiller|bleach|detergent|laundry pod|antifreeze|poison|drain cleaner|button batter|cleaning (?:product|suppl)", "", "anyone who swallowed too much medicine or something harmful", "cualquier persona que tomó demasiada medicina o algo dañino"),
    "crisis": ("suicid|kill myself|end my life|want to die|self[- ]harm|crisis|panic attack|quitarme la vida|no quiero vivir|matarme", "", "people in a mental-health crisis", "personas en crisis de salud mental"),
    "mental_health": ("mental health|depress|anxiety|therapy|therapist|counsel|ptsd|trauma|suicid|salud mental|depresi|ansiedad|terapia", "", "mental-health care needs", "atención de salud mental"),
    "substance": ("drug|alcohol|addict|substance|opioid|overdose|rehab|sober|drogas|adicci", "", "people dealing with substance use", "personas con problemas de consumo de sustancias"),
    "medication": ("medicine|medication|prescription|insulin|pharmacy|\\bmeds\\b|pills|medicina|receta", "", "help paying for medication", "ayuda para pagar medicinas"),
    "dental": ("dental|dentist|tooth|teeth|toothache|muela|diente|dentista", "", "dental care", "atención dental"),
    "vision": ("\\beyes?\\b|vision|glasses|cataract|ojos|vista|lentes", "", "eye care", "atención de la vista"),
    "homebound": ("homebound|can'?t leave (?:the|my) house|bedridden|can'?t cook|can'?t shop|wheelchair|no puedo salir|dementia|alzheimer|memory loss|\\bfrail\\b|help with (?:meals|cooking)|meals delivered|home.delivered|not (?:been )?eating|demencia", "", "homebound seniors", "adultos mayores que no pueden salir de casa"),
    "school": ("schooling|\\bschool\\b|enroll|education|classes|escuela|inscrib", "", "families and youth enrolling in or staying in school", "familias y jóvenes que quieren inscribirse o seguir en la escuela"),
    "wage": ("wage theft|unpaid (?:wages|pay|overtime)|(?:hasn'?t|haven'?t|has not|have not|didn'?t|did not|won'?t|refuses? to|stopped) (?:been )?pa(?:id|y) (?:me|us)|not (?:been )?paid|owe[sd]? (?:me|us) (?:\\$|money|wages|pay)|overtime|minimum wage|final (?:pay ?check|pay)|no me (?:ha |han )?pagad|no me pag|salario no pagado", "", "workers owed wages", "trabajadores a quienes les deben salario"),
    "consumer": ("debt collector|credit card|\\bloan|\\bbank\\b|scam|fraud|payday|credit report|cobrador|estafa|pr[eé]stamo", "", "problems with a bank, lender or debt collector", "problemas con un banco, prestamista o cobrador"),
    "energy": ("electric|heating|\\bheat\\b|gas bill|utilit|power bill|power (?:is|was) (?:off|cut)|\\bluz\\b|calefacci|factura de gas", "", "heating or power bills", "facturas de luz o calefacción"),
    "job_loss": ("unemploy|laid off|lay ?off|lost (?:my|our|his|her|their) jobs?|out of work|\\bno job\\b|\\bfired\\b|furlough|hours (?:were|got) cut|desemple|sin trabajo|sin empleo|perd[ií] (?:mi|el) (?:trabajo|empleo)|despedid", "", "people who lost a job", "personas que perdieron su trabajo"),
    "child_care": ("child ?care|day ?care|babysit|nanny|preschool|guarder[ií]a|cuidado (?:de ni|infantil)", "", "families who need child care", "familias que necesitan cuidado infantil"),
    "veteran_care": ("", "", "veterans", "veteranos"),
    "military": ("active[- ]duty|military (?:family|spouse|wife|husband|member|base|housing|pay)|national guard|reservist|deployed|service ?member|(?:husband|wife|spouse|son|daughter|partner) is in the (?:army|navy|marines|air force|coast guard|military)|i'?m in the (?:army|navy|marines|air force|coast guard|military)|militar activo|familia militar", "", "service members and their families", "militares y sus familias"),
    "medicare": ("medicare|\\bpart [abd]\\b|turning 65|extra help|\\bship counsel", "", "people on Medicare or turning 65", "personas con Medicare o que cumplen 65"),
    "native": ("native american|american indian|alaska native|\\btribal\\b|\\btribe\\b|reservation\\b(?! (?:for|at|number))|\\bihs\\b|ind[ií]gena nativ|nativ[oa] american", "", "American Indian and Alaska Native people", "personas indígenas americanas y nativas de Alaska"),
    "family_planning": ("birth control|contracepti|family planning|\\bstd\\b|\\bsti\\b|pregnancy test|pap smear|anticonceptiv|planificaci[oó]n familiar|prueba de embarazo", "", "birth control and sexual health care", "anticonceptivos y salud sexual"),
    "older_help": ("eldercare|elder care|aging parent|my (?:elderly|aging) (?:mom|mother|dad|father|parents?)|caregiver for my|home care|in-home care|adult day|cuidado de (?:mi )?(?:mam[aá]|pap[aá]|ancian)", "", "older adults and their caregivers", "adultos mayores y quienes los cuidan"),
    "elder_abuse": ("elder abuse|(?:aide|caregiver|home health worker|nurse|helper)\\b[^.!?]{0,40}\\b(?:hits?|hurts?|slaps?|beats?|steals?|takes?|took|stole|yells at|pushe[sd]|neglects?)\\b[^.!?]{0,20}\\b(?:her|him|my (?:mom|mother|dad|father|grandma|grandpa))|financial exploitation|(?:stealing|taking|took|stole) (?:from )?(?:my|her|his) (?:elderly |aging )?(?:mom|mother|dad|father|grandma|grandmother|grandpa|grandfather)|(?:neglect|neglecting|abus\\w+|hurting|hitting) (?:my |her |his )?(?:elderly |aging )?(?:mom|mother|dad|father|grandma|grandmother|grandpa|grandfather)|nursing home abuse|maltrato (?:a|de) (?:ancian|adulto mayor)", "", "older adults and adults with disabilities being harmed", "adultos mayores y personas con discapacidad que sufren daño"),
    "phone_service": ("phone bill|internet bill|cell ?phone (?:service|bill|plan)|free phone|lifeline phone|need (?:a )?(?:phone|internet)|can'?t (?:afford|pay) (?:my |the )?(?:phone|internet)|(?:phone|internet) (?:got |was |is )?(?:shut|cut) off|factura (?:de|del) (?:tel[eé]fono|celular|internet)|necesito (?:un )?(?:tel[eé]fono|celular|internet)", "", "help paying for phone or internet", "ayuda para pagar teléfono o internet"),
    "foreclosure": ("foreclos|behind on (?:my |our |the )?(?:mortgage|house payments?)|can'?t (?:pay|afford) (?:my |our |the )?mortgage|housing counsel|ejecuci[oó]n hipotecaria|hipoteca", "", "people facing foreclosure or housing trouble", "personas con riesgo de ejecución hipotecaria"),
    "job_search": ("need (?:a |to find (?:a )?)?(?:job|work)\\b|looking for (?:a )?(?:job|work)\\b|find (?:a )?(?:job|work)\\b|job training|job search|r[eé]sum[eé]\\b|american job center|laid off|lost (?:my|our) jobs?|out of work|busco trabajo|necesito (?:un )?(?:trabajo|empleo)|capacitaci[oó]n laboral", "", "people looking for work", "personas que buscan trabajo"),
    "disaster": ("hurricane|wildfire|tornado|earthquake|\\bfema\\b|natural disaster|disaster (?:relief|aid|help|assistance)|flood(?:ed|ing)?\\b|(?:house|home|apartment) (?:burned|flooded|was destroyed|was damaged)|hurac[aá]n|inundaci[oó]n|incendio forestal|terremoto|desastre", "", "people hit by a disaster", "personas afectadas por un desastre"),
    "summer_food": ("sun bucks|summer ebt|summer (?:meals?|food|groceries)|food (?:for|this|over|during) (?:the )?summer|out of school for (?:the )?summer|comida (?:de|en|para el) verano", "", "children out of school for the summer", "niños sin clases en verano"),
    "head_start": ("head start|preschool|pre-?k\\b|child ?care|day ?care|guarder[ií]a|cuidado infantil", "", "children under 5 and their families", "niños menores de 5 años y sus familias"),
    "child_support": ("child support|collect support|paternity|manutenci[oó]n|pensi[oó]n alimenticia", "", "parents collecting child support", "padres que cobran manutención"),
    "taxes": ("\\btax(?:es)?\\b|\\beitc\\b|earned income|\\birs\\b|impuestos", "", "people filing taxes", "personas que declaran impuestos"),
    "insurance": ("(?<!no )(?<!no health )(?<!without )(?<!without health )(?<!have )(?<!have health )insurance|\\bcoverage\\b|obamacare|marketplace|affordable care|\\baca\\b|premiums?\\b|health plan|seguro m[eé]dico|seguro de salud|cobertura", "", "people looking for health insurance", "personas que buscan seguro médico"),
    "tanf_fit": ("\\btanf\\b|welfare|cash (?:assistance|aid|help|benefits?)|ayuda en efectivo|asistencia (?:en efectivo|monetaria)", "children", "families with a child or a pregnancy", "familias con hijos o embarazo"),
    "ssi_fit": ("\\bssi\\b", "disability", "people 65 or older, blind or disabled", "personas de 65 años o más, ciegas o con discapacidad"),
    "tenant": ("evict|landlord|lease|repairs|\\bmold|\\brent\\b|tenant|desalo|casero|renta|inquilin", "eviction", "renters with landlord problems", "inquilinos con problemas con el casero")
};
glob TARGET_GATE: float = 0.35;
# Programs whose income limit is a gate once income is known: limit × factor.
# The housing and heating caps sit high because the limit here can be a national estimate.
glob HARD_INCOME_CAP: dict = {"medicaid-rule": 1.0, "chip-rule": 1.0, "lsc-rule": 1.6, "aca-rule": 1.0, "section8-hcv-rule": 2.0, "public-housing-rule": 2.0, "liheap-rule": 2.0, "hud-vash-rule": 2.0};

# Person facts have one source of truth: the parser's flags, which apply fact
# negation ("we're not homeless", "I don't have a disability") and other-sense
# guards ("the Salvation Army", "a car parked on the street"). Matching the
# raw TARGETS regex here counted those as evidence (found by probing a real
# conversation after the flag fixes). Other targets are topics, not facts.
glob FLAG_TARGETS: dict = {"homeless": "homeless", "veteran": "veteran", "disability": "disabled", "dv": "dv", "children": "children", "minor": "minor",
                            "child_abuse": "child_abuse", "trafficking": "trafficking", "sexual_assault": "sexual_assault"};
# Programs built for one topic (HIV care, dental, a criminal case, DV) are
# dropped, not listed as "needs info", when the message never touches that
# topic: a routine health question filled the list with Ryan White, SAMHSA
# and NeedyMeds at 25% (outside judge, 2026-10-28). Person facts the engine
# can ask about (homeless, veteran, children) still show as "needs info".
glob TOPIC_TARGETS: list = ["military", "hiv", "crisis", "poison", "mental_health", "substance", "medication", "dental", "vision",
                            "criminal", "conviction", "immigration", "consumer", "dv", "wage", "tenant", "disability", "school",
                            "job_loss", "child_care", "taxes", "insurance", "ssi_fit", "tanf_fit",
                            "medicare", "native", "family_planning", "older_help", "elder_abuse", "phone_service", "foreclosure",
                            "job_search", "disaster", "summer_food", "child_support", "head_start", "veteran_care"];
# A topic that also counts as evidence for another: 988 serves mental-health
# distress, not only suicide.
glob TOPIC_ALSO: dict = {"crisis": ["mental_health"]};
# Programs whose eligibility the engine can't test from a chat: income and asset
# limits set by a state, a Tribe or an office, a disaster declaration, service history.
glob OFFICE_CHECKS: list = ["medicare-rule", "msp-rule", "extra-help-rule", "va-health-rule", "ihs-rule", "fdpir-rule", "lifeline-rule", "fema-rule", "head-start-rule", "sun-bucks-rule"];
# A "typical" limit is a guide, so a little over it stays a maybe. This many
# times over it is a no: $300,000 a year read "possible" for a food pantry.
# Not public defenders: a judge decides who can afford a lawyer.
glob TYPICAL_FAR_OVER: float = 2.0;
glob TYPICAL_STAYS_OPEN: list = ["pd-rule"];
# The limit is on the card, but the tier doesn't wait for an income: these
# programs send no one away for not having said it.
glob INCOME_NOT_ASKED: list = ["msp-rule", "extra-help-rule", "vita-rule"];
# A baby or toddler and nothing that says school age: school meals become a question.
glob BABY_RE: str = "\\b(?:baby|babies|newborns?|infants?|toddlers?|beb[eé]s?|reci[eé]n nacid[oa]s?)\\b|\\b\\d{1,2}[- ]?(?:months?|mo|meses)[- ]?old\\b|\\bde \\d{1,2} meses\\b";
glob SCHOOL_AGE_RE: str = "\\b(?:kids|children|sons|daughters|teen\\w*|school\\w*|grade|ni[nñ][oa]s|hij[oa]s|escuela)\\b|\\b(?:[5-9]|1[0-8])[- ]?(?:years?|yrs?|a[nñ]os)\\b";
glob POISON_HAZARD: str = "swallow|ingest|drank|overdos|poison|bleach|detergent|laundry pod|antifreeze|drain cleaner|button batter|too many|took (?:a lot|a bunch|all|some)|ate (?:some|the|my|a )|got into";
# A young person who ran away or isn't safe at home, or a parent whose child
# ran away: the National Runaway Safeline serves both, alongside Childhelp
# ("I'm 14 and I ran away last night" got nothing at all; audit 2026-11-06, B11).
glob RUNAWAY_RE: str = "\\b(?:ran|run|running|runs) away\\b|\\brunaway\\b|\\bran off\\b|kicked (?:me )?out|threw me out|thrown out|can'?t go (?:back )?home|not safe at home|(?:scared|afraid) to go home|me escap[eé] de (?:mi )?casa|me fui de (?:mi )?casa|me corrieron de (?:mi )?casa";
glob CHILD_GONE_RE: str = "\\bmy (?:\\d{1,2}[- ]?(?:year|yr)[- ]?old|teen(?:ager)?|son|daughter|kid|child|grandson|granddaughter)\\b[^.!?]{0,30}\\b(?:ran away|run away|left home|is missing|went missing|has(?:n'?t| not) come home|did(?:n'?t| not) come home)";
# Pregnancy or a new baby, with distress: the maternal hotline (B9). Not on its own.
glob PERINATAL_RE: str = "postpartum|post-partum|postnatal|perinatal|baby blues|since (?:the|my|our) baby|(?:just )?had (?:a|the|my|our) baby|gave birth|gave bith|after (?:the |giving )?birth|new(?:born| baby)|(?:i'?m|i am|she'?s|she is|my wife is|my partner is) pregnant|my pregnancy|while pregnant|embarazada|despu[eé]s del parto|posparto";
glob PERINATAL_MOOD_RE: str = "depress|anxi|panic|can'?t stop crying|crying all the time|overwhelm|not bonding|don'?t feel (?:anything|connected)|numb|hopeless|scared|afraid|intrusive|voices|not myself|can'?t cope|can'?t sleep even when|deprim|ansiedad|triste";
# An older adult hit, robbed or neglected (B10): APS, with the Eldercare Locator
# as the line to call, since APS lists offices but no national number.
glob ELDER_HARM_RE: str = "(?:hits?|beats?|hurts?|slaps?|push(?:es)?|shoves?|abuses?|neglects?|is (?:hitting|hurting|abusing|neglecting|stealing from)) (?:my |her |his |our )?(?:(?:[6-9]\\d|1[01]\\d)[- ]?(?:year|yr)[- ]?old |elderly |aging |old )(?:mom|mother|dad|father|parents?|grandma|grandmother|grandpa|grandfather|aunt|uncle)|(?:hits?|beats?|hurts?|slaps?|abuses?|neglects?|is (?:hitting|hurting|abusing|neglecting|stealing from)) (?:my |her |his |our )?(?:grandma|grandmother|grandpa|grandfather)|(?:aide|caregiver|home health worker|helper|nurse)\\b[^.!?]{0,30}\\b(?:is )?(?:stealing|taking money|took money|hitting|hurting|yelling at|neglecting)|(?:neglected|abused|mistreated|left alone for days) (?:at|in) (?:his|her|the|a|their|my \\w+'?s) (?:nursing home|care home|assisted living|group home|facility)";
# A court date or an eviction: the answer can be due within days, so the plan
# starts with legal help and the list has to hold some.
glob COURT_RE: str = "\\b(?:court date|court on|hearing|summons|sheriff|eviction notice|notice to (?:quit|vacate)|unlawful detainer|audiencia|citaci[oó]n|orden de desalojo)\\b";
glob EVICTED_RE: str = COURT_RE + "|evict|desaloj|lock(?:ed|ing)? (?:me|us) out";
# A landlord who keeps a deposit, harasses or wants someone out is a legal problem
# as well, and the list held only rent money and vouchers.
glob LANDLORD_RE: str = "landlord|casero";
glob TENANT_LEGAL_AID: list = ["tenant-rights-rule", "lsc-rule"];
glob THROWN_OUT_RE: str = "kicked (?:me )?out|threw me out|thrown out|homeless|nowhere to go|somewhere safe|not safe at home";
# Narrow programs in the money category: not listed on a guess in a language whose
# topics aren't read, where they'd push the cash programs off the list.
glob NOT_GUESSED: list = ["military", "phone_service", "job_search", "child_support", "head_start"];
glob LGBTQ_RE: str = "\\b(?:lgbtq?\\+?|gay|lesbian|bisexual|queer|trans|transgender|nonbinary|non-binary|gender identity|coming out|came out|gay[oa]?|lesbiana|bisexual|transg[eé]nero)\\b";
# Lines for one danger: shown only when the message shows it, never as clutter.
glob DANGER_TARGETS: list = ["child_abuse", "trafficking", "sexual_assault"];
# Programs whose name alone says something the person may have to hide from
# whoever shares the device: violence, a crisis, HIV, substance use, being
# LGBTQ+ or a runaway. Shown, never stored.
glob TELLING_TARGETS: list = DANGER_TARGETS + ["dv", "elder_abuse", "crisis", "hiv", "substance"];
glob TELLING_NAMES: str = "trevor project|runaway safeline";

"""Is target `t` evidenced for this person?"""
def target_hit(t: str, low_msg: str, flags: list) -> bool {
    f = FLAG_TARGETS.get(t, "");
    if f { return f in flags; }
    if t == "veteran_care" { return "veteran" in flags; }
    # SSI serves age or disability, so either fact is evidence.
    if t == "ssi_fit" and ("disabled" in flags or "senior" in flags) { return True; }
    # A family short of money, but not one only asking about child care.
    if t == "tanf_fit" and ("children" in flags or "pregnant" in flags) and not re.search(TARGETS["child_care"][0], low_msg) { return True; }
    for m in re.finditer(TARGETS[t][0], low_msg) {
        # "I'm not pregnant", "no baby yet": a negated fact is not evidence.
        if t == "young_child" and fact_negated(low_msg, m.start(), m.end()) { continue; }
        return True;
    }
    return False;
}

glob QUESTIONS: dict = {
    "en": {
        "need": "What do you need help with most right now?",
        "safety": "Are you safe right now?",
        "income": "About how much does your household earn per month (before taxes)?",
        "household": "How many people live in your household, including you?",
        "age": "How old are you?",
        "citizenship": "Are you a U.S. citizen or permanent resident? (It's okay to say you're not — many programs don't ask.)",
        "location": "What state or city do you live in?",
        "homeless": "Do you have a safe place to sleep tonight?",
        "veteran": "Have you served in the U.S. military?",
        "disability": "Do you or someone in your household have a disability?",
        "dv": "Are you safe at home right now?",
        "young_child": "Is anyone in your household pregnant, or do you have a child under 5?",
        "children": "Do you have children at home?",
        "eviction": "Have you received an eviction notice or are you behind on rent?"
    },
    "es": {
        "need": "¿Con qué necesita ayuda más ahora mismo?",
        "safety": "¿Está a salvo ahora mismo?",
        "income": "¿Cuánto gana su hogar al mes, más o menos (antes de impuestos)?",
        "household": "¿Cuántas personas viven en su hogar, contándose usted?",
        "age": "¿Cuántos años tiene?",
        "citizenship": "¿Es ciudadano/a o residente permanente de EE. UU.? (Está bien decir que no — muchos programas no lo piden.)",
        "location": "¿En qué estado o ciudad vive?",
        "homeless": "¿Tiene un lugar seguro donde dormir esta noche?",
        "veteran": "¿Ha servido en las fuerzas armadas de EE. UU.?",
        "disability": "¿Usted o alguien en su hogar tiene una discapacidad?",
        "dv": "¿Está segura/o en su casa ahora mismo?",
        "young_child": "¿Hay alguien embarazada en su hogar o tiene un niño menor de 5 años?",
        "children": "¿Tiene hijos en casa?",
        "eviction": "¿Recibió un aviso de desalojo o está atrasado/a con la renta?"
    }
};

# ---------- math primitives ----------

"""Logistic function."""
def sigmoid(x: float) -> float {
    if x < -40.0 { return 0.0; }
    if x > 40.0 { return 1.0; }
    return 1.0 / (1.0 + math.exp(-x));
}

"""Beta posterior for approval odds: mean, 90% credible interval, 80% UCB.

Prior pseudo-counts come from capacity (open programs approve more of the
people who reach them); observed approvals/denials from MemoryWalker update it.
The interval uses the normal approximation to the Beta, clipped to [0, 1].
"""
def beta_posterior(approvals: int, attempts: int, capacity: str) -> dict {
    prior = CAPACITY_PRIOR.get(capacity, [2.0, 2.0]);
    wins = max(0, int(approvals));
    losses = max(0, int(attempts) - wins);
    a = float(prior[0]) + wins;
    b = float(prior[1]) + losses;
    n = a + b;
    mean = a / n;
    sd = math.sqrt((a * b) / (n * n * (n + 1.0)));
    return {
        "mean": round(mean, 3),
        "lo": round(max(0.0, mean - 1.645 * sd), 3),
        "hi": round(min(1.0, mean + 1.645 * sd), 3),
        "ucb": round(min(1.0, mean + 1.2816 * sd), 3),
        "alpha": round(a, 2),
        "beta": round(b, 2),
        "observed": wins + losses
    };
}

"""Money formatting for explanations."""
def usd(v: float) -> str {
    return "$" + f"{int(round(v)):,}";
}

# ---------- per-criterion evaluators ----------

"""One criterion record."""
def _crit(key: str, label: str, status: str, score: float, weight: float, hard: bool, detail: str, why: str = "") -> dict {
    # `why`: the catalog sentence for a rule this person meets (compose.jac why_line).
    return {"key": key, "label": label, "status": status, "score": round(score, 3), "weight": weight, "hard": hard, "detail": detail, "why": why};
}

"""Localised counterfactual sentence."""
def cf_text(key: str, lang: str, a: str = "", b: str = "") -> str {
    es = lang == "es";
    if key == "income" {
        return ("calificaría si el ingreso anual del hogar fuera de " + a + " o menos (está " + b + " por encima)") if es else ("you'd qualify if yearly household income were " + a + " or less (you're " + b + " over)");
    }
    if key == "citizenship_waiver" {
        return "un estatus migratorio elegible (residencia permanente, refugio o asilo) califica" if es else "an eligible immigration status (green card, refugee or asylee) qualifies";
    }
    if key == "citizenship" {
        return "este programa requiere ciudadanía estadounidense" if es else "this program requires U.S. citizenship";
    }
    if key == "age" {
        return ("está abierto a " + a) if es else ("it's open to " + a);
    }
    if key == "snap_elderly" {
        return "si alguien en su hogar tiene 60 años o más o una discapacidad, SNAP no aplica este límite de ingreso bruto (sí el de ingreso neto)" if es else "if someone in your household is 60 or older or has a disability, SNAP skips this gross-income limit (a net-income test still applies)";
    }
    if key == "coverage_gap" {
        # Marketplace subsidies start at 100% of poverty: below that line a
        # non-expansion state leaves the health center as the only fallback.
        return "su estado no amplió Medicaid. Los subsidios del Mercado de Salud empiezan en el 100% del nivel de pobreza; por debajo, un centro de salud comunitario (tarifa según ingresos) es la alternativa" if es else "your state didn't expand Medicaid. ACA Marketplace subsidies start at 100% of the poverty line; below that, a community health center (sliding-scale fees) is the fallback";
    }
    if key == "savings_floor" {
        return ("estos descuentos empiezan en " + a + " al año. Si espera ganar al menos eso, puede recibirlos; por debajo, pruebe Medicaid o un centro de salud comunitario") if es else ("these savings start at " + a + " a year. If you expect to earn at least that, you can get them; under it, try Medicaid or a community health center");
    }
    if key == "household" {
        return ("calificaría con un hogar de " + a + " personas o más") if es else ("you'd qualify with a household of " + a + " or more");
    }
    if key == "situation" {
        return ("es para " + a + " — dígame si es su caso") if es else ("it's for " + a + " — tell me if that's you");
    }
    return "";
}

"""Score one resource against a parsed profile. Pure function.

resource: {agency_name, category, capacity, description, ...}
rule:     EligibilityRuleNode fields as a dict (incl. curated `targets`)
profile:  engine.parse.parse_intake output (optionally LLM-merged)
message:  raw user text (situation evidence)
"""
def score_resource(resource: dict, rule: dict, profile: dict, message: str, lang: str = "en") -> dict {
    low_msg = str(message).lower();
    flags = list(profile.get("flags", []));
    crits: list = [];
    cfs: list = [];
    asks: list = [];
    gate_extra = 1.0;
    targeted_unconfirmed = False;
    specificity = 1.0;

    income = int(profile.get("income_annual", -1));
    rule_id = str(rule.get("rule_id", ""));
    lim = income_limit(rule_id, profile, int(rule.get("income_limit_annual", 0) or 0));
    if lim.get("blocked") {
        # The rule itself excludes this person (e.g. childless adult in a
        # state that did not expand Medicaid): a hard gate, not a soft score.
        cr = _crit("income", "Coverage rule", "unmet", 0.0, 0.0, True, str(lim["blocked"]));
        cr["source"] = "KFF state Medicaid expansion status (2026)";
        crits.append(cr);
        cfs.append({"key": "coverage_gap", "effort": 6.0, "text": cf_text("coverage_gap", lang)});
    } elif lim and lim.get("far_over") {
        crits.append(_crit("income", "Income", "unmet", 0.0, W_INCOME, True, str(lim["far_over"])));
        cfs.append({"key": "income", "effort": 8.0, "text": str(lim["far_over"])});
    } elif lim and lim.get("varies") {
        # A limit exists but the engine can't state it: no "No income limit",
        # and no question, since the answer wouldn't change anything here.
        crits.append(_crit("income", "Income", "unknown", UNKNOWN_INCOME, W_INCOME, False, str(lim.get("note", ""))));
    } elif (not lim) or lim.get("none") {
        note = str(lim.get("note", "")) if lim else "";
        if rule_id in ["fdpir-rule", "head-start-rule", "sun-bucks-rule"] {
            # These have income rules that the program's office applies (audit 2026-11-06, F7).
            # Weight 0: the card says so, and the tier stays where the rest puts it.
            crits.append(_crit("income", "Income", "unknown", 1.0, 0.0, False, "The office checks income against this program's own limit" + (" — " + note if note else "")));
        } else {
            crits.append(_crit("income", "Income", "met", 1.0, W_INCOME, False, "No income limit" + (" — " + note if note else ""), "why.no_limit"));
        }
    } else {
        limit = int(lim["limit"]);
        per = int(lim.get("per_person", 0));
        basis = str(lim["label"]) + " (" + usd(limit) + "/yr)";
        if lim.get("assumed_household") and per > 0 {
            basis = basis + (", " + usd(limit + per) + "/yr for a couple" if int(lim.get("max_household", 0) or 0) == 2 else ", +" + usd(per) + " per extra person");
            if "household" not in asks and not (income < 0 and rule_id in INCOME_NOT_ASKED) { asks.append("household"); }
        }
        cr: dict = {};
        floor = int(lim.get("floor", 0) or 0);
        no_work = income == 0 or (income > 0 and "unearned_income" in flags);
        if floor > 0 and 0 <= income and income < floor {
            # Marketplace savings start at the poverty line; under it most states
            # have Medicaid instead. The one-person line is the lowest, so this
            # holds whatever the household size.
            cr = _crit("income", "Income", "unmet", 0.0, W_INCOME, True, usd(income) + "/yr is under " + usd(floor) + "/yr, where these savings start (100% of the poverty line" + (" for one person)" if lim.get("assumed_household") else " for your household)"));
            cfs.append({"key": "income", "effort": 2.0, "text": cf_text("savings_floor", lang, usd(floor))});
        } elif lim.get("from_work") and income >= 0 and no_work and income <= int(lim["ceiling"]) {
            # The EITC is for income from work. Benefits or $0 so far don't rule
            # out some work in the same year, so it is a question.
            cr = _crit("income", "Income", "unknown", 0.4, W_INCOME, False, "Limit: " + basis + " — it takes some income from work in the year" + (", and you said $0" if income == 0 else "; benefits and pensions don't count"));
        } elif lim.get("ceiling") and income > int(lim.get("sure", 0)) and income <= int(lim["ceiling"]) {
            cr = _crit("income", "Income", "unknown", 0.5, W_INCOME, False, "Limit: " + basis + " — " + ("whether " + usd(income) + "/yr is under yours depends on how many children you have and whether you file jointly" if "children" in flags else usd(income) + "/yr is under the limit only for a married couple filing jointly"));
        } elif lim.get("ceiling") and income > int(lim["ceiling"]) {
            cr = _crit("income", "Income", "unmet", 0.0, W_INCOME, True, usd(income) + "/yr is over the highest limit, " + usd(int(lim["ceiling"])) + "/yr for a married couple filing jointly" + (" with three or more children" if "children" in flags else ""));
            cfs.append({"key": "income", "effort": (income - limit) / float(limit), "text": cf_text("income", lang, usd(int(lim["ceiling"])), usd(income - int(lim["ceiling"])))});
        } elif income < 0 and rule_id in INCOME_NOT_ASKED {
            # The limit is stated, but until income is known the card stays
            # where the rest puts it, as before the limits were added (D9).
            cr = _crit("income", "Income", "unknown", 1.0, 0.0, False, "Limit: " + basis + " — income not mentioned yet");
        } elif income < 0 {
            cr = _crit("income", "Income", "unknown", UNKNOWN_INCOME, W_INCOME, False, "Limit: " + basis + " — income not mentioned yet");
            asks.append("income");
        } elif income <= limit {
            cr = _crit("income", "Income", "met", sigmoid(INCOME_K * (limit - income) / float(limit)), W_INCOME, False, usd(income) + "/yr is under " + basis, "why.income");
        } elif rule_id == "snap-rule" and ("senior" in flags or "disabled" in flags) {
            # A household with someone 60+ or disabled skips the gross test
            # (7 CFR 273.9(a)); the net test after rent and medical costs
            # decides (outside judge, 2026-10-28: a 70-year-old on $1,900 of
            # Social Security was told she was "$2,052 over").
            est = snap_estimate(profile);
            if est {
                cr = _crit("income", "Income", "met", 0.8, W_INCOME, False, "Someone 60+ or disabled: no gross-income test, and the net test is met (" + str(est["label"]) + ")", "why.income");
            } else {
                cr = _crit("income", "Income", "unknown", 0.45, W_INCOME, False, "Someone 60+ or disabled: no gross-income test; the net test after rent and medical costs decides");
            }
        } elif lim.get("assumed_household") and per > 0 and income <= limit + (int(lim.get("max_household", 0) or 0) - 1 if lim.get("max_household") else 7) * per {
            # Over the 1-person line, but household size is unknown and the
            # limit grows with every person: ask before ruling it out.
            need_n = 1 + int(math.ceil((income - limit) / float(per)));
            cr = _crit("income", "Income", "unknown", 0.5, W_INCOME, False, usd(income) + "/yr is over the limit for 1 person; it fits a household of " + str(need_n) + " or more (" + basis + ")");
            cfs.append({"key": "household", "effort": 1.0, "text": cf_text("household", lang, str(need_n))});
        } else {
            cr = _crit("income", "Income", "unmet", sigmoid(INCOME_K * (limit - income) / float(limit)), W_INCOME, False, usd(income) + "/yr is over " + basis);
            if lim.get("assumed_household") and per > 0 and not lim.get("max_household") {
                # Over the line for eight people, household size unknown. "You'd
                # qualify under $29,526" is the one-person line, wrong for a family.
                fits = 1 + int(math.ceil((income - limit) / float(per)));
                cr["detail"] = usd(income) + "/yr is over the limit unless your household has " + str(fits) + " or more people (" + basis + ")";
                if not (rule_id == "medicaid-rule" and ("senior" in flags or "disabled" in flags)) {
                    cr["hard"] = True;
                    cr["score"] = 0.0;
                }
                cfs.append({"key": "household", "effort": 5.0, "text": cf_text("household", lang, str(fits))});
            } else {
                cfs.append({"key": "income", "effort": (income - limit) / float(limit), "text": cf_text("income", lang, usd(limit), usd(income - limit))});
            }
            if lim.get("typical") and rule_id not in TYPICAL_STAYS_OPEN and income > limit * TYPICAL_FAR_OVER and not (rule_id == "medicaid-rule" and ("senior" in flags or "disabled" in flags)) {
                cr["hard"] = True;
                cr["score"] = 0.0;
            }
            # A known income over a strict limit is a "no", not a "maybe"
            # (outside judge, 2026-10-28: $360,000 a year read "possible" for
            # legal aid). Legal aid can stretch to 200% with expenses; Medicaid
            # for people 60+ or disabled runs on other tests.
            cap = float(HARD_INCOME_CAP.get(rule_id, 0.0));
            if cap > 0 and not lim.get("typical") and income > limit * cap and not (rule_id == "medicaid-rule" and ("senior" in flags or "disabled" in flags)) {
                cr["hard"] = True;
                cr["score"] = 0.0;
            }
            if rule_id == "snap-rule" and not ("senior" in flags or "disabled" in flags) {
                # SNAP's gross test is a gate, not a preference: over the
                # state's limit only a household with someone 60+ or disabled
                # can still qualify (outside review: 210% of poverty read
                # "possible 41%").
                cr["hard"] = True;
                cr["score"] = 0.0;
                cfs.append({"key": "snap_elderly", "effort": 1.0, "text": cf_text("snap_elderly", lang)});
                if "disability" not in asks { asks.append("disability"); }
            }
        }
        cr["source"] = str(lim.get("source", ""));
        if lim.get("note") { cr["note"] = str(lim["note"]); }
        if lim.get("typical") { cr["typical"] = True; }
        crits.append(cr);
    }

    se = season_rule(rule_id);
    if se and not se["open"] {
        cr = _crit("season", "Season", "unmet", 0.0, 0.0, True, str(se["detail"]));
        cr["source"] = "USDA Summer Food Service Program calendar";
        crits.append(cr);
        cfs.append({"key": "season", "effort": 9.0, "text": str(se["detail"])});
    }

    # The office has to decide: never "likely" (blind audit, 2026-11: a green card
    # held 2 years read "SNAP, likely 85%" with the caveat hidden in "Why?").
    office_decides = False;
    for g in program_gates(rule_id, profile) {
        gst = str(g["status"]);
        gc = _crit("gate", "Program rule", gst, 0.0 if gst == "unmet" else UNKNOWN_STATUS, 0.0, True, str(g["detail"]));
        gc["source"] = str(g["source"]);
        crits.append(gc);
        cfs.append({"key": "gate", "effort": 3.0 if gst == "unmet" else 0.5, "text": str(g["detail"])});
        if gst == "unknown" { office_decides = True; }
    }
    sr = status_rule(rule_id, profile);
    if sr {
        st = str(sr["status"]);
        if st == "unknown" and profile.get("citizenship") { office_decides = True; }
        cr = _crit("citizenship", "Status", st, 1.0 if st == "met" else (0.0 if st == "unmet" else UNKNOWN_STATUS), 0.0, True, str(sr["detail"]));
        if sr.get("change_note") { cr["note"] = str(sr["change_note"]); }
        cr["source"] = str(sr.get("source", "P.L. 119-21 (2025) immigrant-eligibility rules"));
        crits.append(cr);
        if st == "unmet" {
            cfs.append({"key": "citizenship", "effort": 2.0, "text": str(sr["detail"]) if lang != "es" else cf_text("citizenship_waiver", lang)});
        } elif st == "unknown" {
            asks.append("citizenship");
        }
    } elif bool(rule.get("citizenship_required", False)) {
        cit = str(profile.get("citizenship", ""));
        waiver = bool(re.search(r"immigra|lpr|refugee|asylee|qualified non-citizen|legal resident", (str(rule.get("exceptions", "")) + " " + str(rule.get("criteria_summary", ""))).lower()));
        if cit in ["citizen", "eligible_immigrant", "humanitarian", "citizen_or_lpr", "cuban_haitian_entrant", "cofa"] {
            crits.append(_crit("citizenship", "Status", "met", 1.0, 0.0, True, "Citizen or eligible immigrant"));
        } elif cit == "non_citizen" {
            crits.append(_crit("citizenship", "Status", "unmet", 0.0, 0.0, True, "Needs citizenship or an eligible immigration status"));
            cfs.append({"key": "citizenship", "effort": 2.0, "text": cf_text("citizenship_waiver" if waiver else "citizenship", lang)});
        } else {
            crits.append(_crit("citizenship", "Status", "unknown", UNKNOWN_HARD, 0.0, True, "Citizen or eligible immigrant required"));
            asks.append("citizenship");
        }
    }

    amin = int(rule.get("age_min", 0) or 0);
    amax = int(rule.get("age_max", 0) or 0);
    if amax > 0 and amax <= 19 {
        # Children's program: the age limit applies to the kids, not the parent.
        band = "ages " + str(amin) + "–" + str(amax);
        if amin >= 5 and re.search(BABY_RE, low_msg) and not re.search(SCHOOL_AGE_RE, low_msg) and not (0 < int(profile.get("age", 0)) and int(profile.get("age", 0)) <= amax) {
            crits.append(_crit("age", "Children", "unknown", 0.5, 0.0, True, "For children in school, " + band));
            targeted_unconfirmed = True;
        } elif "children" in flags or int(profile.get("household_size", 0)) >= 2 and re.search(TARGETS["children"][0], low_msg) {
            crits.append(_crit("age", "Children", "met", 1.0, 0.0, True, "For your children (" + band + ")", "why.children"));
        } elif int(profile.get("age", 0)) > 0 and int(profile.get("age", 0)) <= amax {
            crits.append(_crit("age", "Age", "met", 1.0, 0.0, True, str(profile.get("age", 0)) + " fits " + band));
        } else {
            crits.append(_crit("age", "Children", "unknown", 0.5, 0.0, True, "For children " + band));
            asks.append("children");
        }
    } elif amin > 0 or amax > 0 {
        age = int(profile.get("age", 0));
        band = ("ages " + str(amin) + "–" + str(amax)) if amax > 0 else ("age " + str(amin) + "+");
        if age > 0 {
            if age >= amin and (amax == 0 or age <= amax) {
                # "You're an adult" is no reason to pick a program.
                crits.append(_crit("age", "Age", "met", 1.0, 0.0, True, str(age) + " fits " + band, "why.age" if (amin > 21 or amax > 0) else ""));
            } else {
                crits.append(_crit("age", "Age", "unmet", 0.0, 0.0, True, "Open to " + band));
                cfs.append({"key": "age", "effort": 5.0, "text": cf_text("age", lang, band)});
            }
        } elif amin >= 60 and "senior" in flags {
            crits.append(_crit("age", "Age", "met", 0.9, 0.0, True, "Senior (" + band + ")", "why.age"));
        } elif amin >= 60 {
            # A seniors-only program is a targeting question, not a likely fit.
            crits.append(_crit("age", "Age", "unknown", 0.45, 0.0, True, "For people " + band));
            asks.append("age");
            targeted_unconfirmed = True;
        } elif amin <= 18 {
            crits.append(_crit("age", "Age", "met", 0.95, 0.0, True, "Adults " + band));
        } else {
            crits.append(_crit("age", "Age", "unknown", 0.45, 0.0, True, "Open to " + band));
            asks.append("age");
        }
    }

    minfam = int(rule.get("min_family_size", 0) or 0);
    if minfam > 1 {
        hh = int(profile.get("household_size", 0));
        if hh <= 0 {
            crits.append(_crit("household", "Household", "unknown", 0.5, W_HOUSEHOLD, False, "Needs a household of " + str(minfam) + "+"));
            asks.append("household");
        } elif hh >= minfam {
            crits.append(_crit("household", "Household", "met", 1.0, W_HOUSEHOLD, False, "Household of " + str(hh)));
        } else {
            crits.append(_crit("household", "Household", "unmet", hh / float(minfam), W_HOUSEHOLD, False, "Needs a household of " + str(minfam) + "+"));
            cfs.append({"key": "household", "effort": 4.0, "text": cf_text("household", lang, str(minfam))});
        }
    }

    residency = str(rule.get("residency_requirement", "none") or "none");
    if residency != "none" {
        where = str(profile.get("city", "") or profile.get("state", "") or profile.get("zip", ""));
        if where {
            crits.append(_crit("residency", "Residency", "met", 1.0, W_RESIDENCY, False, residency.title() + " residency — you're in " + where));
        } else {
            crits.append(_crit("residency", "Residency", "unknown", UNKNOWN_RESIDENCY, W_RESIDENCY, False, "Local " + residency + " residency required"));
            asks.append("location");
        }
    }

    targets = [str(t) for t in list(rule.get("targets", []) or []) if str(t) in TARGETS];
    off_topic = False;
    if targets {
        hit: list = [t for t in targets if target_hit(t, low_msg, flags) or any([target_hit(a, low_msg, flags) for a in TOPIC_ALSO.get(t, [])])];
        off_topic = (not hit) and all([t in TOPIC_TARGETS for t in targets]);
        # These topics are read in English and Spanish only. In another
        # language the category came from its own words, so show the programs
        # as a question rather than hide them all.
        unread = str(resource.get("category", "")) == "money" and str(profile.get("language", "") or "en") not in ["en", "es"] and not [t for t in targets if t in NOT_GUESSED];
        if unread { off_topic = False; }
        # A youth line for someone who is plainly an adult: a parent, or 18+.
        if targets == ["minor"] and not hit and ("children" in flags or int(profile.get("age", 0) or 0) >= 18) { off_topic = True; }
        miss: list = [t for t in targets if t not in hit];
        es = lang == "es";
        if not miss {
            phrase = ", ".join([TARGETS[t][2] for t in hit]);
            crits.append(_crit("situation", "Situation", "met", 1.0, W_SITUATION, False, "Built for " + phrase, "why.situation"));
            # A program designed for exactly this situation beats a general one.
            specificity = 1.3;
        } else {
            t0 = miss[0];
            targeted_unconfirmed = True;
            gate_extra = 1.0 if unread else TARGET_GATE;
            # A tax question can't be told from a job loss here; the urgent help goes first.
            if unread and "taxes" in targets { specificity = 0.7; }
            crits.append(_crit("situation", "Situation", "unknown", 0.3, W_SITUATION, False, "Built for " + TARGETS[t0][2]));
            if TARGETS[t0][1] { asks.append(TARGETS[t0][1]); }
            cfs.append({"key": "situation", "effort": 3.0, "text": cf_text("situation", lang, TARGETS[t0][3] if es else TARGETS[t0][2])});
        }
    } else {
        crits.append(_crit("situation", "Situation", "met", 0.85, W_SITUATION, False, "General program — no special situation required"));
    }

    # "WIC" typed on its own showed other food cards with WIC hidden (blind audit, 2026-11).
    named = rule_id in NAMED_PROGRAMS and bool(re.search(NAMED_PROGRAMS[rule_id], str(message).lower()));
    if named {
        specificity = 2.0;
        gate_extra = 1.0;
    }

    # CHIP Perinatal: in Texas a pregnancy is what this program covers.
    if rule_id == "chip-rule" and "pregnant" in flags and str(profile.get("state", "")) == "TX" {
        for c in crits {
            if c["key"] in ["age", "situation"] { c["status"] = "met"; c["score"] = 1.0; }
        }
        targeted_unconfirmed = False;
        gate_extra = 1.0;
    }

    # ---- combine: hard gates multiply, soft criteria average ----
    gate = gate_extra;
    soft_num = 0.0;
    soft_den = 0.0;
    known_w = 0.0;
    total_w = 0.0;
    for c in crits {
        w = 0.25 if c["hard"] else float(c["weight"]);
        total_w += w;
        if c["status"] != "unknown" { known_w += w; }
        if c["hard"] {
            gate = gate * float(c["score"]);
        } else {
            soft_num += float(c["weight"]) * float(c["score"]);
            soft_den += float(c["weight"]);
        }
    }
    # Never claim certainty: rules are applied from what the person said.
    p_elig = min(0.97, gate * (soft_num / soft_den if soft_den > 0 else 1.0));
    coverage = known_w / total_w if total_w > 0 else 1.0;
    hard_fail = len([c for c in crits if c["hard"] and c["status"] == "unmet"]) > 0;
    soft_unmet = len([c for c in crits if (not c["hard"]) and c["status"] == "unmet"]);

    # Abstention: never call a program "likely" on thin evidence.
    if hard_fail or p_elig < 0.2 {
        tier = "unlikely";
    } elif office_decides or targeted_unconfirmed or (coverage < 0.6 and p_elig >= 0.3) {
        tier = "needs_info";
    } elif p_elig >= 0.65 and soft_unmet == 0 {
        tier = "likely";
    } elif p_elig >= 0.35 {
        tier = "possible";
    } else {
        tier = "unlikely";
    }
    # These have rules this engine doesn't score, so being on topic isn't a yes.
    p_shown = p_elig;
    if rule_id in OFFICE_CHECKS and tier == "likely" {
        tier = "possible";
        p_shown = min(p_elig, 0.6);
    }

    capacity = str(resource.get("capacity", "open"));
    post = beta_posterior(int(rule.get("prior_approvals", 0) or 0), int(rule.get("prior_attempts", 0) or 0), capacity);
    cap_f = float(CAPACITY_FACTOR.get(capacity, 0.6));
    # Expected value, not just fit: a program with an estimable cash-like
    # benefit (SNAP) ranks by what it is worth to this household.
    benefit: dict = snap_estimate(profile) if rule_id == "snap-rule" and tier != "unlikely" else {};
    value_f = 1.0 + min(0.6, float(benefit.get("monthly", 0)) / 800.0) if benefit else 1.0;
    rank = p_elig * cap_f * specificity * value_f * (0.55 + 0.45 * float(post["ucb"]));
    # A rule that isn't met comes after one that is only unknown: a voucher over
    # its income line was listed above rent help that might fit.
    if soft_unmet and not named { rank = rank * 0.9; }

    cfs.sort(key=lambda c: dict : float(c["effort"]));
    return {
        "resource_name": str(resource.get("agency_name", "")),
        "category": str(resource.get("category", "")),
        "capacity": capacity,
        "p_eligible": round(p_shown, 3),
        "coverage": round(coverage, 2),
        "tier": tier,
        "office_decides": office_decides,
        "named": named,
        "built_for": bool(targets) and not targeted_unconfirmed,
        "match_score": int(round(p_shown * 100)),
        "approval": post,
        "rank_score": round(rank, 4),
        "criteria": crits,
        "counterfactual": cfs[0]["text"] if (cfs and tier != "likely") else "",
        "cf_effort": float(cfs[0]["effort"]) if cfs else 99.0,
        "benefit": benefit,
        "asks": asks,
        "contact_phone": str(resource.get("contact_phone", "")),
        "contact_email": str(resource.get("contact_email", "")),
        "address": str(resource.get("address", "")),
        "online_url": str(resource.get("online_url", "")),
        "description": str(resource.get("description", ""))[:180],
        "off_topic": off_topic,
        "languages_supported": list(resource.get("languages_supported", []))
    };
}

"""Category relevance weight for a resource given the parsed need."""
def category_weight(cat: str, profile: dict) -> float {
    if cat == str(profile.get("category", "")) { return 1.0; }
    if cat in list(profile.get("secondary", [])) { return 0.8; }
    return 0.0;
}

"""Whether a question is settled by something else they said: a status, or "just me", which leaves no children at home."""
def already_said(key: str, profile: dict) -> bool {
    # "I'm undocumented and need food stamps" was answered with "Are you a U.S. citizen?"
    if key == "citizenship" { return bool(profile.get("citizenship")); }
    return key == "children" and int(profile.get("household_size", 0) or 0) == 1 and "household" in list(profile.get("answered", []));
}

"""Score every resource, keep the relevant ones, rank, and pick the next question.

items: [{"resource": {...}, "rule": {...}, "form": {...}}] for the whole graph.
Crisis lines (988, DV hotline) are pinned first when the message shows risk.
"""
def rank_resources(items: list, profile: dict, message: str, limit: int = 6, lang: str = "en") -> dict {
    out = _rank(items, profile, message, limit, lang);
    # "I have no money" with no job loss, taxes or disability named: every cash
    # program is for one of those, so the list came back empty and nothing was
    # asked. SNAP and food help work like money, and SSI, SSDI and TANF turn on
    # a disability or children at home, so rank food too and ask about those.
    if str(profile.get("category", "")) != "money" or [s for s in out["ranked"] if not s["pinned"]] { return out; }
    second = dict(profile);
    second["secondary"] = list(profile.get("secondary", []) or []) + ["food"];
    out = _rank(items, second, message, limit, lang);
    flags = list(profile.get("flags", []));
    if out["ask"]["blocked"] { return out; }
    answered = list(profile.get("answered", []));
    for (key, known) in [("disability", ["disabled"]), ("children", ["children", "no_children", "pregnant"])] {
        if key not in answered and not already_said(key, profile) and not [f for f in known if f in flags] {
            out["ask"] = {"key": key, "gain": 1.0, "affects": 2, "blocked": False};
            break;
        }
    }
    return out;
}

def _rank(items: list, profile: dict, message: str, limit: int, lang: str) -> dict {
    flags = list(profile.get("flags", []));
    scored: list = [];
    for it in items {
        res = it["resource"];
        cat = str(res.get("category", ""));
        w = category_weight(cat, profile);
        name_low = str(res.get("agency_name", "")).lower();
        pinned = False;
        if ("self_harm" in flags or "self_harm_concern" in flags) and "988" in name_low { pinned = True; }
        # An overdose or a swallowed chemical: 911 leads, and this line tells
        # the person what to do while help comes.
        if "emergency" in flags and "poison control" in name_low and (re.search(str(TARGETS["poison"][0]), str(message).lower()) or profile.get("act_after")) { pinned = True; }
        # The hotline is the safety line; the legal-advocacy entry shares its
        # number and read as a mislabelled safety line when pinned.
        if "dv" in flags and "domestic violence hotline" in name_low { pinned = True; }
        if "dv_concern" in flags and "domestic violence hotline" in name_low { pinned = True; }
        # Lines for one group in one danger: named only when both show. 988's own
        # LGBTQ+ youth option ("press 3") ended July 2025 and was restored September 30,
        # 2026 (988lifeline.org/get-help; APA, 2026-10-05); it is in r.more_lines.
        # Needing a medicine isn't a poisoning: "need help with medicine" started at
        # Poison Control (blind audit, 2026-11).
        if "poison control" in name_low and "emergency" not in flags and not re.search(POISON_HAZARD, str(message).lower()) { continue; }
        if "stronghearts" in name_low {
            if not ([f for f in flags if f in ["dv", "dv_concern", "sexual_assault"]] and re.search(str(TARGETS["native"][0]), str(message).lower())) { continue; }
            pinned = True;
        }
        if "maternal mental health" in name_low {
            low_p = str(message).lower();
            if not re.search(PERINATAL_RE, low_p) and "perinatal_harm" not in flags { continue; }
            if "perinatal_harm" in flags or [f for f in flags if f in ["self_harm", "self_harm_concern", "emergency"]] or re.search(PERINATAL_MOOD_RE, low_p) { pinned = True; }
            else { continue; }
        }
        if "runaway safeline" in name_low {
            low_r = str(message).lower();
            young = "minor" in flags or 0 < int(profile.get("age", 0) or 0) < 18;
            if (young and re.search(RUNAWAY_RE, low_r)) or re.search(CHILD_GONE_RE, low_r) { pinned = True; }
            # A tenant isn't a runaway, and neither is someone with a light bill or
            # a flooded house (blind audit, 2026-11, F7). With nowhere to sleep and
            # no age given, it may be a young person.
            elif not young and not re.search(RUNAWAY_RE, low_r) and ("homeless" not in flags or re.search(str(TARGETS["tenant"][0]), low_r)) { continue; }
        }
        if "trevor project" in name_low {
            low_m = str(message).lower();
            if not (re.search(LGBTQ_RE, low_m) and int(profile.get("age", 0) or 0) < 25) { continue; }
            if "self_harm" in flags or "self_harm_concern" in flags { pinned = True; }
            # A young person thrown out for who they are, with no suicide words.
            elif ("minor" in flags or int(profile.get("age", 0) or 0) > 0) and re.search(THROWN_OUT_RE, low_m) { w = 0.9; }
            else { continue; }
        }
        danger = [str(t) for t in list(it["rule"].get("targets", []) or []) if str(t) in DANGER_TARGETS];
        if danger {
            if not [t for t in danger if t in flags] { continue; }
            pinned = True;
        } elif "adult protective" in name_low and (([f for f in flags if f in ["dv", "dv_concern", "emergency"]] and re.search(str(TARGETS["elder_abuse"][0]), str(message).lower())) or (re.search(ELDER_HARM_RE, str(message).lower()) and not re.search("by accident|accidentally|on accident|by mistake", str(message).lower()))) {
            pinned = True;
            danger = ["elder_abuse"];
        }
        elder_harm = re.search(ELDER_HARM_RE, str(message).lower()) and not re.search("by accident|accidentally|on accident|by mistake", str(message).lower());
        if "eldercare locator" in name_low and elder_harm { pinned = True; }
        # An eviction is a court case, and a dispute can become one: rent help alone isn't the whole answer.
        if w <= 0.0 and str(it["rule"].get("rule_id", "")) in TENANT_LEGAL_AID and category_weight("housing", profile) > 0.0 and re.search(EVICTED_RE + "|" + LANDLORD_RE, str(message).lower()) { w = 0.9; }
        if w <= 0.0 and not pinned { continue; }
        s = score_resource(res, it["rule"], profile, message, lang);
        s["form"] = it.get("form", {});
        s["pinned"] = pinned;
        s["tells"] = pinned or bool([t for t in list(it["rule"].get("targets", []) or []) if str(t) in TELLING_TARGETS]) or bool(re.search(TELLING_NAMES, name_low));
        if s["off_topic"] and not pinned { continue; }
        # The line for the specific danger comes before the general ones.
        lead = 13.0 if (pinned and "perinatal_harm" in flags and "988" in name_low) else ((12.0 if danger else 10.0) if pinned else 0.0);
        s["rank_score"] = round(float(s["rank_score"]) * (w if w > 0 else 1.0) + lead, 4);
        scored.append(s);
    }
    scored.sort(key=lambda s: dict : -float(s["rank_score"]));

    # A program a hard rule rules out (p ≈ 0) isn't a match: it stays a near
    # miss with its "you'd qualify if…" line, not a card in the list. It
    # used to fill the list once off-topic programs stopped padding it.
    top = [s for s in scored if s["pinned"] or not (s["tier"] == "unlikely" and float(s["p_eligible"]) < 0.05)][:limit];
    tiers: dict = {"likely": 0, "possible": 0, "needs_info": 0, "unlikely": 0};
    for s in scored {
        tiers[s["tier"]] = tiers[s["tier"]] + 1;
    }

    # Value of information: each unknown fact is worth the rank-weighted
    # eligibility mass it gates among the current top candidates.
    voi: dict = {};
    answered = list(profile.get("answered", []));
    crisis = any([f in flags for f in ["self_harm", "dv", "child_abuse", "sexual_assault", "trafficking", "emergency"]]);
    for (i, s) in enumerate(scored[:10]) {
        rw = 1.0 / (1.0 + i);
        if crisis { break; }
        for a in s["asks"] {
            if a in answered or already_said(str(a), profile) { continue; }
            voi[a] = voi.get(a, 0.0) + rw * (1.0 - float(s["coverage"]) + 0.2);
        }
    }
    ask_key = "";
    ask_gain = 0.0;
    for (k, v) in voi.items() {
        if v > ask_gain {
            ask_key = k;
            ask_gain = v;
        }
    }
    affected = len([s for s in scored[:10] if ask_key in s["asks"]]) if ask_key else 0;

    # Near misses worth explaining: the person's own need first, then the
    # smallest change that would flip them (a status rule before "ages 60+").
    need_cat = str(profile.get("category", ""));
    near_misses: list = sorted(
        [s for s in scored if s["tier"] in ["unlikely", "needs_info"] and s["counterfactual"]],
        key=lambda s: dict : (0 if s["category"] == need_cat else 1, float(s["cf_effort"]))
    )[:3];
    return {
        "ranked": top,
        "all_count": len(scored),
        "tiers": tiers,
        "near_misses": near_misses,
        # `blocked`: a danger turn asks nothing.
        "ask": {"key": ask_key, "gain": round(ask_gain, 3), "affects": affected, "blocked": crisis}
    };
}

"""Question text for a value-of-information key in the user's language."""
def question_for(key: str, lang: str) -> str {
    if lang not in ["en", "es"] and key and has_messages(lang) {
        return msg(lang, "q." + key);
    }
    table = QUESTIONS.get(lang if lang in ["en", "es"] else "en", QUESTIONS["en"]);
    return str(table.get(key, ""));
}
