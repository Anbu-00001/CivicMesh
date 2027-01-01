# Privacy notice

**Last updated: 1 January 2027.** What changed: there is now a way to use
CivicMesh through an AI assistant, with its own section below. The app's answer is no longer sent
anywhere to be translated, and a summary is only written under English answers. More
programs are left out of the saved plan because their name alone says what you told us.
Your browser no longer sends your message a second time for the summary. Two
corrections: a crisis line you were shown is not saved with your plan, and hasn't been
since 20 November 2026; and a restart does erase the saved data when the app runs on
Hugging Face's free tier.

CivicMesh helps people find housing, food, healthcare and legal-aid programs.
Many of the people who use it are in a hard spot. Some are immigrants, some are
leaving an abusive home, and some are thinking about hurting themselves. So this
notice says plainly what happens to what you type. Every statement below is
checked by an automated test, listed at the end.

CivicMesh is an open-source student project. It is **not** a government agency,
a law firm or a benefits office, and using it does not apply you for anything.

## The short version

- **You don't need to tell us who you are.** There's no sign-up. Your browser
  gets a random login (like `visitor_k3j9x2`) the first time you visit. We never
  ask for your name, Social Security number, A-number, address or phone number.
- **Your words are not saved.** Our server reads your message to find programs,
  then keeps only what it understood: the kind of help, how urgent it is, your
  household size and income. It never keeps what you typed.
- **Your words are not sent to any AI model.** The optional short summary under
  an English answer is written from the app's own answer (program names, phone
  numbers, the next step), not from your message.
- **Crisis messages get a fixed answer.** If you write about hurting yourself or
  about abuse, fixed code answers with the right hotline.
- **You can delete everything.** Open *Private by design* under the chat box and
  choose **Delete my data**.
- **Coming back shows nothing from before.** Your words were never kept, and
  when the page opens it doesn't show your earlier case either, so someone who
  uses this device after you won't see it. The programs you were matched with,
  and any status you set, are in the **Action Plan** tab until you delete them.
- **Quick exit.** The red button at the top, or pressing Shift three times,
  jumps to a weather site right away. The Back button won't bring the chat back.
  On the huggingface.co page the app sits inside Hugging Face's page, which it
  isn't allowed to close: Quick exit blanks the chat and (from the button) opens
  the weather site in a new tab, but the Hugging Face tab stays open. Use the
  direct link, https://anbu-00001-civicmesh.hf.space, for the full exit.
- **Private session.** If you write about hurting yourself or about abuse, or
  if you switch it on under the chat box, this browser keeps nothing about the
  conversation once you close the tab. The server copy is different: closing
  the tab does not erase it. **Delete my data**, or Quick exit in a private
  session, erases it, and otherwise it goes 30 days after your last message.
- **No ads, no tracking, no selling.** There are no analytics scripts and no
  advertising cookies.

## What is kept, and where

| What | Kept where | For how long |
|---|---|---|
| What the engine understood from your messages: the kind of help, urgency, household size, yearly income, your language, and your ZIP code if you gave one. Not your words, your immigration status, or your location beyond ZIP | Our server, in a graph database under your random login | Until you press **Delete my data**, or 30 days after your last message, whichever comes first. On Hugging Face's free tier it also goes when the app restarts |
| The programs in your plan (saved as applications you can mark applied, approved or denied) and an automatic quality score for each answer. Shown to you but never saved: crisis lines, and programs whose name alone says what you told us (help for survivors of violence, HIV care, help with alcohol or drugs, help for runaways or LGBTQ+ young people). The score's label is built from the engine's reading, not your words | Same | Same |
| The conversation so far (so a follow-up answer can build on it) | Your browser, sent along with each new message and used in memory only | Until you start a new case or close the page |
| Your random login (username and a hashed password, nothing about you) | Our server's user list, and your browser's local storage (in a private session, only the open tab) | Until you press **Delete my data**, or 30 days after your last message. Delete my data removes the login from the server along with the case, and the server turns its token away from then on, so a copied login no longer signs in. The server keeps only a one-way hash of that token, with its expiry date, until it expires |
| Your picked language | Your browser's local storage | Until you clear it or press Delete my data |
| Anonymous counts: how many chats, which languages, which kinds of help, response times | Our server's memory. Visitor IDs are one-way hashed | Until the server restarts |
| Abuse-protection counters: your connection's address, and a one-way hash of your random login, each with a request count | Our server's memory only; never written to disk or to the logs | Until the limit's window passes (at most 10 minutes after your last request), or the server restarts |
| A copy of an answer, so a double-tapped Send doesn't run twice | Our server's memory only | 3 seconds for a chat answer, 60 seconds for a summary |
| Server logs | Our hosting provider | Which kind of request came in and whether it worked, plus counts of refused requests. Never your address, your login or what you wrote |

