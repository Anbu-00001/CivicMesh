"""In a real browser, with a fake model: its summary comes after the answer (blind audit F25).

    python3 civicmesh/tests/fake_llm.py 8799 0.3 &
    docker run ... (the model settings from tests/security_e2e.py) civicmesh:ci
    python3 civicmesh/tests/browser_model.py http://localhost:7862
"""

import shutil
import subprocess
import sys
import tempfile

import browser_e2e as b


def main(app: str) -> int:
    chrome = shutil.which("google-chrome") or shutil.which("chromium") or shutil.which("chromium-browser")
    if not chrome:
        print("  FAIL no Chrome or Chromium on PATH")
        return 1
    proc = subprocess.Popen([chrome, "--headless=new", "--disable-gpu", "--no-sandbox", "--password-store=basic", f"--remote-debugging-port={b.PORT}",
                             f"--remote-allow-origins=http://127.0.0.1:{b.PORT}", "--window-size=1400,900",
                             f"--user-data-dir={tempfile.mkdtemp()}", "about:blank"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        if not b.wait_for(lambda: b.targets() is not None, 20):
            print("  FAIL Chrome's debugging port never answered")
            return 1
        tab = b.new_tab()
        tab.call("Page.enable")
        tab.call("Page.navigate", url=app.rstrip("/"))
        b.check("the app with a model opens", b.open_chat(tab, ""))
        tab.js("""window.cm_sent=[];const f=window.fetch;
            window.fetch=(u,o)=>{if(/Narrate/.test(String(u)))window.cm_sent.push(String(o&&o.body));return f(u,o)}""")
        said = "I need food for my kids in Houston"
        b.send(tab, said)
        b.check("a summary arrives", tab.until("!!document.querySelector('.cm-narration:not(.cm-narration-pending)')", 25.0))
        b.check("it is labelled as AI and can be wrong", "AI summary" in str(tab.js("document.querySelector('.cm-narration').innerText")))
        b.check("it sits below the answer and the programs", tab.js("""(()=>{const n=document.querySelector('.cm-narration');
            const a=[...document.querySelectorAll('.cm-result .cm-bubble')].pop();const c=document.querySelector('.cm-cards');
            return !!(a.compareDocumentPosition(n)&4)&&!!(c.compareDocumentPosition(n)&4)})()"""))
        # Three words in a row: the app's own quick replies may share a shorter phrase.
        sent, words = tab.js("window.cm_sent") or [], said.lower().split()
        typed = ["houston"] + [" ".join(words[i:i + 3]) for i in range(len(words) - 2)]
        b.check("the request for it carries the engine's answer and nothing the person typed",
                len(sent) > 0 and all('"facts"' in s and not [w for w in typed if w in s.lower()] for s in sent), sent)
        tab.close()
    finally:
        # A Chrome stuck on a system prompt can ignore SIGTERM and outlive the test.
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
    return b.report()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
