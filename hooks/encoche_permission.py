#!/usr/bin/env python3
"""Hook Claude Code « PermissionRequest » → Autoriser / Refuser depuis l'encoche.

Dans ~/.claude/settings.json :
  "hooks": {
    "PermissionRequest": [{"matcher": "*", "hooks": [{"type": "command",
        "command": "python3 /chemin/encoche_permission.py", "timeout": 70}]}]
  }

Si Encoche est fermée ou que tu ne réponds pas (55 s), le hook ne dit rien
et Claude Code affiche sa demande habituelle dans le terminal.
"""
import json, os, sys, urllib.request

PORT = int(os.environ.get("ENCOCHE_PORT", "47830"))

try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)

tool = data.get("tool_name", "Outil")
inp = data.get("tool_input", {}) or {}
detail = (inp.get("command") or inp.get("file_path") or inp.get("url")
          or inp.get("pattern") or json.dumps(inp, ensure_ascii=False))[:400]

req = urllib.request.Request(
    f"http://127.0.0.1:{PORT}/ask",
    data=json.dumps({
        "source": "claude",
        "project": os.path.basename(data.get("cwd", "") or os.getcwd()),
        "tool": tool,
        "detail": detail,
        "message": inp.get("description", ""),
    }).encode(),
    headers={"X-Encoche": "1", "Content-Type": "application/json"},
)
try:
    answer = json.load(urllib.request.urlopen(req, timeout=65)).get("answer")
except Exception:
    sys.exit(0)

if answer in ("allow", "deny"):
    decision = {"behavior": answer}
    if answer == "deny":
        decision["message"] = "Refusé depuis l'encoche."
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PermissionRequest", "decision": decision}}))
sys.exit(0)
