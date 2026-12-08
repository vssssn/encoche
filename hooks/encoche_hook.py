#!/usr/bin/env python3
"""Hook Claude Code → bannière Encoche.

À brancher sur les événements Notification et Stop dans ~/.claude/settings.json :
  "hooks": {
    "Notification": [{"hooks": [{"type": "command", "command": "python3 /chemin/encoche_hook.py"}]}],
    "Stop":         [{"hooks": [{"type": "command", "command": "python3 /chemin/encoche_hook.py"}]}]
  }
"""
import json, os, sys, urllib.request

PORT = int(os.environ.get("ENCOCHE_PORT", "47830"))

try:
    data = json.load(sys.stdin)
except Exception:
    data = {}

event = data.get("hook_event_name", "")
project = os.path.basename(data.get("cwd", "") or os.getcwd())

if event == "Notification" and (data.get("notification_type") == "permission_prompt"
                               or "permission" in data.get("message", "").lower()):
    sys.exit(0)  # déjà géré par encoche_permission.py (boutons dans l'encoche)

if event == "Notification":
    payload = {"title": f"Claude attend · {project}", "message": data.get("message", ""), "source": "claude", "accent": "warning"}
elif event == "Stop":
    payload = {"title": f"Claude a terminé · {project}", "message": "La tâche est finie.", "source": "claude", "accent": "good"}
else:
    payload = {"title": f"Claude · {event or 'événement'}", "message": project, "source": "claude"}

req = urllib.request.Request(
    f"http://127.0.0.1:{PORT}/notify",
    data=json.dumps(payload).encode(),
    headers={"X-Encoche": "1", "Content-Type": "application/json"},
)
try:
    urllib.request.urlopen(req, timeout=1)
except Exception:
    pass  # Encoche fermée : on ne bloque jamais Claude
