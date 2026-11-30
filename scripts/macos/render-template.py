"""Render a local macOS template to stdout. Installing it is a separate step."""

import argparse
import json
import os
import plistlib
import re
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
CONFIG_DIR = ROOT / "config"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("template", choices=("launchagent", "pf-anchor"))
    args = parser.parse_args()

    with (CONFIG_DIR / "env.local.json").open(encoding="utf-8-sig") as stream:
        config = json.load(stream)
    if not isinstance(config, dict):
        parser.error("config/env.local.json must contain an object")
    mac = config.get("macos", {})
    if not isinstance(mac, dict):
        parser.error("macos must be an object in config/env.local.json")

    if args.template == "launchagent":
        label = mac.get("launchAgentLabel", "")
        if label == "":
            label = "com.claude-safe-workbench.sing-box"
        if not isinstance(label, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", label):
            parser.error("macos.launchAgentLabel must be a valid literal job label")
        template = CONFIG_DIR / "com.claude-safe-workbench.sing-box.plist.example"
        with template.open("rb") as stream:
            job = plistlib.load(stream)
        job["Label"] = label
        job["ProgramArguments"][1] = str(ROOT / "scripts" / "macos" / "tunnel-lib.sh")
        # Use the same python3 installation when the user logs in again.
        job["EnvironmentVariables"]["PATH"] = str(Path(sys.executable).parent) + os.pathsep + os.defpath
        plistlib.dump(job, sys.stdout.buffer, sort_keys=False)
        return

    user = mac.get("pfUser")
    if not isinstance(user, str) or not re.fullmatch(r"[A-Za-z][A-Za-z0-9_-]*", user) or user == "root":
        parser.error("set macos.pfUser to the dedicated non-admin client account's short name")
    host = config.get("localProxyHost", "127.0.0.1")
    port = config.get("localProxyPort", 10890)
    if host != "127.0.0.1" or type(port) is not int or not 1 <= port <= 65535:
        parser.error("set a numeric localProxyPort (1..65535) and localProxyHost 127.0.0.1")
    template = (CONFIG_DIR / "pf-macos-anchor.example.conf").read_text(encoding="utf-8")
    rendered = template.replace("__PF_USER__", user).replace("__PROXY_HOST__", host).replace("__PROXY_PORT__", str(port))
    sys.stdout.buffer.write(rendered.encode("utf-8"))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError):
        sys.exit("Could not read the local configuration or template. Check config/env.local.json and file permissions.")
