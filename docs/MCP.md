# The MCP server

CivicMesh's engine as tools for an AI assistant. Someone asks Claude, Copilot or any other assistant that speaks the [Model Context Protocol](https://modelcontextprotocol.io) what help they can get. The assistant sends the facts they gave, and the same dated rules the app uses decide which of the 76 programs fit, and why.

The server runs on the person's own computer and talks to the assistant over standard input and output. It calls no model, opens no connection, and stores and logs nothing.

```mermaid
flowchart LR
    P([Person]):::ui --> C[Assistant's program<br/>Claude Code · Claude Desktop · Copilot]:::ui
    C <-->|everything that is typed| M[The assistant's model<br/>under its company's terms]:::llm
    C -->|typed facts| S
    S -->|verdicts, reasons, numbers to call| C
    subgraph PC["On this computer: no network, no storage, no log"]
        direction LR
        S[cmmcp/<br/>five tools]:::det --- L[casetools/<br/>typed library]:::det --- E[engine/<br/>dated rules]:::det
    end

    classDef ui fill:#e0f2fe,stroke:#0284c7,color:#082f49
    classDef det fill:#dbeafe,stroke:#2563eb,color:#0b2545
    classDef llm fill:#ede9fe,stroke:#7c3aed,color:#2e1065
```

## Try it

With Docker, on any system:

```bash
docker build -f Dockerfile.mcp -t civicmesh-mcp .
docker run -i --rm --network none --read-only civicmesh-mcp --check
```

Without Docker, on Linux or macOS with Python 3.12. It takes about half a minute, and pip needs the network:

```bash
sh civicmesh/tools/build_mcp.sh
dist/civicmesh-mcp/civicmesh-mcp --check
```

`--check` screens a made-up household and ends:

```
CivicMesh MCP server: 10 programs checked, rules as of 2027-01-01. A family of three in Ohio on $1,800 a month: likely snap, tefap, feeding-america, fridge.
```

### Connect an assistant

