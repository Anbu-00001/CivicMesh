"""python -m cmmcp            serve over stdio, for an MCP client to start
python -m cmmcp --check    load everything, screen one made-up household, and say so
"""

import os
import signal
import sys

NEEDS = """CivicMesh's MCP server can't start: {}.
Build it once with  sh civicmesh/tools/build_mcp.sh  and start the civicmesh-mcp it writes, or use the Docker image (docs/MCP.md)."""


def main() -> int:
    try:
        from cmmcp.server import server
    except ImportError as e:
        # stdout belongs to the protocol.
        print(NEEDS.format(f"no module named {e.name}" if e.name else type(e).__name__), file=sys.stderr)
        return 1
    if "--check" in sys.argv[1:]:
        from casetools import Facts, screen
        from casetools.facts import Income

        r = screen(Facts(needs=["food"], danger_signs=["none"], state="OH", household_size=3, income=Income(amount=1800)))
        likely = [p.program_id for p in r.programs if p.verdict == "likely"]
        print(f"CivicMesh MCP server: {r.programs_checked} programs checked, rules as of {r.rules_as_of}. A family of three in Ohio on $1,800 a month: likely {', '.join(likely)}.")
        return 0 if "snap" in likely else 1
    # A client stops a server with a signal and waits a moment. Nothing is kept, so
    # there is nothing to finish; left alone it would wait for a line that never comes.
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, lambda *_: os._exit(0))
    server.run("stdio")
    return 0


if __name__ == "__main__":
    sys.exit(main())
