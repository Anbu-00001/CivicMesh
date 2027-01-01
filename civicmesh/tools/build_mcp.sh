#!/usr/bin/env sh
# Build the MCP server into one folder that runs without Jac.
#
#   sh civicmesh/tools/build_mcp.sh [out_dir]      default: dist/civicmesh-mcp
#
# Needs Python 3.12 and, for pip, the network. Then give an MCP client the path
# of out_dir/civicmesh-mcp (docs/MCP.md). Linux and macOS; on Windows use the
# Docker image. The engine is transpiled from engine/*.jac on the spot, so the
# server can't run rules the app doesn't have. The folder is never committed.
set -eu
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
OUT=${1:-"$ROOT/dist/civicmesh-mcp"}
PY=${PYTHON:-python3}
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

"$PY" -m venv "$OUT/.venv"
"$OUT/.venv/bin/python" -m pip install -q --disable-pip-version-check --require-hashes -r "$ROOT/requirements.mcp.hashes.txt"

# jaclang alone is enough to transpile; its own dependencies aren't needed.
"$PY" -m venv "$WORK/jac"
grep '^jaclang==' "$ROOT/requirements.hashes.txt" > "$WORK/jaclang.txt"
"$WORK/jac/bin/python" -m pip install -q --disable-pip-version-check --no-deps --require-hashes -r "$WORK/jaclang.txt"
(cd "$ROOT/civicmesh" && HOME="$WORK" PATH="$WORK/jac/bin:$PATH" sh tools/eject_engine.sh "$OUT")

mkdir -p "$OUT/cmguard" "$OUT/data"
cp "$ROOT/civicmesh/cmguard/__init__.py" "$ROOT/civicmesh/cmguard/limits.py" "$OUT/cmguard/"
cp -R "$ROOT/civicmesh/casetools" "$ROOT/civicmesh/cmmcp" "$OUT/"
cp -R "$ROOT/civicmesh/data/." "$OUT/data/"
cat > "$OUT/civicmesh-mcp" <<'RUN'
#!/bin/sh
# Starts CivicMesh's MCP server on stdin and stdout. --check says what it loaded.
HERE=$(cd "$(dirname "$0")" && pwd)
export PYTHONPATH="$HERE" PYTHONDONTWRITEBYTECODE=1
# -P: a client starts this from any folder, and Python would import from it first.
exec "$HERE/.venv/bin/python" -P -m cmmcp "$@"
RUN
chmod 755 "$OUT/civicmesh-mcp"
"$OUT/.venv/bin/python" -m compileall -q "$OUT/engine" "$OUT/casetools" "$OUT/cmguard" "$OUT/cmmcp"
"$OUT/.venv/bin/python" -m pip uninstall -q -y pip
"$OUT/civicmesh-mcp" --check
echo "built $OUT/civicmesh-mcp"
