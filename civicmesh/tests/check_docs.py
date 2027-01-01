"""Numbers and links in the documents, compared with the code and the files.

    python3 civicmesh/tests/check_docs.py

Counts in the README drifted from the code before (blind audit, section 8),
and then the ones in docs/ did. Every number below is compared with what it
counts, and every relative link must lead somewhere. HISTORY, STATUS, the
Devpost write-up and the demo script are dated records: their links are
checked, their numbers are not.
"""
import glob
import json
import os
import re
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
APP = os.path.join(ROOT, "civicmesh")


def doc(path):
    return open(os.path.join(ROOT, path), encoding="utf-8").read()


def data(*path):
    return json.load(open(os.path.join(APP, *path), encoding="utf-8"))


def lines(*patterns):
    files = [f for p in patterns for f in glob.glob(os.path.join(APP, p))]
    return sum(len(open(f, encoding="utf-8").read().splitlines()) for f in files)


langs = len(glob.glob(os.path.join(APP, "data", "i18n", "*.json")))
progs = len(data("data", "resources.json")["resources"])
keys = len([k for k in data("data", "i18n", "en.json") if not k.startswith("_")])
suites = {os.path.basename(f): len(data("tests", os.path.basename(f))["cases"])
          for f in glob.glob(os.path.join(APP, "tests", "golden*.json")) if "conversations" not in f}
cases = sum(suites.values())
talks = data("tests", "golden_conversations.json")["conversations"]
turns = sum(len(t["turns"]) for t in talks)
fails = []


def claim(path, pattern, actual, near=0.0, floor=0):
    """Each number the pattern finds must be the actual one, within `near` of
    it, or (floor) rounded down to that step. Finding none fails too: a
    reworded sentence would otherwise switch its check off."""
    found = re.findall(pattern, doc(path))
    if not found:
        fails.append(f"{path}: nothing matches {pattern!r}; reword the check with the sentence")
    for raw in found:
        n = int(raw.replace(",", ""))
        ok = n <= actual < n + floor if floor else abs(n - actual) <= near * actual
        if not ok:
            fails.append(f"{path}: says {raw} where the code has {actual:,} ({pattern})")


# The page asks the server how many languages have a catalog; a number typed
# into it said 51 long after it was wrong.
for f in glob.glob(os.path.join(APP, "components", "*.jac")):
    for hit in re.findall(r"\b\d+ (?:machine-drafted |more )?languages\b", open(f, encoding="utf-8").read()):
        if not hit.startswith("75 "):  # the ones with a lexicon
            fails.append(f"{os.path.basename(f)}: \"{hit}\" will drift; use what PlatformWalker sends")

README = doc("README.md")
MENU = 111
for n in set(re.findall(r"\b(\d+) menu languages without a catalog\b", README)):
    if int(n) != MENU - langs:
        fails.append(f"README says {n} menu languages have no catalog; there are {MENU - langs}")
for n in set(re.findall(r"\b(\d+) (?:machine-drafted )?languages\b", README)) - {"75", "111"}:
    if int(n) != langs:
        fails.append(f"README says {n} languages; there are {langs} catalogs")
for n in set(re.findall(r"\b(\d+) (?:national |federal |federal and national )?(?:programs|services)\b", README)):
    if int(n) != progs:
        fails.append(f"README says {n} programs; the catalog has {progs}")

