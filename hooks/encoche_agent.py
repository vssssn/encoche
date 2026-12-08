#!/usr/bin/env python3
"""Suivi des sessions d'agents pour Encoche.

Claude Code (stdin JSON) : SessionStart, UserPromptSubmit, PreToolUse, Notification, Stop, SessionEnd
Cursor (argument --cursor) : hook "stop" de ~/.cursor/hooks.json

Envoie à Encoche (POST /session) l'état de la session, son coût équivalent API
(lu dans le transcript) et les fichiers modifiés pendant la tâche (git).
Ne bloque jamais l'agent : toute erreur est ignorée.
"""
import json, os, subprocess, sys, urllib.request

PORT = int(os.environ.get("ENCOCHE_PORT", "47830"))
STATE_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "state")

# Prix $/million de tokens : (entrée, sortie, lecture cache). Écriture cache = 1,25 × entrée.
PRICES = [
    ("claude-fable-5-2", 8.0, 40.0, 0.20),
    ("claude-mythos-5-2", 8.0, 40.0, 0.20),
    ("claude-fable-5", 10.0, 50.0, 1.00),
    ("claude-mythos-5", 10.0, 50.0, 1.00),
    ("claude-opus-5-5", 4.0, 20.0, 0.20),
    ("claude-opus", 5.0, 25.0, 0.50),
    ("claude-sonnet-5-5", 2.0, 10.0, 0.10),
    ("claude-sonnet-5", 2.0, 10.0, 0.20),
    ("claude-sonnet", 3.0, 15.0, 0.30),
    ("claude-haiku-5-5", 0.10, 0.50, 0.01),
    ("claude-haiku", 1.0, 5.0, 0.10),
]


def price_for(model):
    for prefix, i, o, r in PRICES:
        if (model or "").startswith(prefix):
            return i, o, r
    return 4.0, 20.0, 0.20


def transcript_cost(path):
    """(coût cumulé, jetons cumulés) de la session (messages dédoublonnés par id)."""
    if not path or not os.path.exists(path):
        return None
    seen, total, tokens = {}, 0.0, 0
    try:
        with open(path, encoding="utf-8", errors="ignore") as f:
            for line in f:
                if '"usage"' not in line:
                    continue
                try:
                    msg = json.loads(line).get("message") or {}
                except Exception:
                    continue
                u = msg.get("usage")
                if not u:
                    continue
                seen[msg.get("id") or len(seen)] = (msg.get("model"), u)
        for model, u in seen.values():
            i, o, r = price_for(model)
            total += (u.get("input_tokens", 0) * i
                      + u.get("output_tokens", 0) * o
                      + u.get("cache_creation_input_tokens", 0) * i * 1.25
                      + u.get("cache_read_input_tokens", 0) * r) / 1_000_000
            tokens += sum(u.get(k, 0) or 0 for k in ("input_tokens", "output_tokens",
                                                     "cache_creation_input_tokens", "cache_read_input_tokens"))
    except Exception:
        return None
    return round(total, 4), tokens


def activity(tool, inp):
    """Phrase courte décrivant l'outil en cours."""
    name = lambda k: os.path.basename(str(inp.get(k, "")))
    if tool in ("Edit", "MultiEdit", "NotebookEdit"):
        return f"Modifie {name('file_path') or name('notebook_path')}"
    if tool == "Write":
        return f"Écrit {name('file_path')}"
    if tool == "Read":
        return f"Lit {name('file_path')}"
    if tool == "Bash":
        return "$ " + str(inp.get("command", "")).strip().splitlines()[0][:80] if inp.get("command") else "Terminal"
    if tool in ("Grep", "Glob"):
        return f"Cherche « {str(inp.get('pattern', ''))[:40]} »"
    if tool in ("WebFetch", "WebSearch"):
        return "Consulte le web"
    if tool in ("Task", "Agent"):
        return "Lance un sous-agent"
    return f"Utilise {tool}"


def git(cwd, *args):
    try:
        return subprocess.run(["git", "-C", cwd, *args], capture_output=True, text=True, timeout=5).stdout
    except Exception:
        return ""


