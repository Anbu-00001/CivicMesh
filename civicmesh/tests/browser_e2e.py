"""Browser end-to-end checks: headless Chrome against the running app.

    pip install websocket-client
    python3 civicmesh/tests/browser_e2e.py http://localhost:7860

0. A message sent while the anonymous sign-in is still running waits for it
   and is answered. It used to go out without a token; the 401 made the
   client runtime reload the page and the message was lost.

Quick exit is the survivor-safety control (GOV.UK's "Exit this page"
pattern):

1. The button sends the tab to the neutral site, and the app is gone from the
   tab's history, so Back can't return to it.
2. Pressing Shift three times does the same; typing capital letters does not.
3. In a private session (a crisis turn switches it on), Quick exit also
   erases the case on the server, and the next visit gets a new identity.
4. Inside a sandboxed frame like the huggingface.co Space page, which doesn't
   let the frame navigate the tab, the click opens the neutral site in a new
   tab and blanks the frame. The neutral site must not load in the frame,
   where it breaks: that was the bug.
6. Coming back: after a reload the chat opens on the welcome and its
   examples. Nothing about the earlier case is on screen (on a shared device
   the next person would see it).

The neutral site's page may not load on an offline runner, so the checks look
at where the browser was sent, not at the weather. Stdlib + websocket-client;
uses the Chrome that GitHub's ubuntu runners ship.
"""

import http.server
import json
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

import websocket

PORT = 9334
EXIT_HOST = "weather.com"
# The attributes huggingface.co puts on a Space's iframe (read 2026-09-30).
HF_SANDBOX = ("allow-downloads allow-forms allow-modals allow-pointer-lock allow-popups "
              "allow-popups-to-escape-sandbox allow-same-origin allow-scripts allow-storage-access-by-user-activation")
DV_MESSAGE = "My partner hits me and I'm scared to go home tonight"
RESULTS = []


def check(name, cond, detail: object = ""):
    RESULTS.append(bool(cond))
    print(("  PASS " if cond else "  FAIL ") + name + ((" — " + str(detail)) if detail else ""))


def targets():
    return json.load(urllib.request.urlopen(f"http://127.0.0.1:{PORT}/json", timeout=10))


def new_tab():
    req = urllib.request.Request(f"http://127.0.0.1:{PORT}/json/new?about:blank", method="PUT")
    return Tab(json.load(urllib.request.urlopen(req, timeout=10)))


class Tab:
    def __init__(self, target):
        self.id = target["id"]
        self.ws = websocket.create_connection(target["webSocketDebuggerUrl"], timeout=60)
        self.seq = 0
        self.events = []

    def call(self, method, **params):
        self.seq += 1
        self.ws.send(json.dumps({"id": self.seq, "method": method, "params": params}))
        while True:
            r = json.loads(self.ws.recv())
            if r.get("id") == self.seq:
                return r.get("result", {})
            self.events.append(r)

    def js(self, expr, wait=False):
        r = self.call("Runtime.evaluate", expression=expr, awaitPromise=wait, returnByValue=True)
        return r.get("result", {}).get("value")

    def until(self, expr, timeout=45.0):
        end = time.time() + timeout
        while time.time() < end:
            try:
                if self.js(expr):
                    return True
            except Exception:
                pass
            time.sleep(0.4)
        return False

    def history(self):
        return [e["url"] for e in self.call("Page.getNavigationHistory").get("entries", [])]

    def current_url(self):
        h = self.call("Page.getNavigationHistory")
        return h["entries"][h["currentIndex"]]["url"] if h.get("entries") else ""

    def click_at(self, x, y):
        # A real mouse click, so the page gets user activation (window.open
        # needs it), unlike element.click().
        for kind in ("mousePressed", "mouseReleased"):
            self.call("Input.dispatchMouseEvent", type=kind, x=x, y=y, button="left", clickCount=1)

    def close(self):
        try:
            self.ws.close()
            urllib.request.urlopen(f"http://127.0.0.1:{PORT}/json/close/{self.id}", timeout=10)
        except Exception:
            pass


def center_of(tab, selector):
    # Wait for the chat's entrance animation to finish and the element to stop
    # moving, or the click lands where the button was a moment ago.
    tab.until("document.getAnimations().every(a => a.playState !== 'running')", 8.0)
    expr = f"""(()=>{{const e=document.querySelector({json.dumps(selector)}); if(!e) return null;
        e.scrollIntoView({{block:'center'}}); const r=e.getBoundingClientRect(); return [r.x+r.width/2, r.y+r.height/2]}})()"""
    last = None
    for _ in range(20):
        now = tab.js(expr)
        if now and now == last:
            return now
        last = now
        time.sleep(0.25)
    return last


def open_chat(tab, url):
    if url:
        tab.call("Page.enable")
        tab.call("Page.navigate", url=url)
    tab.until("!!document.querySelector('button')")
    tab.js("(()=>{const b=document.querySelector('.lp-cta'); b&&b.click()})()")
    return tab.until("!!document.querySelector('.cm-quick-exit') && !!document.querySelector('.cm-input')")