claim("README.md", r"\bmore than ([\d,]+) cases", cases, floor=100)
claim("README.md", r"badge/eval-(\d+)%2B%20cases", cases, floor=100)
claim("README.md", r"\b(\d+) multi-turn conversations", len(talks))
claim("README.md", r"C2%B7%20(\d+)%20conversations", len(talks))
claim("README.md", r"conversations, (\d+) suites", len(suites) + 1)
claim("README.md", r"\b(\d+)-case crisis suite", suites["golden_crisis.json"])
claim("README.md", r"\b(\d+)-case danger suite", suites["golden_danger.json"])
claim("CONTRIBUTING.md", r"\b0 of (\d+) catalogs", langs - 1)
claim("docs/TRANSLATION_REVIEW.md", r"\bin (\d+) languages besides English", langs - 1)
claim("docs/TRANSLATION_REVIEW.md", r"\b(\d+) strings each", keys)
claim("docs/ARCHITECTURE.md", r"resources\.json \((\d+) programs\)", progs)
claim("docs/ARCHITECTURE.md", r"\bchips in (\d+) languages", langs)
claim("docs/ENGINE.md", r"\*\*(\d+)\*\* with a message catalog", langs)
claim("docs/MCP.md", r"which of the (\d+) programs", progs)
claim("docs/MAINTENANCE.md", r"\| `casetools/`, `cmmcp/` \| ([\d,]+) \|", lines("casetools/*.py", "cmmcp/*.py"), near=0.1)
claim("docs/MAINTENANCE.md", r"\| `engine/` \| ([\d,]+) \|", lines("engine/*.jac"), near=0.1)
claim("docs/MAINTENANCE.md", r"\| `walkers/` \+ `graph/` \| ([\d,]+) \|", lines("walkers/*.jac", "graph/*.jac"), near=0.1)
claim("docs/MAINTENANCE.md", r"\| `llm/` \| ([\d,]+) \|", lines("llm/*.jac"), near=0.1)
claim("docs/MAINTENANCE.md", r"\| `components/`, `frontend\.\*` \| ([\d,]+) \|", lines("components/*.jac", "frontend.*jac"), near=0.1)
for name, n in sorted(suites.items()):
    claim("docs/EVALUATION.md", r"\| `" + re.escape(name) + r"` \| (\d+) \|", n)
claim("docs/EVALUATION.md", r"\| `golden_conversations\.json` \| (\d+) \(", len(talks))
claim("docs/EVALUATION.md", r"\((\d+) turns\)", turns)

# The tools a client sees (tests/mcp_tools.json, held to the server by
# tests/check_mcp.py) are the ones the document lists, and no others.
tools = {t["name"] for t in data("tests", "mcp_tools.json")["tools"]}
listed = set(re.findall(r"(?m)^\| `(\w+)` \|", doc("docs/MCP.md")))
if listed != tools:
    fails.append(f"docs/MCP.md lists {sorted(listed)}; the server has {sorted(tools)}")

# These say what a check covers, not how many cases it has: nothing compares
# a number typed here with the code.
for path in ("CONTRIBUTING.md", "SECURITY.md", ".github/pull_request_template.md", ".github/workflows/ci.yml"):
    for hit in re.findall(r"\b\d[\d,]* (?:golden |HTTP |unit |attack )?(?:cases|checks|conversations|tests|simulations)\b", doc(path)):
        fails.append(f"{path}: \"{hit}\" will drift; leave the number out")


def anchors(text):
    """GitHub's heading anchors."""
    seen, out = {}, set()
    for head in re.findall(r"^#{1,6} +(.+?) *$", re.sub(r"(?ms)^```.*?^```", "", text), re.M):
        slug = re.sub(r"[^\w\- ]", "", re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", head).lower()).replace(" ", "-")
        out.add(slug if slug not in seen else f"{slug}-{seen[slug]}")
        seen[slug] = seen.get(slug, 0) + 1
    return out


pages = [os.path.relpath(f, ROOT) for f in glob.glob(os.path.join(ROOT, "*.md")) + glob.glob(os.path.join(ROOT, "docs", "*.md"))
         + glob.glob(os.path.join(ROOT, ".github", "*.md"))]
checked = 0
for path in sorted(p for p in pages if p != "scratchpad.md"):
    text = re.sub(r"(?ms)^```.*?^```", "", doc(path))
    for target in re.findall(r"\]\(([^)\s]+)\)", text) + re.findall(r"(?:href|src)=\"([^\"]+)\"", text):
        if re.match(r"[a-z][a-z0-9+.-]*:", target):
            continue
        checked += 1
        file, _, part = target.partition("#")
        full = os.path.normpath(os.path.join(ROOT, os.path.dirname(path), file)) if file else os.path.join(ROOT, path)
        if not os.path.exists(full):
            fails.append(f"{path}: link to {target} leads nowhere")
        elif part and full.endswith(".md") and part not in anchors(open(full, encoding="utf-8").read()):
            fails.append(f"{path}: {target} has no such heading")

print(f"docs: {langs} catalogs, {progs} programs, {cases:,} cases, {len(talks)} conversations, {checked} links")
for f in fails:
    print("  FAIL " + f)
print("  " + ("PASS" if not fails else f"FAIL ({len(fails)})"))
sys.exit(1 if fails else 0)
