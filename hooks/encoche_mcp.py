#!/usr/bin/env python3
"""Serveur MCP (stdio) d'Encoche : un agent peut afficher sa progression,
envoyer une notification ou te poser une question dans l'encoche.

Outils : encoche_notify, encoche_progress, encoche_ask
"""
import json, os, sys, urllib.request

PORT = int(os.environ.get("ENCOCHE_PORT", "47830"))
PROJECT = os.path.basename(os.getcwd())

TOOLS = [
    {
        "name": "encoche_notify",
        "description": "Affiche une bannière dans l'encoche du Mac de l'utilisateur (fin d'étape importante, résultat, alerte).",
        "inputSchema": {"type": "object", "properties": {
            "title": {"type": "string", "description": "Première ligne, courte."},
            "message": {"type": "string", "description": "Deuxième ligne (facultative)."},
            "accent": {"type": "string", "enum": ["good", "warning", "critical", "neutral"]},
        }, "required": ["title"]},
    },
    {
        "name": "encoche_progress",
        "description": "Montre l'avancement d'une tâche longue dans l'encoche (ex. étape 3 sur 5). Appelle-le à chaque étape ; step = total termine.",
        "inputSchema": {"type": "object", "properties": {
            "task": {"type": "string"}, "step": {"type": "integer"}, "total": {"type": "integer"},
        }, "required": ["task", "step", "total"]},
    },
    {
        "name": "encoche_ask",
        "description": "Pose une question à choix (2 à 4 réponses courtes) à l'utilisateur dans l'encoche et attend sa réponse (55 s max). Renvoie l'option choisie, ou 'timeout'.",
        "inputSchema": {"type": "object", "properties": {
            "question": {"type": "string"},
            "options": {"type": "array", "items": {"type": "string"}, "minItems": 2, "maxItems": 4},
        }, "required": ["question", "options"]},
    },
]


def post(path, payload, timeout=2):
    req = urllib.request.Request(
        f"http://127.0.0.1:{PORT}{path}", data=json.dumps(payload).encode(),
        headers={"X-Encoche": "1", "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.load(r)


def call(name, args):
    if name == "encoche_notify":
        post("/notify", {"title": args.get("title", ""), "message": args.get("message", ""),
                         "accent": args.get("accent"), "source": "claude"})
        return "Notification affichée."
    if name == "encoche_progress":
        post("/progress", {"task": args.get("task", ""), "step": int(args.get("step", 0)),
                           "total": int(args.get("total", 1))})
        return "Progression mise à jour."
    if name == "encoche_ask":
        r = post("/ask", {"source": "claude", "project": PROJECT, "tool": "Question",
                          "message": args.get("question", ""), "options": args.get("options", [])[:4]},
                 timeout=65)
        return f"Réponse de l'utilisateur : {r.get('answer', 'timeout')}"
    raise ValueError(f"outil inconnu : {name}")


def respond(id_, result=None, error=None):
    msg = {"jsonrpc": "2.0", "id": id_}
    if error:
        msg["error"] = {"code": -32601, "message": error}
    else:
        msg["result"] = result
    sys.stdout.write(json.dumps(msg) + "\n")
    sys.stdout.flush()


for line in sys.stdin:
    try:
        req = json.loads(line)
    except Exception:
        continue
    method, id_ = req.get("method"), req.get("id")
    if id_ is None:
        continue  # notification (ex. notifications/initialized)
    if method == "initialize":
        respond(id_, {"protocolVersion": req.get("params", {}).get("protocolVersion", "2024-11-05"),
                      "capabilities": {"tools": {}},
                      "serverInfo": {"name": "encoche", "version": "0.2.0"}})
    elif method == "tools/list":
        respond(id_, {"tools": TOOLS})
    elif method == "tools/call":
        p = req.get("params", {})
        try:
            text, err = call(p.get("name"), p.get("arguments") or {}), False
        except Exception as e:
            text, err = f"Encoche indisponible ({e}). Est-ce que l'app tourne ?", True
        respond(id_, {"content": [{"type": "text", "text": text}], "isError": err})
    elif method == "ping":
        respond(id_, {})
    else:
        respond(id_, error=f"méthode non gérée : {method}")