def send(tab, text):
    tab.js("""(()=>{const i=document.querySelector('.cm-input');const s=Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set;
           s.call(i,%s);i.dispatchEvent(new Event('input',{bubbles:true}));setTimeout(()=>document.querySelector('.cm-send').click(),200)})()""" % json.dumps(text))


def shift_three_times(tab):
    # Once the page navigates away, Chrome may never acknowledge the last key
    # event: don't wait long for it.
    tab.ws.settimeout(5)
    for _ in range(3):
        for kind in ("rawKeyDown", "keyUp"):
            try:
                tab.call("Input.dispatchKeyEvent", type=kind, key="Shift", code="ShiftLeft", windowsVirtualKeyCode=16,
                         modifiers=8 if kind == "rawKeyDown" else 0)
            except websocket.WebSocketTimeoutException:
                pass
        time.sleep(0.15)


def type_with_capitals(tab, text):
    # Real key events, Shift held for each capital, as a person types.
    tab.js("document.querySelector('.cm-input').focus()")
    for ch in text:
        up = ch.isupper()
        if up:
            tab.call("Input.dispatchKeyEvent", type="rawKeyDown", key="Shift", code="ShiftLeft", windowsVirtualKeyCode=16, modifiers=8)
        for kind in ("keyDown", "keyUp"):
            tab.call("Input.dispatchKeyEvent", type=kind, key=ch, text=ch if kind == "keyDown" else "", modifiers=8 if up else 0)
        if up:
            tab.call("Input.dispatchKeyEvent", type="keyUp", key="Shift", code="ShiftLeft", windowsVirtualKeyCode=16, modifiers=0)
        time.sleep(0.05)


def wait_for(fn, timeout=20.0):
    end = time.time() + timeout
    while time.time() < end:
        try:
            v = fn()
            if v:
                return v
        except Exception:
            pass
        time.sleep(0.4)
    return None


def left_for_exit(tab):
    return wait_for(lambda: EXIT_HOST in urllib.parse.urlsplit(tab.current_url()).netloc)