A job runs every hour and removes every visitor, case and login with no new
message for 30 days. The
database writes changes to a side file (a write-ahead log) first. Delete my
data folds that file back into the database straight away, unless a request
is reading the database at that moment, in which case the next checkpoint does
it, usually minutes later. Space freed inside the database file can keep
fragments of a deleted case until the database reuses it. On Hugging Face's
free tier the disk itself is temporary: everything on it is lost whenever the
app restarts, and it restarts after about two days without visitors. On other
hosting, a restart erases nothing on disk.

## What leaves our server

Deciding which programs fit you never uses an outside service, and neither does
writing the answer, in any language. One optional feature uses a hosted AI model
from **NVIDIA** (the NVIDIA API Catalog) or **Groq**, and only when the person
running the app has added a key for it:

- **A short summary under an English answer.** The model receives the kind of
  need ("food, immediate") and the app's answer: program names, how likely each
  one is, their phone numbers, the first step and the follow-up question. It
  does **not** receive your message, your income, household size, location or
  immigration status. No summary is written for a crisis message, for an answer
  in another language, or when no program was found.

Nothing is sent to be translated. The code can still translate the app's answer
for languages we have no pre-written text for, but only with a model that the
person running it names (`CIVICMESH_POLYGLOT_MODELS`), and it comes with none.

Your message itself is never sent. The code has an off-by-default switch
(`CIVICMESH_MODEL_READS_MESSAGES=1`) that lets someone running their own copy
send messages the engine can't understand to a model. That's meant only for
models whose terms allow personal data. The public demo doesn't turn it on.
With the switch on, identifiers are removed first and crisis messages are still
never sent. The removal is pattern matching, and its misses are measured (see
below).

**Why we built it this way.** NVIDIA's API Trial Terms of Service forbid sending
"personal data", "protected health information" (§2.6(a)), and "any personal
information relating to an identifiable individual, financial, health or
governmental information" (§4.3). They also say NVIDIA may keep submitted content
for security logging (§2.4) and may use it, without identifying users, "to
improve NVIDIA products and services, including AI models" (§3.3). The only
responsible way to use that service with people in crisis is to not send what
they write.

**Local office lookups.** For housing, health and legal answers where you gave
a state, the app asks public map services for nearby offices: the city and
state go to HUD's map service (services.arcgis.com, run by Esri) and HRSA's
(gisportal.hrsa.gov). Nothing else about you is sent.

**Hugging Face** hosts the app and sees ordinary web traffic, such as your IP
address. Its privacy policy applies to that.

## If you use CivicMesh through an AI assistant

CivicMesh can also be added to an assistant such as Claude or Copilot, as a small
program (an MCP server) that runs on your own computer. Everything above is about
the app. This way is different in one respect that matters:

- **The assistant sees everything you type to it**, and it is usually a model run by
  a company. That company's privacy terms cover it, not this notice. In the app, no
  model sees your words.
- **The CivicMesh program gets only facts**, such as a household size or a state,
  not your message. It stores nothing, writes no log and opens no connection.
- **The assistant's program may keep a history** of the chat and of what it asked
  CivicMesh. Quick exit, Private session and Delete my data don't reach it.

