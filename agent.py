#!/usr/bin/env python3
"""Step 1: list the controls in an app and press one by number. No AI yet.

python3 agent.py              choose from the running apps
python3 agent.py Notes        go straight to one app
"""
import json
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HELPER = Path(__file__).resolve().parent / "build" / "ScreenAgentHelper.app"


class HelperError(Exception):
    def __init__(self, code, message):
        super().__init__(message)
        self.code = code


def open_app(path):
    # `open` makes the helper its own app, so macOS gives the permission to the
    # helper and not to Terminal and everything that runs in it.
    subprocess.run(["open", "-n", "-g", str(HELPER), "--args", path], check=True)


class Helper:
    def __init__(self, launch=open_app, timeout=15):
        # Only this user can open the folder, and it takes one connection.
        folder = tempfile.mkdtemp(prefix="agent-", dir="/tmp")
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as server:
                path = folder + "/s"
                server.bind(path)
                server.listen(1)
                server.settimeout(timeout)
                launch(path)
                try:
                    self.link, _ = server.accept()
                except socket.timeout:
                    raise HelperError("no_helper", "The helper didn't start.") from None
        finally:
            shutil.rmtree(folder, ignore_errors=True)
        self.link.settimeout(30)
        self.lines = self.link.makefile("r", encoding="utf-8")

    def ask(self, cmd, **arguments):
        try:
            self.link.sendall((json.dumps({"cmd": cmd, **arguments}) + "\n").encode())
            line = self.lines.readline()
        except OSError as error:
            raise HelperError("lost", f"Lost the helper: {error}") from None
        if not line:
            raise HelperError("lost", "The helper stopped.")
        reply = json.loads(line)
        if not reply.pop("ok"):
            raise HelperError(reply["code"], reply["message"])
        return reply

    def close(self):
        self.lines.close()
        self.link.close()

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()


def wait_for_permission(helper):
    if helper.ask("status")["trusted"]:
        return
    helper.ask("ask_permission")
    print("Turn on ScreenAgentHelper in System Settings > Privacy & Security > Accessibility.")
    print("Waiting... (Ctrl+C to stop)")
    while not helper.ask("status")["trusted"]:
        time.sleep(1)
    print("Permission is on.\n")


def show(listing):
    print(f"\n{listing['window'] or 'Untitled window'}")
    for control in listing["controls"]:
        name = control["name"] or "(no name)"
        off = "" if control["enabled"] else "  [greyed out]"
        print(f"{control['id']:>4}  {control['kind']:<12} {name}{off}")
    unnamed = sum(not control["name"] for control in listing["controls"])
    print(f"{len(listing['controls'])} controls, {unnamed} without a name.")
    if listing["partial"]:
        print("This window is large, so the list is incomplete.")


def choose_app(helper):
    apps = helper.ask("apps")["apps"]
    for number, name in enumerate(apps, 1):
        print(f"{number:>3}  {name}")
    while True:
        choice = input("App number: ").strip()
        if choice.isdigit() and 1 <= int(choice) <= len(apps):
            return apps[int(choice) - 1]


def main():
    if not HELPER.exists():
        sys.exit("Build the helper first: bash build.sh")
    with Helper() as helper:
        wait_for_permission(helper)
        app = " ".join(sys.argv[1:]) or choose_app(helper)
        listing = helper.ask("list", app=app)
        show(listing)
        while True:
            choice = input("\nNumber to press, r to list again, q to quit: ").strip().lower()
            if choice == "q":
                return
            try:
                if choice.isdigit():
                    done = helper.ask("press", snapshot=listing["snapshot"], id=int(choice))
                    note = " (found again after a change)" if done["refound"] else ""
                    result = "Done" if done["confirmed"] else "Sent, but the app didn't confirm"
                    print(f"{result}: {done['name'] or 'control'} via {done['method']}{note}")
                    time.sleep(0.6)
                elif choice != "r":
                    continue
                listing = helper.ask("list", app=app)
                show(listing)
            except HelperError as error:
                if error.code == "lost":
                    raise
                print(error)


if __name__ == "__main__":
    try:
        main()
    except HelperError as error:
        sys.exit(str(error))
    except (KeyboardInterrupt, EOFError):
        print()
