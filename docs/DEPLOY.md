# Deploying CivicMesh

The live copy runs on a Hugging Face Docker Space: `git push hf main` builds the root `Dockerfile` there, and the app listens on 7860. No key is needed. With `NVIDIA_NIM_API_KEY` (the name litellm reads) as a Space secret, English answers get an optional AI summary; NVIDIA licenses its free key for testing, not production, and can end access at any time ([terms](https://assets.ngc.nvidia.com/products/api-catalog/legal/NVIDIA%20API%20Trial%20Terms%20of%20Service.pdf), 1.2, 1.4 and 11.2). Weigh that before putting it on a public app; a paid subscription, or a provider whose terms cover production, settles it. The answer itself never depends on the key. Never delete and recreate the Space: Hugging Face now asks for a paid plan to create a Docker Space ([its docs](https://huggingface.co/docs/hub/spaces-overview), read 2026-12-31). The rest of this page covers Render, the other path that has been tried, on its free tier with no credit card, from a clean machine to a live URL in about 15 minutes.

## What you get on Render's free plan

- **0.5 vCPU / 512 MB RAM** Docker web service
- **No credit card required** — sign up with GitHub
- **Sleeps after 15 min of inactivity** — first request after wake takes ~30 s
- **No persistent disk** — the container filesystem survives sleep/wake but is wiped on redeploys
- **Public HTTPS URL** at `https://<service-name>.onrender.com`

What this means for CivicMesh: the SQLite anchor store at `civicmesh/.jac/data/anchor_store.db` keeps the graph between sleep and wake. When you push new code (redeploy), the graph is wiped and `SeedWalker` re-runs on the first request — which is idempotent and rebuilds the demo data. User sessions created on the live URL are lost across redeploys; this is acceptable for a demo.

## Prerequisites

1. **A GitHub account** with this repo pushed to it (public or private).
2. **(Optional) A model key**, only for the AI summary under English answers: a free NVIDIA trial key from <https://build.nvidia.com> for testing, or a Groq key.

## One-time setup

1. **Push the repo to GitHub.** The Render blueprint (`render.yaml`), `Dockerfile`, and `.dockerignore` must all be on the branch you're going to deploy from (default: `main`).

2. **Sign up at <https://render.com>** with your GitHub account. No card prompt.

3. **New → Blueprint** in the Render dashboard. Connect your CivicMesh repo. Render reads `render.yaml` and previews the service it's about to create — confirm.

4. **Secrets are optional.** Render asks for the ones flagged `sync: false` in `render.yaml`; leave them blank for an app with no model at all.

5. Click **Manual Deploy → Deploy latest commit**.

First deploy takes ~6–8 minutes (Render pulls Python 3.12, installs the byllm/litellm/jaclang stack, then `jac build` compiles the React client). Subsequent deploys are faster.

## Verify

Once Render shows **Live**, open `https://civicmesh.onrender.com/cl/app` (substitute your service name). There is no shared login: each browser gets its own anonymous account on first load. Try:

| Prompt | What you should see |
|---|---|
| *"I need food assistance for my family"* | NavigationWalker plan — SNAP, WIC, food bank with phone numbers |
| *"Who do I call for a domestic-violence safe house?"* | Leads with **1-800-799-7233** |
| *"Necesito ayuda con la renta"* | Spanish input → Spanish reply |
| *"இன்று நான் எங்கே உணவு பெறுவது?"* | Tamil, routed without an LLM → food programs, the whole answer in Tamil |
| *"I lost my job and need legal help to avoid eviction"* | routes to **legal** + housing, with local housing authorities from HUD open data |

If you get a generic "Page Not Found" right after deploy, the container is mid-boot. Wait 30 s and reload.

## What the image does

The container runs as uid 1000, not root, and bun comes from a pinned release checked against its SHA-256. `HEALTHCHECK` calls `/healthz` every 30 seconds. If a platform mounts a volume over `civicmesh/.jac`, it must be writable by uid 1000.

Rate limits and tokens live in one process, so run one instance. Two instances would each count separately, and a token issued by one would fail on the other.

## Memory and rate-limit notes

- **512 MB is tight** but fits because no model runs on the server and the eligibility engine is pure Python-level math.
- **NVIDIA NIM free tier** rate-limits at ~40 RPM. With a key, an English chat turn makes at most **one** LLM call, the background summary, and it never contains the person's message. A message the engine can't place gets a "what do you need?" question, with no model call; only an operator who sets `CIVICMESH_MODEL_READS_MESSAGES=1` adds a routing call that reads it. Rate limits don't block answers: at worst the summary is skipped.
- **Sleep behavior:** if you set a `healthCheckPath`, use `/healthz` (the blueprint uses Render's TCP check). Render pings it every minute. If the page returns 200, the service is considered awake. To prevent sleep during a scheduled demo, hit any page yourself (or use a cron-ping service like [cron-job.org](https://cron-job.org)) in the 15 min leading up to it.

## Abuse protection settings

The container starts `python -m cmguard.serve`: a gateway on the public port in
front of jac-scale on 127.0.0.1 (see the README's "Security notes"). Every
setting below is optional. The defaults suit a free Hugging Face Space (2 vCPU,
one process) and sit well above what real visitors do; per-address limits are
generous because a library or shelter can put many people behind one address.

**Secrets.** Generated per boot when unset; set them only if logins should
survive a restart (they otherwise end with the rest of a free Space's state).

| Variable | Purpose |
|---|---|
| `CIVICMESH_JWT_SECRET` | Signs login tokens. At least 32 characters; jac-scale's public default is refused. jac.toml reads it and the server won't start without it |
| `CIVICMESH_SIGNING_KEY` | Signs the narration and translation tokens |
| `SYSTEM_USER_PASSWORD` | jac-scale's internal scheduler account |

**Monitoring.** Point an uptime monitor at `/healthz`. It answers 503 and names the failed check (`data`, `disk`, `database`, `engine`), and the change is logged as `civicmesh_health_degraded`. `optional.ai_summary_models` says how the summary models are doing and never causes a 503: `off` (no key), `ok`, `reduced` (some retired, the next one answers), `none` (all retired) or `key_refused`. `CIVICMESH_RETENTION_DAYS` (default 30, 0 turns it off) removes idle visitors, checked hourly.

**Client address.** `CIVICMESH_TRUSTED_PROXY_HOPS` (default `1` on a Hugging Face Space, otherwise `0`): how many
`X-Forwarded-For` entries the proxy in front appends. Hugging Face appends one
(verified). Behind your own proxy, set this to the number of proxies. Left at `0`
behind one, every visitor shares one address and its limits. The header is only read when the
direct peer is a private address.

**Rate limits.** Token buckets written `COUNT/SECONDS` (a burst of COUNT,
refilled over SECONDS). Override any cell with
`CIVICMESH_RL_<CLASS>_<SCOPE>`, e.g. `CIVICMESH_RL_CHAT_IP=150/60`, or `off`.
Body caps: `CIVICMESH_BODY_MAX_<CLASS>` (bytes). Timeouts:
`CIVICMESH_TIMEOUT_<CLASS>` (seconds).

**Cross-origin and framing.** `CIVICMESH_ALLOWED_ORIGINS` (comma-separated,
empty by default) lists the origins whose browsers may read API answers; every
other origin gets no CORS headers. `CIVICMESH_FRAME_ANCESTORS` (default
`'self' https://huggingface.co`) is the CSP `frame-ancestors` list: the Space
page frames the app from huggingface.co, and nothing else may.

| Class | Routes | Per address | Per visitor | Server-wide | Max body | Timeout |
|---|---|---|---|---|---|---|
| `static` | pages, scripts, images, API docs | 600/60 | — | 12000/60 | — | 30 s |
| `health` | /healthz | 60/60 | — | 600/60 | — | 5 s |
| `register` | POST /user/register | 20/600 | — | 1200/600 | 2 KB | 15 s |
| `login` | POST /user/login | 60/600 | — | 900/600 | 2 KB | 15 s |
| `me` | GET /user/me | 180/60 | 40/60 | 3000/60 | — | 10 s |
| `chat` | IntakeWalker | 90/60 | 40/60 | 600/60 | 64 KB | 40 s |
| `guest` | GuestIntakeWalker (no account, nothing stored, 8 slots of its own) | 90/60 | — | 1500/60 | 64 KB | 20 s |
| `model` | NarrateWalker, LocalizeWalker | 60/60 | 12/60 | 180/60 | 32 KB | 60 s |
| `external` | LocalHelpWalker (open-data lookups) | 30/60 | 8/60 | 200/60 | 8 KB | 30 s |
| `light` | Memory, GraphSnapshot, Impact, Platform, ReflectionRead walkers | 240/60 | 60/60 | 4000/60 | 8 KB | 20 s |
| `seed` | SeedWalker | 40/600 | 6/600 | 400/600 | 4 KB | 30 s |
| `forget` | ForgetWalker | 20/600 | 4/600 | 200/600 | 4 KB | 20 s |
| `sink` | POST /cl/__error__ (dropped) | 10/60 | — | 120/60 | 8 KB | — |

**Concurrency and shape.**

| Variable | Default | Meaning |
|---|---|---|
| `CIVICMESH_INFLIGHT_PER_IP` | 6 | API requests in flight per address; the next one waits up to `CIVICMESH_QUEUE_WAIT_S` |
| `CIVICMESH_INFLIGHT_GLOBAL` | 16 | API requests in flight to jac-scale in total |
| `CIVICMESH_INFLIGHT_MODEL` | 6 | Narration/translation requests in flight |
| `CIVICMESH_INFLIGHT_GUEST` | 8 | Guest requests in flight (`GuestIntakeWalker`), in a pool of their own |
| `CIVICMESH_QUEUE_WAIT_S` | 3 | How long a request waits for a slot before a 503 |
| `CIVICMESH_BODY_READ_S` | 15 | Deadline for receiving a request body |
| `CIVICMESH_JSON_MAX_DEPTH` / `_NODES` / `_STRING` | 12 / 5000 / 20000 | JSON shape caps |
| `CIVICMESH_DEDUP_CHAT_S` / `CIVICMESH_DEDUP_MODEL_S` | 3 / 60 | How long an identical request from the same visitor reuses the first answer |
| `CIVICMESH_TOKEN_TTL_S` | 900 | Lifetime of narration/translation tokens |
| `CIVICMESH_MAX_CONNECTIONS` | 256 | Open connections the gateway accepts |
| `CIVICMESH_LIMITER_MAX_KEYS` | 50000 | Entries per limiter table (idle entries are forgotten after their window) |
| `CIVICMESH_SECURITY_LOG_S` | 60 | Interval of the aggregate security log line |

**Model budget.** Counts every model call the app makes: each model a pool
falls back through, and each parallel translation segment. When it refuses,
narration and translation are skipped and the deterministic answer is
unaffected.

| Variable | Default | Meaning |
|---|---|---|
| `CIVICMESH_LLM_MAX_PER_MIN` | 30 | Model calls per minute (NVIDIA's free tier allows about 40) |
| `CIVICMESH_LLM_MAX_PER_HOUR` | 600 | Model calls per hour |
| `CIVICMESH_LLM_MAX_PER_DAY` | 4000 | Model calls per day |
| `CIVICMESH_LLM_MAX_TOKENS_PER_DAY` | 2000000 | Estimated tokens per day (prompt length / 4 + requested output, corrected by reported usage) |
| `CIVICMESH_LLM_MAX_REQUEST_TOKENS` | 8000 | Largest single request |
| `CIVICMESH_LLM_MAX_CONCURRENT` | 4 | Model calls at once |
| `CIVICMESH_NARRATE_TIMEOUT_S` | 10 | Seconds each model gets for a summary (the answer is already on screen, so nobody waits for it). All the listed models together must fit in the gateway's 60 s limit for model calls |
| `CIVICMESH_MODEL_CHECK_S` | 21600 | How often the app compares its models with the provider's public list. `0` turns the check off |
| `CIVICMESH_LLM_WAIT_S` | 2 | Wait for a free slot before refusing |
| `CIVICMESH_LLM_BREAKER_FAILURES` | 5 | Consecutive failures that open the circuit |
| `CIVICMESH_LLM_BREAKER_COOLDOWN_S` / `_MAX_COOLDOWN_S` | 60 / 900 | Open time, doubling on each re-trip up to the maximum |
| `CIVICMESH_LLM_RETIRE_S` | 21600 | How long a model the provider answers 404 or 410 for is skipped (it never counts toward the breaker). What to do then: [MAINTENANCE.md](./MAINTENANCE.md#when-a-model-is-retired) |
| `CIVICMESH_LLM_SLOW_SKIP_S` | 300 | How long a model that timed out twice in a row is skipped while another model stands behind it. Those timeouts never count toward the breaker; a model with nothing behind it is never skipped |
| `CIVICMESH_LLM_DISABLED` | 0 | `1` turns every model call off (deterministic answers only) |

## Updating

```bash
git push origin main
```

Render auto-deploys on push (because `autoDeploy: true` in `render.yaml`). Watch the build in the Render dashboard → Logs.

## Tearing down

In the Render dashboard: Service → Settings → **Delete Service** at the bottom. Removes the deployment; the GitHub repo is untouched.

## If Render doesn't fit (alternatives)

| Platform | Free? CC? | Sleeps? | Notes |
|---|---|---|---|
| **Render** *(default here)* | yes / no | yes (15 min) | This guide |
| **Koyeb** | yes / typically no, but recently asking for one on some accounts | **no** | Deploy by pointing at the same `Dockerfile`. No card requested → great if you can get past sign-up. |
| **Hugging Face Spaces (Docker SDK)** | existing Spaces yes; creating one now needs a paid plan | after 48 hours without use | 2 vCPU, 16 GB of memory; the disk is lost at every restart |
| **Fly.io** | trial $5 credit then pay-as-you-go | no | Best UX but now requires a card after the trial |

The `Dockerfile` and `.dockerignore` are portable — any of these platforms can run the same image. Only the platform-specific config file (`render.yaml`, `fly.toml`, etc.) needs to change.

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Build fails on `pip install` | RAM during install | Render's free-tier build has more RAM than runtime — should pass. If not, comment unused deps in `requirements.txt`. |
| `jac build app.jac` step hangs > 8 min | bun downloading deps | First build is slow; subsequent builds reuse cached layers. |
| No AI summary under an answer | No key, a language other than English, no program found, or every model retired | Nothing is missing from the answer. `/healthz` and the Telemetry tab say which; see [MAINTENANCE.md](./MAINTENANCE.md#when-a-model-is-retired) |
| Wrong language detected | missing marker words | add the case to `civicmesh/tests/golden_i18n.json`, then the words to `civicmesh/engine/i18n.jac`; run `jac run tests/eval_engine.jac` |
| Long pause on first request | Service was asleep | Expected; wait ~30 s |
