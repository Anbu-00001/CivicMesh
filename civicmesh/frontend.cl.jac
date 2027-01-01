"""CivicMesh frontend root.
Contains the actual `app` component. Lives in its own file so that the
sv-side walker imports (in app.jac) never collide with the client-side
`sv import` RPC stubs declared here.
"""

cl import ".assets/index.css";

# Each browser gets its own account (random id + secret in localStorage), so
# visitors never share one graph. Globs must live in the .cl.jac to reach the
# production client bundle.
glob VISITOR_KEY: str = "cm_uid";
glob VISITOR_SECRET_KEY: str = "cm_pw";

import from "@jac/runtime" { jacLogin, jacSignup, jacIsLoggedIn, jacSpawn }
import from .components.ChatPane { ChatPane }
import from .components.GraphViz { GraphViz }
import from .components.ActionPlan { ActionPlan }
import from .components.TelemetryPanel { TelemetryPanel }
import from .components.LandingPage { LandingPage }
import from .components.ImpactReport { ImpactReport }

sv import from walkers.memory { MemoryWalker }
sv import from walkers.seed { SeedWalker }
sv import from walkers.platform { PlatformWalker }

# Quick exit (GOV.UK "Exit this page" pattern): Shift pressed 3 times within
# 5 seconds, or the button. Not Escape: it also stops a page load.
glob CM_SHIFTS: dict = {"t": []};
glob CM_EXIT_URL: str = "https://weather.com/";