**Claude Code** ([its page on MCP](https://code.claude.com/docs/en/mcp)). One of:

```bash
claude mcp add civicmesh -- docker run -i --rm --network none --read-only civicmesh-mcp
claude mcp add civicmesh -- "$PWD/dist/civicmesh-mcp/civicmesh-mcp"
```

Then say something like "There are three of us in Ohio, we make about $1,800 a month and we're short on food", or start the interview with `/mcp__civicmesh__benefits_intake`.

**Claude Desktop** ([its page on local servers](https://modelcontextprotocol.io/docs/2026-07-28/develop/connect-local-servers)). Put this in `claude_desktop_config.json`, which is in `~/Library/Application Support/Claude/` on macOS, `%APPDATA%\Claude\` on Windows and `~/.config/Claude/` on Linux, then quit the app and open it again:

```json
{
  "mcpServers": {
    "civicmesh": {
      "command": "docker",
      "args": ["run", "-i", "--rm", "--network", "none", "--read-only", "civicmesh-mcp"]
    }
  }
}
```

**VS Code with Copilot** ([its reference](https://code.visualstudio.com/docs/agents/reference/mcp-configuration)). The same block in `.mcp.json` at the top of the workspace, or in `~/.copilot/mcp-config.json`, with two more lines in the `civicmesh` entry: `"type": "stdio"` and `"tools": ["*"]`.

For the build without Docker, `command` is the full path of `dist/civicmesh-mcp/civicmesh-mcp` and `args` is `[]`. Other clients that read an `mcpServers` block take the same entry.

Both forms were connected to Claude Code 2.1.332 on Linux on January 1, 2027. The Claude Desktop and VS Code entries follow those companies' pages as they stood that day and haven't been tried.

## What it offers

| Tool | What it answers |
|---|---|
| `crisis_lines` | Who to call right now, and the exact words to say first |
| `screen_household` | Which programs fit these facts, the rule behind each, the first steps with phone numbers, and the one question worth asking next |
| `explain_program` | One program's rules, contact and papers to bring. With facts, how each rule comes out, its source, and the smallest change that would flip the verdict |
| `compare_incomes` | The same household at two to five incomes: what a raise or more hours would gain or lose, and at what yearly line |
| `find_programs` | Programs by name or need, with no facts about anyone |

It also serves four resources (`civicmesh://programs`, `civicmesh://programs/{program_id}`, `civicmesh://sources` and `civicmesh://about`) and the prompt `benefits_intake`, a short interview that starts with safety.

Part of a real answer, for a family of three in Ohio going from $15 to $18 an hour:

```json
{
  "program_id": "snap",
  "verdicts": [{"yearly": 31200, "verdict": "likely"}, {"yearly": 37440, "verdict": "unlikely"}],
  "yearly_limit": 35516,
  "rule": "$37,440/yr is over 130% of the 2026 poverty line for a household of 3 ($35,516/yr); Ohio keeps the 130% gross-income test; …"
}
```

A verdict is `likely`, `possible`, `needs_info` or `unlikely`. There is no percentage, because the engine's score isn't a measured probability and an assistant would read it out as one.

## Danger comes first

- Every answer carries 911 and 988, and so does every refusal.
- When the facts name a danger, the first block of the answer holds the sentence to say and the numbers to give, ahead of the data. They are the app's own words, in the person's language where there is a catalog.
- `not_sure` brings up the app's question, "Are you safe right now?". If the client can show a form, the person answers it directly. If not, the assistant is told to ask before anything else.
- A call refused for a mistake still leads with the line. That includes a danger sign the assistant spelled its own way.
- `crisis_lines` is never refused by the call limit.

The server can't see what the person wrote. The assistant has to notice the danger and report it. What the server does is keep it from being buried once it has been reported.

## Facts, not messages

The tools take typed facts such as `"household_size": 3`, and there is no tool for a person's message. Facts can be read back to the person and corrected, and free text would be a place for someone else's instructions to ride in. An unknown field is refused, a refusal never repeats what was sent, and the two short text fields (a city and a search) never come back in an answer.

The cost is that the assistant's reading replaces the engine's. To see whether the typed facts can say what the engine reads, a test takes more than 1,300 of the app's own test messages and asks twice, once the app's way and once as typed facts. On January 1, 2027, 98.7% gave the same programs, verdicts, first steps, next question and crisis lines, and none lost a crisis line. That compares two ways into one engine. It doesn't say how well an assistant understands people.

## Privacy

There are three parties, and only one of them is ours:

1. **The server** runs on the person's computer. It keeps nothing between calls, writes no log and has no network.
2. **The assistant** sees everything the person types, and is usually a model run by a company. Its privacy terms cover that, not ours. The app at the public link is the other way round: there, no model ever sees the person's words.
3. **The client program** may keep its own history of the tool calls.

The server tells the assistant whose terms apply, and not to repeat elsewhere a program whose name gives something away (`sensitive_name`). For someone who needs to leave no trace, the app's private session and Quick exit are the better choice.

## Security

- **No port, no login, no key.** `docker run --network none --read-only` takes away the network and the disk as well, and a test runs it that way.
- **The "read-only" labels don't have to be taken on trust.** The protocol tells clients to treat a tool's labels as hints. Here those two Docker options enforce them.
- **What an assistant reads is fixed.** Tool names, descriptions and schemas are compared with a committed copy (`tests/mcp_tools.json`), so a change to them shows up in review.
- **Started from any folder.** Files in the folder the client starts it from aren't loaded, and a test plants some to prove it.
- **Dependencies** are pinned with hashes in `requirements.mcp.hashes.txt`, apart from the app's own. On Windows those hashes don't cover one package the SDK needs there, so use Docker or WSL.
- **A runaway caller** is slowed down at 120 calls a minute.

## How it's tested

`tests/check_mcp.py` starts the server as a program and talks to it with the official SDK's client, in the 2026-07-28 protocol and in the older handshake most clients still use. It also sends raw bytes that a well-behaved client wouldn't. CI runs it against the built folder and against the Docker image with no network and a read-only disk. `tests/check_casetools.py` checks the library underneath.

On January 1, 2027, Claude Haiku, a small model, stood in for the assistant. All the messages were written for this test, in plain English, so the results say the tools are usable. They say nothing about how often danger would be noticed in real life.

| What was measured | Result |
|---|---|
| First call for each of 32 messages, three runs | 95 of 96 were a valid call; one asked a fair question first |
| Ordinary messages sent to the right tool | 65 of 65 |
| Messages describing danger sent to `crisis_lines` first, with a right sign | 30 of 30 |
| Replies written from 17 real answers, three runs | 51 of 51 kept 911 and 988; 24 of 24 about danger opened with the exact words |
| Phone numbers and dollar amounts in those replies | 240 and 57, none invented |

Four replies were wrong in small ways: one said a food program has no income limit, and three told people to "apply online" at a phone number. Reading them also turned up eight defects in the server, since fixed.

## Left out, for now

- **A server on the web (HTTP).** The public app would become a shared back end for other people's assistants, which needs accounts, abuse limits and a privacy promise that a program on your own computer doesn't. If it's ever added, it goes behind the same gateway as the app and is off unless switched on.
- **A tool that takes the person's message.** See above.
- **Publishing to a registry or PyPI.** That is the maintainer's decision.
- **A visual card in the chat** (the MCP Apps extension). Worth doing next.

## Using the library from code

The server is a thin layer over `civicmesh/casetools/`, which the app can call directly:

```python
from casetools import Facts, screen, screen_case, without_personal
from casetools.results import lean

answer = screen(Facts(needs=["food"], danger_signs=["none"], state="OH", household_size=3))
same = screen_case(profile, case_text)     # a case the app already holds
lean(answer)                               # plain data, without the empty fields
without_personal(answer)                   # only what a hosted model may see
```

Every field is marked `PERSONAL` or `SHAREABLE`, and a test fails if one isn't. `without_personal` keeps the shareable ones: program names, verdicts, phone numbers and the next question, with no income, household, state, status or danger sign. Anything that puts a model inside the app should send it only that, and nothing at all when `safety.danger` is set, as the app does today: a private program is left out whole, but the gap in the numbered steps still shows that something was.
