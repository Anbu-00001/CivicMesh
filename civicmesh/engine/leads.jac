"""Crisis lines: which one leads, and the sentence that says so.

One table for the app (EscalationWalker) and for the typed tools (casetools/),
so the two can't send a person to different numbers. Chosen in code, with no
model: a self-harm message must get 988 first, every time.
"""

import from engine.messages { msg, has_messages }
import from engine.i18n { language_info }

glob LEADS: dict = {
    "self_harm": ("988 Suicide and Crisis Lifeline", "988", "free, 24/7, confidential crisis counseling", "consejería de crisis gratuita, 24/7 y confidencial"),
    "dv": ("National Domestic Violence Hotline", "1-800-799-7233", "24/7 safety planning and emergency shelter placement", "planificación de seguridad y refugio de emergencia 24/7"),
    "food": ("2-1-1", "211", "nearest food bank, pantry and SNAP office", "banco de comida, despensa y oficina de SNAP más cercanos"),
    "housing": ("2-1-1", "211", "same-night shelter placement and rental help referrals", "refugio para esta noche y ayuda con la renta"),
    "healthcare": ("2-1-1", "211", "sliding-scale clinics and Medicaid enrollment", "clínicas de pago según ingresos e inscripción en Medicaid"),
    # LSC publishes no public intake line (1-800-815-9614 could not be traced
    # to it; outside judge, 2026-10-28): 2-1-1 refers to local legal aid.
    "legal": ("2-1-1", "211", "free civil legal aid near you", "asistencia legal civil gratuita cerca de usted"),
    "money": ("2-1-1", "211", "cash aid, child care help and your state's unemployment office", "ayuda en efectivo, ayuda con el cuidado infantil y la oficina de desempleo de su estado"),
    # Checked on each line's own site, 2026-10-28.
    "emergency": ("911", "911", "emergency medical help and police, right now", "ayuda médica de emergencia y policía, ahora mismo"),
    "child_abuse": ("Childhelp National Child Abuse Hotline", "1-800-422-4453", "24/7 help for children being hurt and for adults worried about a child", "ayuda 24/7 para niños que sufren maltrato y para adultos preocupados por un niño"),
    "trafficking": ("National Human Trafficking Hotline", "1-888-373-7888", "24/7 confidential help if someone is forced or held to work or to have sex; text 233733", "ayuda confidencial 24/7 si alguien es obligado o retenido para trabajar o tener sexo; texto 233733"),
    "sexual_assault": ("RAINN National Sexual Assault Hotline", "1-800-656-4673", "24/7 confidential support after sexual assault", "apoyo confidencial 24/7 después de una agresión sexual")
};
# Which line leads when several dangers show at once: life first.
glob LEAD_ORDER: list = ["emergency", "self_harm", "child_abuse", "trafficking", "sexual_assault", "dv"];

# These lines interpret 200+ languages for free
# (988lifeline.org/interpretation-services; thehotline.org).
glob INTERPRETED: list = ["self_harm", "dv", "child_abuse", "trafficking", "sexual_assault"];

"""The danger that leads, or the need's own line (2-1-1) when nothing shows danger."""
def lead_key(flags: list, category: str) -> str {
    danger = [k for k in LEAD_ORDER if k in flags];
    return danger[0] if danger else (category if category in LEADS else "housing");
}

"""[the line in `lang`, the same line in English], the second empty in English.

The English original rides along: the number and instructions of a crisis line
must be checkable by anyone who reads English.
"""
def lead_lines(key: str, lang: str) -> list {
    lead = LEADS[key];
    es = lang == "es";
    line = ("Llame a " if es else "Call ") + ("la Línea 988 de Prevención del Suicidio y Crisis" if (es and key == "self_harm") else lead[0]) + ": " + lead[1] + " — " + (lead[3] if es else lead[2]) + ".";
    line_en = "";
    if es {
        line_en = msg("en", "esc.call", {"name": lead[0], "phone": lead[1], "what": msg("en", "esc." + key)});
    }
    if lang not in ["en", "es"] and has_messages(lang) {
        line = msg(lang, "esc.call", {"name": lead[0], "phone": lead[1], "what": msg(lang, "esc." + key)});
        line_en = msg("en", "esc.call", {"name": lead[0], "phone": lead[1], "what": msg("en", "esc." + key)});
        if key in INTERPRETED {
            speak = {"language": str(language_info(lang)["name"])};
            line = line + " " + msg(lang, "esc.interp", speak);
            line_en = line_en + " " + msg("en", "esc.interp", speak);
        }
    }
    return [line, line_en];
}