def:pub ClientApp -> JsxElement {
    has active_tab: str = "chat",
        is_authed: bool = False,
        user_id: str = "",
        walker_events: list = [],
        show_landing: bool = True,
        palette_open: bool = False,
        palette_query: str = "",
        palette_idx: int = 0,
        # Live engine preview + platform counters for the landing page.
        platform: Any = None,
        # initAuth's promise (resolves to the visitor id): the chat awaits it
        # before its first request.
        auth_ready: Any = None,
        # Quick exit, the tabs and the landing crisis bar in the picked or the
        # browser's language when it has a catalog (blind audit C10).
        shell_ui: Any = {};

    # Master action list for the Cmd+K command palette. Each entry is a
    # (label, kind, payload) triple so navigate actions and side effects
    # share a single dispatch path in runPaletteAction.
    palette_actions: list[dict] = [
        {"label": "Switch to Chat tab",        "kind": "tab",    "payload": "chat"},
        {"label": "Switch to Graph tab",       "kind": "tab",    "payload": "graph"},
        {"label": "Switch to Action Plan tab", "kind": "tab",    "payload": "plan"},
        {"label": "Switch to Telemetry tab",   "kind": "tab",    "payload": "telemetry"},
        {"label": "Switch to Impact tab",      "kind": "tab",    "payload": "impact"},
        {"label": "Replay walker chain",       "kind": "replay", "payload": ""},
        {"label": "Show /docs OpenAPI",        "kind": "docs",   "payload": ""},
        {"label": "Reset session",             "kind": "reset",  "payload": ""}
    ];

    def startApp -> None;
    def loadShellUi(code: str) -> None;
    def SL(key: str, fallback: str) -> str;
    def togglePalette -> None;
    def runPaletteAction(action: Any) -> None;
    def renderPaletteItem(action: Any, idx: int, sel: int) -> JsxElement;
    def renderPalette -> JsxElement;

    can with entry {
        # The server's static notice has done its job once the app is up.
        try {
            shell = document.getElementById("cm-shell-safety");
            if shell { shell.remove(); }
        } except Exception as _ex {}
        # Always run initAuth: it also migrates browsers still holding the
        # old shared demo token onto their own visitor account.
        auth_ready = initAuth();
        try {
            window.cm_on_lang = lambda code: Any { loadShellUi(code); };
            loadShellUi(str(localStorage.getItem("cm_lang") or "auto"));
        } except Exception as _ex {}
        # Global Cmd/Ctrl+K listener wired at the document level so the
        # palette is reachable from any tab without per-component plumbing.
        try {
            document.addEventListener("keydown", lambda e: KeyboardEvent {
                k_raw = e.key;
                k = str(k_raw) if k_raw else "";
                is_k = k == "k" or k == "K";
                meta_flag = bool(e.metaKey);
                ctrl_flag = bool(e.ctrlKey);
                if is_k and (meta_flag or ctrl_flag) {
                    e.preventDefault();
                    palette_open = (not palette_open);
                    palette_query = "";
                    palette_idx = 0;
                } elif palette_open and k == "Escape" {
                    palette_open = False;
                }
                # Three Shift presses in a row, nothing between them (GOV.UK
                # exit-this-page): any other key resets the count, so typing
                # "My Landlord In Ohio" never leaves (outside judge, 2026-10-28).
                if k == "Shift" and not e.repeat {
                    now = Date.now();
                    kept: list = [t for t in list(CM_SHIFTS["t"]) if now - Number(t) < 2000];
                    kept.append(now);
                    CM_SHIFTS["t"] = kept;
                    if len(CM_SHIFTS["t"]) >= 3 { quickExit(); }
                } elif k != "Shift" {
                    CM_SHIFTS["t"] = [];
                }
            });
            # Reloading or closing loses the list on screen, and phones throw
            # away background tabs (blind audit F23), so ask first when a list is
            # showing and it wasn't saved. Never in a private session, never for
            # Quick exit, and never for a call: on some browsers tel: links fire
            # beforeunload, and the prompt would stand between a person and the dialer.
            document.addEventListener("click", lambda e: Any {
                try {
                    if e.target.closest("a[href^='tel:'],a[href^='sms:'],a[href^='mailto:']") { window.cm_dial_at = Date.now(); }
                } except Exception as _ex {}
            }, True);
            window.addEventListener("beforeunload", lambda e: Any {
                try {
                    if window.cm_quiet_leave or window.cm_saved_list { return; }
                    if Date.now() - Number(window.cm_dial_at or 0) < 2000 { return; }
                    if sessionStorage.getItem("cm_private") == "1" { return; }
                    if document.querySelector(".cm-cards") { e.preventDefault(); e.returnValue = ""; }
                } except Exception as _ex {}
            });
            # A private session (crisis turns switch it on) leaves nothing in
            # this browser once the page closes: the login lives in
            # sessionStorage and localStorage is wiped on the way out.
            window.addEventListener("pagehide", lambda _e: Any {
                try {
                    if sessionStorage.getItem("cm_private") == "1" {
                        for key in ["cm_uid", "cm_pw", "jac_token", "cm_lang"] { localStorage.removeItem(key); }
                    }
                } except Exception as _ex {}
            });
        } except Exception as _ex {
            # Document-level listener unavailable — palette is still
            # reachable via the nav button. Swallow silently; nothing to do.
            palette_open = palette_open;
        }
    }

    async def initAuth -> str;
    def visitorCreds -> list;
    def quickExit -> None;
    def pushWalkerEvent(events: list) -> None;
    def navTab(tab_id: str, label: str) -> JsxElement;
    def tabIcon(tab_id: str, is_active: bool) -> JsxElement;

    if show_landing {
        return
            <div>
                <aside className="lp-safety" aria-label="Emergency numbers">
                    <span dir="auto">{SL("ui.safety_danger", "In danger now:") + " "}<a href="tel:911"><bdi dir="ltr">911</bdi></a>{" · " + SL("ui.safety_crisis", "Suicide or crisis: call or text") + " "}<a href="tel:988"><bdi dir="ltr">988</bdi></a>{" · " + SL("ui.safety_home", "Not safe at home:") + " "}<a href="tel:18007997233"><bdi dir="ltr">1-800-799-7233</bdi></a></span>
                    <span className="lp-safety-actions">
                        <button className="lp-safety-start" onClick={lambda _e: MouseEvent { startApp(); }}>{SL("ui.get_help", "Get help now")}</button>
                        <button className="cm-quick-exit" onClick={lambda _e: MouseEvent { quickExit(); }} title="Leave this site right now (or press Shift three times)">{SL("ui.quick_exit", "Quick exit")}</button>
                    </span>
                </aside>
                <LandingPage on_start={startApp} platform={platform}/>
            </div>;
    }

    return
        <div
            style={{
                "minHeight": "100vh",
                "display": "flex",
                "flexDirection": "column",
                "background": "#0A0A0A",
                "color": "#FFFFFF",
                "fontFamily": "system-ui, -apple-system, sans-serif"
            }}
        >
            <div className="aurora-blob aurora-blob-1"/>
            <div className="aurora-blob aurora-blob-2"/>
            <div className="aurora-blob aurora-blob-3"/>
            {active_tab == "chat" and <a className="cm-skip" href="#cm-message" onClick={lambda e: MouseEvent {
                e.preventDefault();
                box = document.querySelector(".cm-input");
                if box { box.focus(); }
            }}>Skip to the message box</a>}
            <header
                className="cm-appbar"
                style={{
                    "padding": "0 24px",
                    "height": "54px",
                    "display": "flex",
                    "alignItems": "center",
                    "justifyContent": "space-between",
                    "borderBottom": "0.5px solid rgba(255,255,255,0.07)",
                    "background": "rgba(10,10,10,0.85)",
                    "backdropFilter": "blur(12px)",
                    "position": "relative",
                    "zIndex": "10"
                }}
            >
                <div style={{"display": "flex", "alignItems": "center", "gap": "10px"}}>
                    <h1
                        style={{
                            "fontSize": "17px",
                            "fontWeight": "700",
                            "letterSpacing": "-0.03em",
                            "color": "#FFE500",
                            "margin": "0"
                        }}
                    >
                        CivicMesh
                    </h1>
                </div>
                <nav
                    className="cm-appnav"
                    style={{
                        "display": "flex",
                        "gap": "3px",
                        "padding": "4px",
                        "background": "rgba(255,255,255,0.04)",
                        "borderRadius": "10px",
                        "border": "0.5px solid rgba(255,255,255,0.07)"
                    }}
                >
                    {navTab("chat", SL("ui.tab_chat", "Chat"))}
                    {navTab("graph", "Graph")}
                    {navTab("plan", SL("ui.tab_plan", "Action Plan"))}
                    {navTab("telemetry", "Telemetry")}
                    {navTab("impact", "Impact")}
                </nav>
                <div style={{"display": "flex", "alignItems": "center", "gap": "10px"}}>
                    <button className="cm-quick-exit" onClick={lambda _e: MouseEvent { quickExit(); }} title="Leave this site right now (or press Shift three times)">{SL("ui.quick_exit", "Quick exit")}</button>
                    <button
                        className="cm-palette-btn"
                        onClick={lambda _e: MouseEvent { togglePalette(); }}
                        title="Open command palette (⌘K)"
                        aria-label="Open command palette"
                        style={{
                            "display": "flex",
                            "alignItems": "center",
                            "gap": "6px",
                            "padding": "5px 9px 5px 10px",
                            "background": "rgba(255,255,255,0.04)",
                            "border": "0.5px solid rgba(255,255,255,0.1)",
                            "borderRadius": "8px",
                            "color": "rgba(255,255,255,0.55)",
                            "fontSize": "11px",
                            "cursor": "pointer",
                            "fontFamily": "ui-monospace, monospace"
                        }}
                    >
                        <svg width="11" height="11" viewBox="0 0 24 24" fill="none">
                            <circle cx="11" cy="11" r="6.5" stroke="currentColor" strokeWidth="1.8"/>
                            <path d="M16 16 L 20 20" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round"/>
                        </svg>
                        <span style={{"letterSpacing": "0.04em"}}>⌘K</span>
                    </button>
                    <span
                        className="cm-conn"
                        style={{
                            "width": "6px",
                            "height": "6px",
                            "borderRadius": "50%",
                            "background": ("#00FF88" if is_authed else "#FFB344"),
                            "display": "inline-block"
                        }}
                    />
                    <span className="cm-conn" style={{"fontSize": "12px", "color": "rgba(255,255,255,0.62)"}}>
                        {("engine ready" if is_authed else "connecting...")}
                    </span>
                </div>
            </header>
            <main
                style={{
                    "padding": "12px 28px 20px 28px",
                    "maxWidth": "1400px",
                    "width": "100%",
                    "margin": "0 auto",
                    "position": "relative",
                    "zIndex": "1",
                    "flex": "1"
                }}
            >
                {active_tab == "chat" and <ChatPane
                    user_id={user_id}
                    auth_ready={auth_ready}
                    on_walker_event={pushWalkerEvent}
                    walker_events={walker_events}
                    platform={platform}
                />}
                {active_tab == "graph" and <GraphViz walker_events={walker_events} user_id={user_id}/>}
                {active_tab == "plan" and <ActionPlan user_id={user_id} walker_events={walker_events}/>}
                {active_tab == "telemetry" and <TelemetryPanel walker_events={walker_events} user_id={user_id} platform={platform}/>}
                {active_tab == "impact" and <ImpactReport/>}
            </main>
            <footer
                className="cm-appfooter"
                style={{
                    "padding": "12px 28px",
                    "gap": "16px",
                    "flexWrap": "wrap",
                    "borderTop": "0.5px solid rgba(255,255,255,0.05)",
                    "display": "flex",
                    "alignItems": "center",
                    "justifyContent": "space-between",
                    "fontSize": "11px",
                    "color": "rgba(255,255,255,0.55)",
                    "maxWidth": "1400px",
                    "margin": "0 auto"
                }}
            >
                <div style={{"display": "flex", "alignItems": "center", "gap": "10px"}}>
                    <span>CivicMesh</span>
                    <span style={{"opacity": "0.5"}}>·</span>
                    <span>{"Jac walkers · " + str(len(walker_events)) + " events this session"}</span>
                </div>
                <div style={{"display": "flex", "alignItems": "center", "gap": "10px"}}>
                    <span>Powered by Jac · jac-scale · byllm</span>
                </div>
            </footer>
            {palette_open and renderPalette()}
        </div>;
}