def snapshot(cwd):
    """{fichier: (ajouts, suppressions)} par rapport à HEAD, fichiers non suivis compris."""
    if not cwd or git(cwd, "rev-parse", "--is-inside-work-tree").strip() != "true":
        return None
    snap = {}
    for line in git(cwd, "diff", "HEAD", "--numstat").splitlines():
        parts = line.split("\t")
        if len(parts) == 3:
            a, d, p = parts
            snap[p] = (int(a) if a.isdigit() else 0, int(d) if d.isdigit() else 0)
    for p in git(cwd, "ls-files", "--others", "--exclude-standard").splitlines()[:200]:
        try:
            with open(os.path.join(cwd, p), "rb") as f:
                snap[p] = (f.read(2_000_000).count(b"\n"), 0)
        except Exception:
            snap[p] = (0, 0)
    return snap


def state_file(session):
    os.makedirs(STATE_DIR, exist_ok=True)
    safe = "".join(c for c in session if c.isalnum() or c in "-_")[:80] or "default"
    return os.path.join(STATE_DIR, safe + ".json")


def save_baseline(session, cwd):
    snap = snapshot(cwd)
    if snap is not None:
        with open(state_file(session), "w") as f:
            json.dump(snap, f)


def changes_since_baseline(session, cwd):
    now = snapshot(cwd)
    if now is None:
        return None
    try:
        with open(state_file(session)) as f:
            base = {k: tuple(v) for k, v in json.load(f).items()}
    except Exception:
        base = {}
    files = []
    for p, (a, d) in now.items():
        ba, bd = base.get(p, (0, 0))
        if (a, d) != (ba, bd):
            files.append({"path": p, "added": max(0, a - ba), "removed": max(0, d - bd)})
    for p in base:
        if p not in now:  # modification annulée ou commitée entre-temps : on l'ignore
            pass
    files.sort(key=lambda f: -(f["added"] + f["removed"]))
    return files[:50]


def send(payload):
    req = urllib.request.Request(
        f"http://127.0.0.1:{PORT}/session",
        data=json.dumps(payload).encode(),
        headers={"X-Encoche": "1", "Content-Type": "application/json"},
    )
    try:
        urllib.request.urlopen(req, timeout=1.5)
    except Exception:
        pass


def claude():
    try:
        data = json.load(sys.stdin)
    except Exception:
        return
    event = data.get("hook_event_name", "")
    session = data.get("session_id", "default")
    cwd = data.get("cwd") or os.getcwd()
    p = {"session_id": session, "agent": "claude", "cwd": cwd}

    if event == "SessionStart":
        p.update(state="idle", message="Session ouverte")
    elif event == "UserPromptSubmit":
        save_baseline(session, cwd)
        prompt = (data.get("prompt") or "").strip().replace("\n", " ")
        p.update(state="working", message=prompt[:120])
    elif event == "PreToolUse":
        p.update(state="working", activity=activity(data.get("tool_name", ""), data.get("tool_input") or {}))
        send(p)
        return
    elif event == "Notification":
        msg = data.get("message", "")
        if data.get("notification_type") == "permission_prompt" or "permission" in msg.lower():
            return  # géré par encoche_permission.py
        p.update(state="waiting", message=msg)
    elif event == "Stop":
        p.update(state="done", message="Tâche terminée")
        files = changes_since_baseline(session, cwd)
        if files is not None:
            p["files"] = files
    elif event == "SessionEnd":
        p.update(state="ended", message="Session fermée")
    else:
        return
    res = transcript_cost(data.get("transcript_path"))
    if res is not None:
        p["cost"], p["tokens"] = res
    send(p)


def cursor():
    try:
        data = json.load(sys.stdin)
    except Exception:
        data = {}
    roots = data.get("workspace_roots") or []
    cwd = roots[0] if roots else ""
    status = data.get("status", "completed")
    send({"session_id": "cursor-" + str(data.get("conversation_id", "default")), "agent": "cursor", "cwd": cwd,
          "state": "done", "message": "Tâche terminée" if status == "completed" else f"Arrêt : {status}"})
    print("{}")


if __name__ == "__main__":
    try:
        cursor() if "--cursor" in sys.argv else claude()
    except Exception:
        pass
    sys.exit(0)