If someone might look through your computer, or you'd rather no company had the
conversation, use the app. Details: [docs/MCP.md](./docs/MCP.md#privacy).

## What we can't promise

- The app's answer, which is what gets summarized, says what kind
  of help was found, for example programs for survivors of violence. It carries
  no name, words or contact details, but it isn't nothing.
- The identifier scrubber, used only when the operator switch above is on,
  catches the forms in our tests: Social Security and A-numbers, U.S. and
  international phone numbers, emails, card numbers, dates of birth (numeric and
  spelled out), street addresses, school names, and names introduced as "I'm …",
  "Soy …", "my daughter …" or "my landlord …". It does not catch a bare name
  ("Rosa needs food"), a school or church named on its own ("the church on
  Maple"), or a phone number spoken in parts. That's why nothing in the public
  demo depends on it.
- This is a demo on free hosting, without the security review or legal
  agreements (such as a HIPAA business associate agreement) that a real benefits
  office would have. Don't use it for anything you'd need to prove later.
- Answers in every language but English, Spanish included, were translated by machine and
  haven't been checked by native speakers yet. The app says so under each
  answer and can show you the English original.

## Requests from the government or anyone else

We keep as little as possible so there's little to hand over. There are no
names, no messages, no immigration status and no contact details, and cases are
erased 30 days after the last message. Crisis lines and the programs whose name
says too much aren't saved (the table above lists them). A saved plan can still say
something about you: if you ask about an old conviction, it can include the
record-sealing clinic. If we ever received a legal demand for user data, we would
say so here, as far as the law allows.

## Children

CivicMesh is meant for adults and families looking for help. It doesn't knowingly
collect anything about children beyond the household size a parent gives.

## Questions and changes

Open an issue at https://github.com/Anbu-00001/CivicMesh/issues, and please
**don't include anything about your own situation**, because issues are public.
If this notice changes, the date at the top changes, and the history is in the
repository.

---

*For developers: the tests behind each statement*

| Statement | Test |
|---|---|
| Words not stored; the stored need is the engine's reading | `tests/test_privacy_graph.jac`, E2E P1 and P3 |
| Words not sent to a model; unroutable messages ask instead | E2E P11 (`llm.sync_used` false); the summary function in `llm/stubs.jac` takes the language and the app's answer, and has no parameter for the message |
| A crisis line is never saved with the plan, the matches or the quality score | `tests/test_privacy_graph.jac` |
| A program whose name tells what you disclosed (violence, HIV, alcohol or drugs, runaways) is shown, never saved | `tests/test_privacy_graph.jac` `a_program_that_tells_is_shown_and_not_stored` |
| An answer copy leaves memory when its seconds are up, even if no other request arrives | `tests/test_cmguard.py` `WholeRequests` |
| Your browser's request for a summary carries the engine's answer and nothing you typed | `tests/test_privacy_graph.jac` `a_summary_request_carries_nothing_the_person_typed`, `tests/browser_model.py` |
| A model provider's own error text never reaches the page | `tests/test_privacy_graph.jac` `a_providers_error_text_stays_on_the_server` |
| Crisis messages: no routing call, no narration | E2E P4–P5, `tests/test_privacy_graph.jac` |
| Quick exit leaves, Back doesn't return, a private exit leaves a fresh identity and erases the case; inside the huggingface.co frame it blanks the chat | `tests/browser_e2e.py` in CI (headless Chrome, including Hugging Face's iframe sandbox); `frontend.impl.jac` `quickExit` |
| Summary facts carry no income, household, location or status | `facts_for` in `walkers/eligibility.jac` |
| Opening the page again shows the welcome and its examples, nothing about an earlier case | `tests/browser_e2e.py` check 6 (headless Chrome, a real reload) |
| Delete my data removes the case, and only yours | E2E P8–P10, `tests/test_privacy_graph.jac` |
| Delete my data removes the login, and its token is refused afterwards | E2E P9, browser 3e, `tests/test_retention.py`, `tests/test_cmguard.py` `test_delete_my_data_ends_the_login` |
| Server logs hold no user text | CI "Server logs hold no user text" step (`walkers/log_privacy.jac`) |
| Client-error reports are never logged; security logs are aggregate counts with no addresses or ids | `tests/security_e2e.py` S14–S15 (`cmguard/gateway.py`, `cmguard/telemetry.py`) |
| Counters forget an address or login once its window passes | `tests/test_cmguard.py` `test_idle_keys_are_forgotten` |
| Model keys never appear in responses, pages, scripts or logs | `tests/security_e2e.py` S14 (dummy keys planted in CI) |
| Scrubber: what it catches, what it misses | `tests/check_privacy.jac` (gated cases + printed known misses) |
| The MCP server takes facts, not messages, repeats nothing it was sent, writes nothing but protocol messages, and works with no network and a read-only disk | `tests/check_mcp.py`, run in CI against the built program and its Docker image |
| The library under it has no network, file, log or model call | `tests/check_casetools.py` `check_it_only_computes` |
