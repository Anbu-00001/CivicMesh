# Maintenance plan: living with Jac, and leaving it if we have to

CivicMesh is written in [Jac](https://www.jac-lang.org/) (jaclang 0.15.1), a
young language with a small community. A reviewer called that out, fairly:
if nobody else can read, audit or maintain the code, good code is still a dead
end. This page explains why the project is not locked in, what's pinned, and how
a maintainer would move it off Jac, one layer at a time and with tests that
prove nothing changed.

## What is actually Jac-specific

| Layer | Lines, about | What it is | Jac-specific? |
|---|---:|---|---|
| `engine/` | 7,600 | Parsing, scoring, the policy tables, planning, routes, message catalogs, privacy scrubbing. Pure functions over dicts; the only imports are the standard library | **No.** `jac jac2py` turns it into plain Python that runs without Jac installed. CI does this on every push and runs the whole eval on the result |
| `casetools/`, `cmmcp/` | 1,300 | The engine as a typed library, and the MCP server over it | **No.** Plain Python over the engine, in the app or on the ejected copy |
| `data/` | JSON | The programs, their rules and links, and the message catalogs | No |
| `tests/golden*.json` | JSON | Cases and multi-turn conversations: the behaviour spec | No. A rewrite in any language can be checked against them |
| `walkers/` + `graph/` | 2,700 | Graph I/O: store the case, run the pipeline, snapshot, delete | Yes. This is Jac's object-spatial model (nodes, edges, walkers) on jac-scale's SQLite store. `jac eject` outputs Python, but it still imports the jaclang runtime |
| `llm/` | 330 | Two model calls via byllm (an optional summary, and a routing call that is off by default) plus translation with an operator's own model | Partly. byllm sits on litellm; the calls are small and replaceable with plain litellm |
| `components/`, `frontend.*` | 5,300 | The web client (jac-client, compiled to React) | Yes, but `jac eject` outputs a standard React + Vite project |

So the decisions that matter, like who is eligible, which question comes next
and what the crisis line says, live in the part that is already portable. The
Jac-specific part is plumbing.

## Escape hatches, verified

1. **Engine → Python, on every push.** `tools/eject_engine.sh` transpiles
   `engine/*.jac` and the eval harness with `jac jac2py`, fails if the output
   mentions `jaclang`, and runs the eval with a Python that has no Jac
   packages. Every check passes, the same as in the Jac run. The `portable` CI
   job runs it on every push. One trap: `jac2py` prints through a terminal
   console that hard-wraps long lines at the terminal width, which turns long
   regex literals into a `SyntaxError`. The script sets `COLUMNS=100000`; do
   the same if you run `jac2py` by hand. The Python is uploaded as the `civicmesh-engine-python` artifact,
   so a copy of the logic in a mainstream language is always one click away.
2. **Whole project → Python + JavaScript.** `jac eject . -o ../civicmesh-ejected`
   writes a `backend/` (Python) and a `frontend/` (React + Vite). Tried on
   27 September 2026: it works. 34 of the 51 backend files still import the
   jaclang runtime, all in the walker and graph layer.
3. **Rewrite the graph layer if needed.** The walker layer is mostly
   "load the person's nodes, call the engine, write the verdicts". The graph is
   small: one person, their needs, and the programs with rules and forms. It maps
   onto SQLite tables or NetworkX without loss. The HTTP contract to keep is the
   walker endpoints the client calls. `tests/e2e_http.py` pins that contract
   and runs in CI against the production Docker image.

## Keeping the current stack healthy

- **Everything is pinned.** `requirements.txt` pins every package, including
  `jaclang==0.15.1`, `jac-scale==0.2.17`, `jac-client==0.3.15`, `byllm==0.6.7`
  and `litellm==1.82.6`. The Docker image is reproducible from it.
- **Upgrades come as pull requests, tested.** Dependabot opens one weekly pull
  request for GitHub Actions and security-only pull requests for Python
  packages, and CI runs the full suite on each. Python version bumps are off:
  jaclang and byllm pin litellm and its dependencies exactly, so a grouped bump
  of the other 50 packages couldn't even install. `main` is protected: nothing
  lands without a pull request that passes the engine, portable and end-to-end
  jobs.
- **The Jac stack is held at those pins on purpose.** The first grouped Jac
  upgrade (jaclang 0.16.7, jac-scale 0.2.31, jac-client 0.3.25, byllm 0.6.19)
  passed the engine and portable jobs but failed end-to-end: the new jac-scale
  starts in microservice mode, its gateway listens on port 8000 instead of 7860,
  and the walker services never report healthy, so the app doesn't serve.
  Dependabot ignores the Jac packages until that migration is done on a branch.
  CI's end-to-end job shows when it works; then delete the `ignore` block in
  `.github/dependabot.yml`.
- **Known Jac quirks are written down where they're worked around:**

  | Quirk (jaclang 0.15.1) | Workaround | Where |
  |---|---|---|
  | The typed-query topology index goes stale after a walker's first write | `topology_index = false` | `jac.toml` |
  | `report` also prints every report to stdout, so user text reached the server logs | swap in a non-printing `log_report` after walkers load | `walkers/log_privacy.jac` |
  | litellm's NIM provider drops `max_retries`, so SDK retries stack into 40 s waits | pin the OpenAI SDK to zero retries | `llm/stubs.jac` |
  | Walker entry points match the type `` `Root ``, not the instance `root` | — | noted in `walkers/forget.jac` |
  | `jac test` exits 0 when a test fails (found 2026-11-05) | read the `OK` result line, not the exit code | CI and the local gate do this; any new script that calls `jac test` must too |
  | In the CLI's local store (`jac run` / `jac test`), removing an edge or node leaves a dangling reference: the third process to open the store fails with "EdgeAnchor … is not a valid reference". Reproduced with a 30-line script and no app code. The jac-scale server persists deletions correctly: verified by deleting a visitor, restarting the container three times, and reusing both that visitor and another one | tests start from a clean store (`rm -rf .jac/data` in CI; locally `docker run --tmpfs /w/.jac/data …`) | `.github/workflows/ci.yml` |

- **Tests that don't need Jac knowledge to read.** The goldens are JSON, and the
  end-to-end script is stdlib Python. The translation review sheet
  (`tools/review_sheet.py`) is stdlib Python too.

## Keeping the program data correct

Benefit rules change every fiscal year, and phone numbers and links drift.
Two jobs keep the catalog honest, and CI enforces the first:

- **Contacts, weekly by machine and twice a year by hand.**
  `.github/workflows/freshness.yml` runs the check below with `--strict` every
  Monday and opens an issue when a page returns 404 or 410, or when a page that
  answers no longer shows its number. A shielded page is not a failure. (Until
  2026-12-31 the step piped its output through `tee` without `pipefail`, so it
  could never fail.) GitHub switches scheduled workflows off in a public
  repository after
  [60 days without activity](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#schedule),
  so after a quiet spell look at the Actions tab. From
  `civicmesh/`, run `python3 tools/check_contacts.py`. It fetches each program's
  page and dates the record in `data/verification.json` when the page answers and
  shows the listed number. Anything else keeps its old date, and the run ends with
  a list of what a person has to open, and by when: about half of the government
  pages refuse scripted requests. When you check one by hand, record what you saw
  under `contact_manual` (`checked`, `how`, `source`); the number on another
  official page counts, and say so if the linked page itself wasn't opened.
  `tests/check_verification.py` fails CI when a program has no record, its newest
  contact check is over six months old, or its rules check is over a year old. The
  first run (2026-10-27) found three numbers that belonged to someone else and two
  dead links, so don't skip the hand checks. In January 2027, 59 of the 76 were
  confirmed again. **The other 17 need a person with a browser by April 29, 2027**,
  or CI fails; the tool lists them.
- **Every January, one new row in three tables.** They are in
  `engine/policy.jac`, newest row first. Each row has its own start date, so add
  it as soon as the figures are published:

  | Table | Published by | What it changes |
  |---|---|---|
  | `SSA_YEARS` | SSA, in October | the SSI payment and the SSDI earnings limit |
  | `MSP_SAVINGS` | CMS, in November | the savings limit for the Medicare Savings Programs |
  | `FPL_YEARS` | HHS, in mid-January | every limit based on the poverty line, and the dollar amounts in the Medicare Savings Programs note |

  SNAP, school meals and the Marketplace start using new guidelines on fixed
  days (October 1, July 1 and November 1), which `FPL_STARTS` holds. The EITC
  table and the VITA guideline follow the tax year: they come from the IRS's
  October revenue procedure and are still typed in by hand.
  `tests/check_policy.jac` pins all of these, so a change is deliberate.
  `python3 tools/check_figures.py` lists what is due and when. The weekly
  workflow runs it and opens an issue once something is overdue.
- **Twice a year, USDA's SNAP chart.** States join, leave and change their limits
  at any time. In November 2026 Idaho and Indiana were gone from it, the Virgin
  Islands had gone to 200%, and nothing here had noticed. `SNAP_BBCE` and
  `SNAP_SAVINGS` hold the
  [chart](https://www.fns.usda.gov/snap/broad-based-categorical-eligibility), and
  `tools/check_figures.py` asks for a new look after six months.
- **In June 2027, the Medicaid work rule.** 31 states, counting D.C., have
  chosen not to end anyone's coverage over it through June 30, 2027. The app
  stops saying so on July 1. Re-read
  [KFF's tracker](https://www.kff.org/medicaid/medicaid-work-requirements-tracker-overview/)
  before then and update the `MEDICAID_WORK_*` tables.
- **Rules, every October and after any new law.** USDA publishes SNAP's
  October COLA around August; HHS publishes poverty guidelines in January;
  HUD publishes income limits around April. Update `engine/policy.jac`, then
  run both oracles against PolicyEngine US (`tools/oracle_policyengine.py`
  for SNAP, `tools/oracle_programs.py` for Medicaid, CHIP, school meals and
  WIC; setup is in each file's docstring) and record the result under `rules`
  in `data/verification.json`. A disagreement is a lead: check the published
  source before changing either side.

## Keeping the MCP server current

- **A change to what an assistant sees** (a tool's name, description or schema)
  fails `tests/check_mcp.py` until `python tests/check_mcp.py --write` has
  rewritten `tests/mcp_tools.json`. Read that diff as you would a change to the
  app's wording: a model acts on it.
- **Packages.** Edit `requirements.mcp.txt`, then run
  `python3 civicmesh/tools/hash_requirements.py`. The server's packages are apart
  from the app's, so its SDK can move ahead of the one jac-scale pins.
- **A new protocol version** comes with the SDK. Add it to `ERAS` in
  `tests/check_mcp.py` and keep the older handshake until clients have moved.

## When a model is retired

Hosted models vanish with little warning. NVIDIA retired gpt-oss-20b on
2026-11-18 and Gemma 4 on 2026-11-24, and its trial terms let it do that at any
time. No answer depends on a model, so nobody is left without one: the optional
summary under English answers just stops.

**How you find out.** The `models` job in `freshness.yml` checks every Monday
and opens an issue. The running app checks at boot and every six hours: the log
says `civicmesh_models: reduced; gone: …`, `/healthz` shows
`optional.ai_summary_models`, and the Telemetry tab names the models left. While
one is left, nothing needs doing in a hurry.

**What to do.**

1. `python3 civicmesh/tools/check_models.py --call` says which are gone. `--call`
   makes one tiny request each and needs `NVIDIA_NIM_API_KEY`: the public list
   alone still named two models that refused our key.
2. Pick a candidate from <https://build.nvidia.com/models> and run it on
   made-up cases, from `civicmesh/`:
   `CIVICMESH_LLM_MODELS=nvidia_nim/<owner>/<model> jac run tools/bench_models.jac`
3. **Read every summary it prints.** The guards catch a wrong number, an added
   program or a promise. They can't tell that a sentence is bad advice.
4. Add a row to `data/models.json` with the date and the result, remove the dead
   one, and run the tests. To change models on a running copy without a
   release, set `CIVICMESH_LLM_MODELS` instead; it replaces the whole list.

If none is worth using, leave the list with what works, or empty. The app then
stops promising a summary and says nothing else.

A public deployment needs a provider whose terms allow production use. NVIDIA's
[trial terms](https://assets.ngc.nvidia.com/products/api-catalog/legal/NVIDIA%20API%20Trial%20Terms%20of%20Service.pdf)
(1.2, 1.4) don't.

## For a new maintainer

Jac reads like Python with braces. Start with `engine/`: it's plain functions,
and `COLUMNS=100000 jac jac2py engine/score.jac` shows the Python equivalent of any file. Then
read `walkers/intake.jac`, the per-turn pipeline. Run `jac run tests/eval_engine.jac`
before and after every change. CI runs it too, along with the catalog, privacy,
walker and HTTP checks.
