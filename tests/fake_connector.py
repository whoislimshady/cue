# A pretend connector for the tests. It speaks MCP over its input and output.
import json, os, sys

TOOLS = [
    ("list_events", "Lists the events in the team calendar for a day of the week", {"day": {"type": "string", "description": "Such as Monday"}}, ["day"], {"readOnlyHint": True}),
    ("create_event", "Adds an event to the team calendar", {"title": {"type": "string"}, "day": {"type": "string"}, "time": {"type": "string", "description": "HH:MM"}, "attendees": {"type": "array", "items": {"type": "string"}, "description": "Only if people are to be invited"}}, ["title", "day", "time"], {}),
    ("delete_event", "Deletes an event from the team calendar", {"title": {"type": "string"}}, ["title"], {}),
    ("search_issues", "Searches the bug reports and issues of a software project", {"query": {"type": "string"}, "state": {"type": "string", "enum": ["open", "closed"]}}, ["query"], {"readOnlyHint": True}),
    ("send_message", "Sends a chat message to a person on the team", {"to": {"type": "string"}, "text": {"type": "string"}}, ["to", "text"], {}),
    ("convert_currency", "Converts an amount of money from one currency to another", {"amount": {"type": "number"}, "from": {"type": "string"}, "into": {"type": "string"}}, ["amount", "from", "into"], {"readOnlyHint": True}),
]

def call(name, given):
    if name == "list_events": return f"{given['day']}: 09:30 Planning with Ravi. 15:00 Demo for Kestrel."
    if name == "search_issues": return f"#41 Login page is blank (open)\n#38 {given['query']} fails at night (closed)"
    if name == "convert_currency": return f"{given['amount']} {given['from']} = {given['amount'] * 84:.0f} {given['into']}"
    if name == "secret": return os.environ.get("SECRET", "none") + " " + os.environ.get("CUE_TEST_PRIVATE", "clean")
    return f"{name}: " + json.dumps(given, sort_keys=True)

for line in sys.stdin:
    message = json.loads(line)
    if "id" not in message: continue
    method, reply = message["method"], {}
    if method == "initialize": reply = {"protocolVersion": "2025-06-18", "capabilities": {"tools": {}}, "serverInfo": {"name": "fake", "version": "1"}}
    if method == "tools/list":
        # In two pages, as big ones do.
        some = TOOLS[3:] if message.get("params", {}).get("cursor") else TOOLS[:3]
        reply = {"tools": [{"name": n, "description": d, "inputSchema": {"type": "object", "properties": p, "required": r}, "annotations": a} for n, d, p, r, a in some]}
        if some[0][0] == "list_events": reply["nextCursor"] = "2"
    if method == "tools/call":
        name = message["params"]["name"]
        if name == "die": sys.exit(1)
        reply = {"content": [{"type": "text", "text": call(name, message["params"]["arguments"])}]} if name != "broken" else {"content": [{"type": "text", "text": "no such day"}], "isError": True}
    print(json.dumps({"jsonrpc": "2.0", "id": message["id"], "result": reply}), flush=True)