def post(app, path, body, tok=None):
    req = urllib.request.Request(app + path, data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json", **({"Authorization": "Bearer " + tok} if tok else {})})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read())


def parent_server(app):
    # Serve a stand-in for the Space page from the other loopback name, so the
    # app is a cross-site frame, as it is on huggingface.co.
    page = (f'<!doctype html><meta charset="utf-8"><title>Parent page</title><body style="margin:0">'
            f'<iframe src="{app}/" sandbox="{HF_SANDBOX}" style="width:1380px;height:860px;border:0"></iframe>').encode()

    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(page)

        def log_message(self, format, *args):  # noqa: A002 — quiet
            pass

    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    host = "127.0.0.1" if "localhost" in app else "localhost"
    return srv, f"http://{host}:{srv.server_address[1]}/"


def main(app: str) -> int:
    app = app.rstrip("/")
    chrome = shutil.which("google-chrome") or shutil.which("chromium") or shutil.which("chromium-browser")
    if not chrome:
        print("  FAIL no Chrome or Chromium on PATH")
        return 1
    proc = subprocess.Popen([chrome, "--headless=new", "--disable-gpu", "--no-sandbox", "--password-store=basic", f"--remote-debugging-port={PORT}",
                             f"--remote-allow-origins=http://127.0.0.1:{PORT}", "--window-size=1400,900",
                             f"--user-data-dir={tempfile.mkdtemp()}", "about:blank"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    srv = None
    try:
        if not wait_for(lambda: targets() is not None, 20):
            print("  FAIL Chrome's debugging port never answered")
            return 1

        # 0. The first message, sent while the sign-in is held back.
        tab = new_tab()
        tab.call("Page.enable")
        tab.call("Page.navigate", url=app)
        tab.until("!!document.querySelector('button')")
        # This page's own sign-in must end first: if it finished after the clear,
        # the reload below would already hold a token and never ask for a login.
        tab.until("!!localStorage.getItem('jac_token') || !!sessionStorage.getItem('jac_token')", 20)
        time.sleep(0.5)
        tab.js("localStorage.clear(); sessionStorage.clear()")  # a first-time visitor
        tab.call("Fetch.enable", patterns=[{"urlPattern": "*/user/login*", "requestStage": "Request"}])
        # The old page's button can still be there just after the reload command.
        tab.js("window.cm_old_page=1")
        tab.call("Page.reload")
        tab.until("!window.cm_old_page && !!document.querySelector('button')", 20)
        chat = open_chat(tab, None)
        rows = tab.js("document.querySelectorAll('.cm-thread .cm-row').length") or 0
        mark = len(tab.events)
        send(tab, "I need food for my kids tonight")
        # (events arrive while a command runs, hence the no-op evaluate)
        held = wait_for(lambda: tab.js("1") and [e for e in tab.events if e.get("method") == "Fetch.requestPaused"], 20)
        time.sleep(3)
        for e in held or []:
            tab.call("Fetch.continueRequest", requestId=e["params"]["requestId"])
        tab.call("Fetch.disable")
        answered = tab.until(f"document.querySelectorAll('.cm-thread .cm-row').length>={rows + 2} && !document.querySelector('.cm-typing')", 45)
        reloads = [e for e in tab.events[mark:] if e.get("method") == "Page.frameNavigated" and not e["params"]["frame"].get("parentId")]
        check("0a the sign-in was held while the message went out", chat and held)
        check("0b the page did not reload", not reloads, len(reloads))
        check("0c the message was answered once the sign-in finished", answered and "I need food" in (tab.js("document.querySelector('.cm-thread').textContent") or ""))
        tab.close()

        # 1. The button, in the app's own tab.
        tab = new_tab()
        if not open_chat(tab, app):
            check("the chat opened", False)
            return report()
        xy = center_of(tab, ".cm-quick-exit")
        tab.click_at(*xy)
        check("1a the button sends the tab to the neutral site", left_for_exit(tab), tab.current_url()[:80])
        hist = tab.history()
        check("1b the app is not in the tab's history (Back can't return)", bool(hist) and not any(u.startswith(app) for u in hist), hist)
        tab.close()

        # 2. Shift three times.
        tab = new_tab()
        open_chat(tab, app)
        tab.call("Page.bringToFront")
        shift_three_times(tab)
        check("2 Shift pressed three times leaves too", left_for_exit(tab), tab.current_url()[:80])
        tab.close()

        # 2b. Typing capitals is not the exit (outside judge: "My Landlord In
        # Ohio" left mid-sentence and lost the message).
        tab = new_tab()
        open_chat(tab, app)
        tab.call("Page.bringToFront")
        type_with_capitals(tab, "My Landlord In Ohio Wants Me Out")
        time.sleep(1.5)
        check("2b typing capital letters keeps the chat open", tab.current_url().startswith(app), tab.current_url()[:80])
        tab.close()

        # 3. A private session: a crisis turn switches it on.
        tab = new_tab()
        open_chat(tab, app)
        tab.call("Network.enable")
        send(tab, DV_MESSAGE)
        private = tab.until("!!document.querySelector('.cm-private-note') && sessionStorage.getItem('cm_private')==='1'", 45)
        check("3a a crisis turn switches the private session on", private)
        creds = tab.js("JSON.stringify([sessionStorage.getItem('cm_uid'), sessionStorage.getItem('cm_pw')])")
        uid, pw = json.loads(creds) if creds else (None, None)
        tok = post(app, "/user/login", {"identity": {"type": "username", "value": uid},
                                        "credential": {"type": "password", "password": pw}})["data"]["token"] if uid else None
        before = post(app, "/walker/GraphSnapshotWalker", {"user_id": uid}, tok)["data"]["reports"][-1] if tok else {}
        check("3b the case exists before the exit", before.get("counts", {}).get("PersonNode") == 1, before.get("counts"))
        tab.click_at(*center_of(tab, ".cm-quick-exit"))
        check("3c the private exit leaves", left_for_exit(tab), tab.current_url()[:80])
        sent = [e for e in tab.events if e.get("method") == "Network.requestWillBeSent"
                and e["params"]["request"]["url"].endswith("/walker/ForgetWalker")]
        check("3d it asked the server to erase the case", len(sent) == 1)

        def erased():
            # The case and the login are gone, and the old token is turned
            # away (audit 2026-11-06, F2/F3).
            try:
                post(app, "/walker/GraphSnapshotWalker", {"user_id": uid}, tok)
                return False
            except urllib.error.HTTPError as e:
                return e.code == 401
        check("3e the server erased the case and ended the login", tok and wait_for(erased, 15))
        try:
            again = post(app, "/user/login", {"identity": {"type": "username", "value": uid},
                                              "credential": {"type": "password", "password": pw}})
            relogin = bool((again.get("data") or {}).get("token"))
        except urllib.error.HTTPError:
            relogin = False
        check("3e2 the old identity can't sign in again", uid and not relogin)
        tab.close()
        tab = new_tab()
        open_chat(tab, app)
        tab.until("!!(localStorage.getItem('cm_uid') || sessionStorage.getItem('cm_uid'))")
        fresh = tab.js("localStorage.getItem('cm_uid') || sessionStorage.getItem('cm_uid')")
        check("3f the next visit gets a new identity", fresh and fresh != uid, [fresh, uid])
        secret = str(tab.js("localStorage.getItem('cm_pw') || sessionStorage.getItem('cm_pw')"))
        check("3g the identity and secret are long and random", len(str(fresh)) == 24 and len(secret) == 64 and len(set(secret)) > 8, [len(str(fresh)), len(secret)])
        tab.close()

        # 6. Coming back to the same browser after a conversation.
        tab = new_tab()
        open_chat(tab, app)
        rows = tab.js("document.querySelectorAll('.cm-thread .cm-row').length") or 0
        send(tab, "I need food for my family in Denver, we are 3")
        tab.until(f"document.querySelectorAll('.cm-thread .cm-row').length>={rows + 2} && !document.querySelector('.cm-typing')", 45)
        # A step that didn't run says why (live Space, 2026-10-30: two steps
        # that never lit up looked broken).
        side = tab.js("(document.querySelector('.cm-side')||{}).innerText||''") or ""
        check("6c the pipeline says why the model and crisis steps were skipped", "Not needed: the parser understood" in side and "Not needed: no crisis signal" in side, side[-400:])
        tab.call("Page.reload")
        tab.until("!!document.querySelector('button')")
        time.sleep(3.0)  # a person reads the landing page; sign-in finishes meanwhile
        open_chat(tab, None)
        examples = tab.js("document.querySelectorAll('.cm-thread .cm-chip').length") or 0
        shown = tab.js("document.body.innerText") or ""
        check("6a after a reload the welcome examples are there to tap", examples >= 4, examples)
        check("6b nothing about the earlier case is on screen", "Welcome back" not in shown and "Denver" not in shown)
        tab.close()

        # 6d. A first message with no need in it: nothing was scored, so the
        # crisis step can't say programs matched, and the case file isn't
        # still waiting for a first message.
        tab = new_tab()
        open_chat(tab, app)
        rows = tab.js("document.querySelectorAll('.cm-thread .cm-row').length") or 0
        send(tab, "Something happened with my benefits letter and I don't understand it")
        tab.until(f"document.querySelectorAll('.cm-thread .cm-row').length>={rows + 2} && !document.querySelector('.cm-typing')", 45)
        side = tab.js("(document.querySelector('.cm-side')||{}).innerText||''") or ""
        check("6d with no need named, the side panel says nothing was scored yet", "no need named yet to score" in side and "programs matched" not in side and "Waiting for your first message" not in side, side[:600])
        tab.close()

        # 4. Inside a sandboxed cross-site frame, like the huggingface.co page.
        srv, parent = parent_server(app)
        tab = new_tab()
        tab.call("Page.enable")
        tab.call("Page.navigate", url=parent)
        frame = wait_for(lambda: next((t for t in targets() if t["type"] == "iframe" and t["url"].startswith(app)), None), 30)
        if not frame:
            check("4 the app loaded in the frame", False)
            return report()
        inner = Tab(frame)
        if not open_chat_in_frame(inner):
            check("4 the chat opened in the frame", False)
            return report()
        x, y = center_of(inner, ".cm-quick-exit")
        before_pages = {t["id"] for t in targets() if t["type"] == "page"}
        tab.click_at(x, y)  # the frame is at the parent page's top left
        popup = wait_for(lambda: next((t for t in targets() if t["type"] == "page" and t["id"] not in before_pages
                                       and EXIT_HOST in t["url"]), None))
        check("4a the click opens the neutral site in a new tab", popup, [t["url"][:60] for t in targets() if t["type"] == "page"])
        def children():
            return [t["url"] for t in targets() if t["type"] == "iframe" and t.get("parentId") == tab.id]
        framed_exit = wait_for(lambda: any(EXIT_HOST in urllib.parse.urlsplit(u).netloc for u in children()), 3)
        check("4b the neutral site does not load inside the frame (it breaks there)", not framed_exit, children())
        check("4c the frame is blanked, so the conversation is off the screen",
              wait_for(lambda: children() == ["about:blank"], 10) and inner.js("document.body.innerHTML.length") == 0, children())
        tab.close()

        # 5. Shift three times in the frame: a key press can't open a tab,
        # so the frame is blanked and nothing else is tried.
        tab = new_tab()
        tab.call("Page.enable")
        tab.call("Page.navigate", url=parent)
        frame = wait_for(lambda: next((t for t in targets() if t["type"] == "iframe" and t.get("parentId") == tab.id
                                       and t["url"].startswith(app)), None), 30)
        inner = Tab(frame)
        open_chat_in_frame(inner)
        tab.click_at(*center_of(inner, ".cm-input"))  # focus the frame
        time.sleep(5.5)  # let the click's user activation lapse
        before_pages = {t["id"] for t in targets() if t["type"] == "page"}
        shift_three_times(tab)
        check("5a Shift three times in the frame blanks it", wait_for(lambda: children() == ["about:blank"], 10), children())
        time.sleep(1.0)
        check("5b and opens no tab", not [t for t in targets() if t["type"] == "page" and t["id"] not in before_pages])
        tab.close()

        # ---- 6: what a person in crisis actually sees on a phone (blind audit, 2026-11) ----
        raw = urllib.request.urlopen(urllib.request.Request(app + "/", headers={"Accept-Encoding": "identity"}), timeout=30).read()
        check("6a the numbers are in the page before any script runs", b"tel:988" in raw and b"tel:911" in raw and raw.find(b"tel:988") < raw.find(b'id="root"'))
        tab = new_tab()
        tab.call("Page.enable")
        tab.call("Emulation.setDeviceMetricsOverride", width=360, height=640, deviceScaleFactor=1, mobile=True)
        tab.call("Page.navigate", url=app)
        tab.until("!!document.querySelector('.lp-safety')")
        check("6b the landing page shows 988 and Quick exit on the first screen", tab.js("""(()=>{const a=document.querySelector('.lp-safety a[href="tel:988"]');const q=document.querySelector('.lp-safety .cm-quick-exit');
            return a&&q&&a.getBoundingClientRect().bottom<640&&q.getBoundingClientRect().bottom<640})()"""))
        # Help first, pitch on request (blind audit G1/N2: the landing page was
        # 4,323 px of hackathon pitch on a phone).
        short = tab.js("document.documentElement.scrollHeight")
        check("6b2 the landing page is short on a phone and its help button is on the first screen", short < 1700 and tab.js("""(()=>{const b=document.querySelector('.lp-cta');return !!b&&b.getBoundingClientRect().bottom<=640})()""") and not tab.js("/Agentic AI|JacHacks/.test(document.body.innerText)"), short)
        tab.js("document.querySelector('.lp-about-btn').click()")
        time.sleep(0.5)
        check("6b3 the project pitch is one tap away", tab.js("document.documentElement.scrollHeight") > short + 1000 and tab.js("/JacHacks/.test(document.body.innerText)"))
        tab.js("document.querySelector('.lp-about-btn').click()")
        time.sleep(0.3)
        tab.js("window.scrollTo(0,800)")
        check("6c the chat opens", open_chat(tab, ""))
        time.sleep(0.5)
        check("6d the chat opens at the top of the page", tab.js("window.scrollY") == 0, tab.js("window.scrollY"))
        # Blind audit G3: the bars above the conversation took about 210 px.
        head_px = tab.js("Math.round(document.querySelector('.cm-thread').getBoundingClientRect().top)")
        check("6d2 the bars above the conversation stay compact on a phone", head_px <= 150 and not tab.js("/Agentic AI/.test(document.body.innerText)"), head_px)
        rows = tab.js("document.querySelectorAll('.cm-thread .cm-row').length")
        send(tab, "I want to kill myself")
        tab.until(f"document.querySelectorAll('.cm-thread .cm-row').length>={rows + 2} && !document.querySelector('.cm-typing')")
        time.sleep(1.0)
        check("6e the crisis box is inside the visible part of the thread", tab.js("""(()=>{const t=document.querySelector('.cm-thread').getBoundingClientRect();const boxes=document.querySelectorAll('.cm-crisis');
            const c=boxes[boxes.length-1].getBoundingClientRect();return c.top>=t.top-1&&c.top<t.bottom-20&&c.top>=0&&c.top<640})()"""), tab.js("""JSON.stringify([document.querySelector('.cm-thread').getBoundingClientRect().top,document.querySelector('.cm-thread').getBoundingClientRect().bottom,[...document.querySelectorAll('.cm-crisis')].pop().getBoundingClientRect().top,window.scrollY])"""))
        check("6f the call button stays in view", tab.js("""(()=>{const a=document.querySelector('.cm-crisis-pin-call');if(!a)return false;const r=a.getBoundingClientRect();return a.getAttribute('href')==='tel:988'&&r.top>=0&&r.bottom<=640})()"""))
        check("6g no document list on a crisis turn", "Proof of" not in str(tab.js("document.querySelector('.cm-thread').innerText")))
        check("6h the crisis line has no odds", tab.js("""[...document.querySelectorAll('.cm-card-line')].length>0&&[...document.querySelectorAll('.cm-card-line')].every(c=>!/%|Needs info/.test(c.innerText))"""))
        check("6i the programs are one tap away", tab.js("!!document.querySelector('.cm-show-programs')"))
        tab.js("document.querySelector('.cm-show-programs').click()")
        check("6j and appear when asked for", tab.until("document.querySelectorAll('.cm-card').length>1", 5.0))
        # A restart invalidates the token. The next message must still be answered in place.
        time.sleep(21)
        tab.js("localStorage.setItem('jac_token','expired-token');sessionStorage.getItem('jac_token')&&sessionStorage.setItem('jac_token','expired-token')")
        mark = len(tab.events)
        rows = tab.js("document.querySelectorAll('.cm-thread .cm-row').length")
        send(tab, "I need food")
        answered = tab.until(f"document.querySelectorAll('.cm-thread .cm-row').length>={rows + 2} && !document.querySelector('.cm-typing')")
        reloads = [e for e in tab.events[mark:] if e.get("method") == "Page.frameNavigated" and not e["params"]["frame"].get("parentId")]
        check("6k an expired sign-in doesn't reload the page", not reloads, len(reloads))
        check("6l the message is answered and the thread is kept", answered and "I want to kill myself" in str(tab.js("document.querySelector('.cm-thread').innerText")))
        # A wrong "no" has to be visible and challengeable (blind audit F13, F12). In a
        # new case, because the danger turn above keeps programs held back in this one.
        tab.js("[...document.querySelectorAll('.cm-ghost-btn')].find(b=>/New case/i.test(b.innerText)).click()")
        tab.until("!document.querySelector('.cm-crisis-pin')", 5.0)
        time.sleep(0.5)
        rows = tab.js("document.querySelectorAll('.cm-thread .cm-row').length")
        send(tab, "I'm a refugee and we need food stamps, family of 3")
        tab.until(f"document.querySelectorAll('.cm-thread .cm-row').length>={rows + 2} && !document.querySelector('.cm-typing')")
        near = str(tab.js("[...document.querySelectorAll('.cm-near')].pop()?.innerText || ''"))
        check("6m a program left out is named, with the reason", "SNAP" in near and "119-21" in near and "still apply" in near, near[:120])
        rows = tab.js("document.querySelectorAll('.cm-thread .cm-row').length")
        send(tab, "will using food stamps hurt my immigration case")
        tab.until(f"document.querySelectorAll('.cm-thread .cm-row').length>={rows + 2} && !document.querySelector('.cm-typing')")
        check("6n a question about an immigration case gets the public charge answer, open", tab.js("(()=>{const c=[...document.querySelectorAll('.cm-charge')].pop();return !!c&&c.open&&/September 18, 2026/.test(c.innerText)})()"))
        check("7z a private session offers no save", not tab.js("!!document.querySelector('.cm-save')"))
        tab.close()
        # ---- 7: the phone screen, and keeping the list (blind audit F23, F30) ----
        tab = new_tab()
        tab.call("Page.enable")
        tab.call("Emulation.setDeviceMetricsOverride", width=360, height=640, deviceScaleFactor=1, mobile=True)
        tab.call("Page.navigate", url=app)
        tab.until("!!document.querySelector('.lp-safety')")
        tab.js("sessionStorage.clear()")
        check("7y a new tab opens the chat", open_chat(tab, ""))
        time.sleep(0.5)
        check("7a no developer views on a phone", tab.js("""(()=>{const shown=s=>{const e=document.querySelector(s);return !!e&&e.getClientRects().length>0};
            return !shown('.cm-dev-only')&&!shown('.cm-tab-telemetry')&&!shown('.cm-tab-graph')&&!shown('.cm-tab-impact')&&shown('.cm-tab-chat')})()"""))
        tab.js("document.querySelector('.cm-input').focus()")
        tab.call("Input.dispatchKeyEvent", type="keyDown", key="Enter", code="Enter", windowsVirtualKeyCode=13, modifiers=8, text="\r")
        tab.call("Input.dispatchKeyEvent", type="keyUp", key="Enter", code="Enter", windowsVirtualKeyCode=13, modifiers=8)
        time.sleep(0.3)
        check("7b Shift+Enter is a new line, not a send", tab.js("document.querySelector('.cm-input').value") == "\n" and not tab.js("!!document.querySelector('.cm-typing')"), tab.js("document.querySelector('.cm-input').value"))
        rows = tab.js("document.querySelectorAll('.cm-thread .cm-row').length")
        send(tab, "my name is Dana Whitlock, I earn 1400 a month in Ohio and need food")
        tab.until(f"document.querySelectorAll('.cm-thread .cm-row').length>={rows + 2} && !document.querySelector('.cm-typing') && !!document.querySelector('.cm-save')")
        leaving = "(()=>{const e=new Event('beforeunload',{cancelable:true});window.dispatchEvent(e);return e.defaultPrevented})()"
        check("7c leaving with an unsaved list asks first", tab.js(leaving))
        tab.js("document.querySelector('.cm-card a[href^=\\'tel:\\'], .cm-safety-line a[href^=\\'tel:\\']').addEventListener('click',e=>e.preventDefault());document.querySelector('.cm-card a[href^=\\'tel:\\'], .cm-safety-line a[href^=\\'tel:\\']').click()")
        check("7d a call never meets that prompt", not tab.js(leaving))
        tab.js("window.cm_dial_at=0;navigator.share=o=>{window.cm_shared=o;return Promise.resolve()};[...document.querySelectorAll('.cm-save button')].pop().click()")
        kept = str(tab.js("window.cm_shared&&window.cm_shared.text") or "")
        check("7e saving keeps the programs and numbers", "988" in kept and any(c.isdigit() for c in kept) and len(kept.splitlines()) > 4, kept[:80])
        check("7f saving leaves out the person's own words", "Whitlock" not in kept and "1400" not in kept and "1,400" not in kept)
        check("7g once saved, leaving doesn't ask", not tab.js(leaving))
        tab.js("window.cm_saved_list=false;sessionStorage.setItem('cm_private','1')")
        check("7h a private session never asks", not tab.js(leaving))
        tab.close()
        # ---- 9: sign-up is refused, and the person still gets an answer (blind audit F24) ----
        tab = new_tab()
        tab.call("Page.enable")
        tab.call("Page.navigate", url=app)
        tab.until("!!document.querySelector('.lp-safety')")
        check("9a the chat opens", open_chat(tab, ""))
        tab.js("""localStorage.clear();sessionStorage.clear();const f=window.fetch;
            window.fetch=(u,o)=>String(u).includes('/user/')?Promise.resolve(new Response('{"ok":false}',{status:429})):f(u,o)""")
        rows = tab.js("document.querySelectorAll('.cm-thread .cm-row').length")
        send(tab, "I want to kill myself")
        tab.until(f"document.querySelectorAll('.cm-thread .cm-row').length>={rows + 2} && !document.querySelector('.cm-typing')")
        shown = str(tab.js("document.querySelector('.cm-thread').innerText"))
        check("9b a crisis message is answered with no account", "988" in str(tab.js("[...document.querySelectorAll('.cm-crisis')].pop()?.innerText || ''")), shown[-120:])
        rows = tab.js("document.querySelectorAll('.cm-thread .cm-row').length")
        send(tab, "I need food too")
        tab.until(f"document.querySelectorAll('.cm-thread .cm-row').length>={rows + 2} && !document.querySelector('.cm-typing')")
        check("9c the next turn keeps the case: the crisis box is still there", tab.js("!!document.querySelector('.cm-crisis-pin')"))
        check("9d and no error message", not tab.js("!!document.querySelector('.cm-retry')"))
        tab.close()
        check_page_language(app)
        check_no_model(app)
    finally:
        # A Chrome stuck on a system prompt can ignore SIGTERM and outlive the test.
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
        if srv:
            srv.shutdown()
    return report()


def check_page_language(app):
    """Section 10 (blind audit F22): the menu works before the first answer."""
    tab = new_tab()
    tab.call("Page.enable")
    tab.call("Emulation.setDeviceMetricsOverride", width=360, height=740, deviceScaleFactor=2, mobile=True)
    tab.call("Page.navigate", url=app)
    tab.until("!!document.querySelector('.lp-safety')")
    check("10a the chat opens", open_chat(tab, ""))
    # Sign-up turned away, on purpose: the menu must still work.
    tab.js("""localStorage.clear();sessionStorage.clear();const f=window.fetch;
        window.fetch=(u,o)=>String(u).includes('/user/')?Promise.resolve(new Response('{"ok":false}',{status:429})):f(u,o)""")
    en_hold = tab.js("document.querySelector('.cm-input').placeholder")
    tab.until("!!document.querySelector('.cm-lang-select option[value=ar]')")
    tab.js("""(()=>{const s=document.querySelector('.cm-lang-select');const set=Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype,'value').set;
        set.call(s,'ar');s.dispatchEvent(new Event('change',{bubbles:true}))})()""")
    check("10b the page says it is Arabic and right to left", tab.until("document.documentElement.lang==='ar' && document.documentElement.dir==='rtl'"))
    check("10c the message box changes", tab.until(f"document.querySelector('.cm-input').placeholder!=={json.dumps(en_hold)}"))
    check("10d the welcome changes", tab.until("!/Hi, I'm CivicMesh/.test(document.querySelector('.cm-thread').innerText)"))
    # Blind audit C10, C9: Quick exit, the tabs and the privacy panel follow the picked language.
    check("10d2 Quick exit and the Action Plan tab change", tab.until("[...document.querySelectorAll('.cm-quick-exit')].every(b=>b.innerText.trim()!=='Quick exit') && !/Action Plan/.test(document.querySelector('.cm-tab-plan').innerText)"),
          tab.js("[document.querySelector('.cm-quick-exit').innerText, document.querySelector('.cm-tab-plan').innerText]"))
    check("10d3 the privacy panel's text changes", tab.until("document.querySelectorAll('.cm-privacy li').length===5 && ![...document.querySelectorAll('.cm-privacy li')].some(l=>/anonymous|not saved|fixed answer|30 days/.test(l.textContent))"))
    check("10e the safety lines keep their numbers", "988" in str(tab.js("document.body.innerText")))
    check("10f nothing is wider than the phone", tab.js("document.documentElement.scrollWidth<=window.innerWidth+1"), tab.js("[document.documentElement.scrollWidth,window.innerWidth]"))
    rows = tab.js("document.querySelectorAll('.cm-thread .cm-row').length")
    send(tab, "I need food and I live in Ohio")
    tab.until(f"document.querySelectorAll('.cm-thread .cm-row').length>={rows + 2} && !document.querySelector('.cm-typing')")
    row = str(tab.js("document.querySelector('.cm-understood')?.innerText || ''"))
    check("10g the understood row has no raw English", row and "food" not in row and "within" not in row, row[:120])
    tab.js("""(()=>{const s=document.querySelector('.cm-lang-select');const set=Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype,'value').set;
        set.call(s,'auto');s.dispatchEvent(new Event('change',{bubbles:true}))})()""")
    check("10h back to auto, the page is left to right again", tab.until("document.documentElement.dir==='ltr'"))
    tab.js("try{localStorage.removeItem('cm_lang')}catch(e){}")
    # Blind audit F30: the phone header, and the page's own margin.
    gap = tab.js("""(()=>{const t=document.querySelector('.cm-chat-head h2').getBoundingClientRect();const m=document.querySelector('.cm-lang-select').getBoundingClientRect();
        return !(t.right>m.left+1 && t.left<m.right-1 && t.bottom>m.top+1 && t.top<m.bottom-1)})()""")
    check("10i the title and the language menu don't overlap on a phone", gap)
    check("10j the page has no white stripe around it", tab.js("getComputedStyle(document.body).marginLeft==='0px'"), tab.js("getComputedStyle(document.body).marginLeft"))
    tab.close()

    # Blind audit G4, C10: nothing picked yet, a Spanish browser gets the landing
    # crisis bar, Quick exit and the welcome in Spanish on the first screen.
    tab = new_tab()
    tab.call("Page.enable")
    tab.call("Page.addScriptToEvaluateOnNewDocument", source="Object.defineProperty(navigator,'language',{get:()=>'es-MX'});try{localStorage.removeItem('cm_lang')}catch(e){}")
    tab.call("Page.navigate", url=app)
    tab.until("!!document.querySelector('.lp-safety')")
    check("10k a Spanish browser gets the crisis bar and Quick exit in Spanish", tab.until("document.querySelector('.lp-safety-start').innerText.trim()==='Pedir ayuda ahora' && document.querySelector('.lp-safety .cm-quick-exit').innerText.trim()==='Salida rápida' && /En peligro/.test(document.querySelector('.lp-safety').innerText)"),
          tab.js("document.querySelector('.lp-safety').innerText"))
    check("10l and the welcome in Spanish", open_chat(tab, "") and tab.until("!/Hi, I'm CivicMesh/.test(document.querySelector('.cm-thread').innerText) && document.querySelector('.cm-tab-chat').innerText.trim().length>0"),
          tab.js("document.querySelector('.cm-thread').innerText.slice(0,80)"))
    tab.close()


def check_no_model(app):
    """Section 11: no AI model (no key here; the same as every one retired). The answer is whole, and nothing waits."""
    tab = new_tab()
    tab.call("Page.enable")
    tab.call("Page.navigate", url=app)
    tab.until("!!document.querySelector('.lp-safety')")
    check("11a the chat opens", open_chat(tab, ""))
    tab.js("""window.cm_asked=[];const f=window.fetch;
        window.fetch=(u,o)=>{if(/Narrate|Localize/.test(String(u)))window.cm_asked.push(String(u));return f(u,o)}""")
    answered = "document.querySelectorAll('.cm-thread .cm-row').length>=%d && !document.querySelector('.cm-typing')"
    rows = tab.js("document.querySelectorAll('.cm-thread .cm-row').length")
    send(tab, "I need food for my kids in Houston, I make 1500 a month")
    tab.until(answered % (rows + 2))
    time.sleep(1.0)
    check("11b an English answer has its programs, and says why the first one fits", tab.js("document.querySelectorAll('.cm-card').length>0 && /Why this one/.test([...document.querySelectorAll('.cm-result')].pop().innerText)"),
          str(tab.js("[...document.querySelectorAll('.cm-result')].pop().innerText"))[:200])
    check("11c no summary is promised, awaited or excused", tab.js("document.querySelectorAll('.cm-narration').length") == 0)
    # Written in Oromo, not picked in the menu: a visitor whose sign-up was
    # refused has only the catalog languages there, and must be told too.
    rows = tab.js("document.querySelectorAll('.cm-thread .cm-row').length")
    send(tab, "Nyaata barbaada, maaloo na gargaari")
    tab.until(answered % (rows + 2))
    line = str(tab.js("[...document.querySelectorAll('.cm-no-language')].pop()?.innerText || ''"))
    check("11d Oromo has no catalog: the page says so in a sentence", "Oromo" in line and "English" in line, line)
    check("11e and the interpreter card is open", tab.js("(()=>{const c=[...document.querySelectorAll('.cm-interp')].pop();return !!c&&c.open&&/Oromo/.test(c.innerText)})()"))
    check("11f nothing was asked of a model", tab.js("window.cm_asked.length") == 0, tab.js("window.cm_asked"))
    tab.js("try{localStorage.removeItem('cm_lang')}catch(e){}")
    tab.close()


def open_chat_in_frame(inner):
    inner.until("!!document.querySelector('button')")
    inner.js("(()=>{const b=document.querySelector('.lp-cta'); b&&b.click()})()")
    # Not .cm-quick-exit: the landing page has that button too.
    return inner.until("!!document.querySelector('.cm-input')")


def report():
    ok = all(RESULTS) and RESULTS
    print("  " + ("PASS" if ok else f"FAIL ({RESULTS.count(False)} of {len(RESULTS)})"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else "http://localhost:7860"))
