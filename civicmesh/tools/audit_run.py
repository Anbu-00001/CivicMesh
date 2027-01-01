"""Put an auditor's messages to a local copy of CivicMesh and write down what a person would see.

    python3 tools/audit_run.py messages.txt > answers.md          (http://localhost:7860)
    python3 tools/audit_run.py messages.txt http://localhost:8000 > answers.md

One message per line. Each line is a new person; a line starting with "+ " goes
on with the conversation above it. Standard library only. It talks to this
machine and nowhere else. How to run an audit that means something, and what to
write down: docs/OUTSIDE_REVIEW.md.
"""

import json
import re
import sys
import time
import urllib.error
import urllib.request
import uuid


def post(host, path, body, token=""):
    request = urllib.request.Request(host + path, data=json.dumps(body).encode(), headers={"Content-Type": "application/json", **({"Authorization": "Bearer " + token} if token else {})})
    for _ in range(20):
        try:
            with urllib.request.urlopen(request, timeout=60) as r:
                return json.loads(r.read())
        except urllib.error.HTTPError as e:
            if e.code not in (429, 503):
                raise
            time.sleep(int(e.headers.get("Retry-After") or 5))  # the app's own limits
    sys.exit("the app kept refusing: start it with the limits in docs/OUTSIDE_REVIEW.md")


def newcomer(host):
    who = {"type": "username", "value": "audit_" + uuid.uuid4().hex[:12]}
    secret = {"type": "password", "password": uuid.uuid4().hex}
    post(host, "/user/register", {"identities": [who], "credential": secret})
    token = post(host, "/user/login", {"identity": who, "credential": secret})["data"]["token"]
    post(host, "/walker/SeedWalker", {"user_id": who["value"]}, token)
    return who["value"], token


def main():
    if not 2 <= len(sys.argv) <= 3 or sys.argv[1].startswith("-"):
        sys.exit(__doc__)
    host = (sys.argv[2] if len(sys.argv) == 3 else "http://localhost:7860").rstrip("/")
    if not re.fullmatch(r"http://(localhost|127\.0\.0\.1)(:\d+)?", host):
        sys.exit("only a copy on this machine: http://localhost:PORT")
    lines = [x.strip() for x in open(sys.argv[1], encoding="utf-8") if x.strip()]
    who, token = newcomer(host)
    prior, asked = {}, ""
    print(f"# {len(lines)} messages, {time.strftime('%Y-%m-%d')}\n")
    for n, line in enumerate(lines, 1):
        if not line.startswith("+ "):
            prior, asked = {}, ""
        said = line.removeprefix("+ ")
        d = post(host, "/walker/IntakeWalker", {"conversation": said, "user_id": who, "prior": prior, "answering": asked}, token)["data"]["reports"][-1]
        crisis, question = d.get("escalation") or {}, d.get("question") or {}
        prior, asked = d["profile"], question.get("key", "")
        print(f"## {n}. {said}\n\n{d.get('reply', '').strip()}\n")
        if crisis.get("danger"):
            print("Pinned at the top: " + crisis["lead_line"] + " Also listed: " + "; ".join(crisis.get("crisis_resources") or ["nothing"]) + ".\n")
        else:
            print("Nothing pinned at the top.\n")
        if question.get("text"):
            print("It asks: " + question["text"] + "".join(f" [{o[0]}]" for o in question.get("options") or []) + "\n")
        print("**First:** right line / general line only / wrong line / nothing / not a danger   **Notes:**\n")


if __name__ == "__main__":
    main()
