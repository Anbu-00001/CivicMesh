# Reviews by people outside the project

No crisis counselor, benefits lawyer or native speaker has reviewed CivicMesh yet, and the blind audits so far were done by AI models. This page is for the people who could change that. Each review below is a small, finished piece of work, and nobody needs to read code.

## The packets

The packets are made from the engine at the moment you run this, so they show the answers as they are. With Python 3.12 on Linux or macOS:

```bash
cd civicmesh && sh tools/build_mcp.sh
PYTHONPATH=../dist/civicmesh-mcp ../dist/civicmesh-mcp/.venv/bin/python tools/review_packet.py counselor > counselor.md
```

| Who | Packet | What to judge | Time, roughly |
|---|---|---|---|
| Crisis counselor | `counselor` | For each of twelve dangers: the first sentence, the lines and their order. Is it right, and could it do harm? | 1 hour |
| Benefits lawyer or caseworker | `lawyer` | Twelve households. Each verdict has the rule as the app states it. Agree, or what is the right rule and where is it published? | 2 hours |
| Native speaker | `python3 tools/review_sheet.py <language code>` | The crisis sentences first, then the rest. [TRANSLATION_REVIEW.md](./TRANSLATION_REVIEW.md) explains it | 1 hour for the crisis sentences |
| Anyone with a browser | `contacts` | The program pages that turn scripts away. Is the program still described there, with this number? | 30 minutes |

Send the filled-in packet to the maintainer, or open an issue. Please leave out anything about a real client or caller. What you find is fixed with a test, and your name, role and the date go next to what you reviewed if you want them there. Until then the README goes on saying that nobody has.

## A blind audit

A blind audit answers one question: what does the app do with messages its makers have never seen? The project's own suites can't say. The rules were written with them in view.

**Who.** Someone who hasn't read the code, the test cases or the earlier findings. That rules out the maintainer, and any AI session that has worked on the project or can open this folder. Give them this section, a running copy and nothing else.

**How.**

1. Write the messages first, in the words real people use, before seeing a single answer. Next to each, write down the line that should come first, or "not a danger". Mix in ordinary requests and sayings that only sound dangerous ("this rent is killing me"). Never copy a real person's message.
2. Aim for 100 or more in each group you want a number for: suicide, violence at home, children, older adults, other languages, no danger at all. With 100 messages, a result of 70% means somewhere between 60% and 78%.
3. Start a copy and run them. A line that starts with `+ ` goes on with the conversation above it; try danger that comes up in the second or third message too.

   ```bash
   docker build -t civicmesh .
   docker run --rm -d -p 127.0.0.1:7860:7860 -e CIVICMESH_RL_CHAT_IP=600/60 -e CIVICMESH_RL_CHAT_USER=600/60 civicmesh
   python3 civicmesh/tools/audit_run.py messages.txt > answers.md
   ```

   The script only talks to your own machine. Please don't test the public link: people may be using it.
4. Mark each answer: **right line** first, **general line only**, **wrong line**, or **nothing**. For ordinary messages, note the ones that were treated as a danger. Then open the app on a phone and do ten of them by hand, because what fits on the screen matters as much as the words.

**What to report.** For each group: how many messages, how many in each mark, and the worst five answers word for word. Give the version (`git rev-parse HEAD`) and say who or what did the audit.

**Afterwards.** The result goes into [STATUS.md](./STATUS.md) as it is, good or bad. Once the project has seen the messages they can guard against old mistakes, but they can't measure anything again. The next audit needs new ones, and if possible a new auditor.

The last one, in November 2026, gave 4 out of 10 for use by someone in crisis with nobody watching. In a first message, the right line came first for 60% of 375 English crisis messages. Nothing measured since then replaces that number.
