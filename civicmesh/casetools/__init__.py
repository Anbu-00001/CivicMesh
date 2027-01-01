"""CivicMesh's engine as a small library: typed facts in, typed answers out.

    from casetools import Facts, screen
    answer = screen(Facts(needs=["food"], danger_signs=["none"], state="OH", household_size=3))

Two callers: the MCP server (cmmcp/) and the app. It is plain Python over
engine/*.jac, so it runs inside the app (Jac imports it, and Python can import
the engine once jaclang is loaded) and outside it on the ejected engine
(tools/eject_engine.sh). Everything is computed on the spot: no model, no
storage, no network, no log.
"""

from casetools.facts import (PERSONAL, SHAREABLE, Facts, Income, from_profile, mark_of, to_profile, without_personal)
from casetools.tools import (MissingFact, UnknownProgram, compare_incomes, crisis_help, explain, find_programs, question, screen, screen_case)

__all__ = ["PERSONAL", "SHAREABLE", "Facts", "Income", "MissingFact", "UnknownProgram", "compare_incomes", "crisis_help", "explain", "find_programs",
           "from_profile", "mark_of", "question", "screen", "screen_case", "to_profile", "without_personal"]
