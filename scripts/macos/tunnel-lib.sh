#!/bin/bash
# Shared by the macOS launchers. All local settings come from the current checkout.
workbench_root=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P) || exit 1

load_workbench_config() {
    local values=() field
    command -v python3 >/dev/null 2>&1 || { echo '需要 python3 来读取 JSON 配置。' >&2; return 1; }
    while IFS= read -r -d '' field; do
        values+=("$field")
    done < <(python3 - "$workbench_root" <<'PY'
import ipaddress
import json
import os
import re
import sys

root = sys.argv[1]
home = os.path.expanduser("~")

def path(raw):
    for prefix in ("~", "$HOME", "${HOME}"):
        if raw == prefix or raw.startswith(prefix + "/"):
            raw = home + raw[len(prefix):]
            break
    return os.path.realpath(os.path.join(root, raw))

def overlaps(a, b):
    # Default macOS volumes are case-insensitive, including for paths not yet created.
    a, b = a.casefold(), b.casefold()
    return os.path.commonpath([a, b]) in (a, b)

def setting(data, key, default):
    value = data.get(key, default)
    if not isinstance(value, str) or "\0" in value:
        raise ValueError(key)
    return value or default

try:
    with open(os.path.join(root, "config", "env.local.json"), encoding="utf-8-sig") as stream:
        cfg = json.load(stream)
    mac = cfg.get("macos", {})
    if not isinstance(mac, dict):
        raise ValueError("macos")
    ip = setting(cfg, "expectedExitIp", "")
    ipaddress.ip_address(ip)
    port = cfg.get("localProxyPort", 10890)
    if cfg.get("localProxyHost", "127.0.0.1") != "127.0.0.1" or type(port) is not int or not 1 <= port <= 65535:
        raise ValueError("proxy")
    label = setting(mac, "launchAgentLabel", "com.claude-safe-workbench.sing-box")
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", label):
        raise ValueError("launchAgentLabel")
    vault = path(setting(mac, "claudeVaultDir", "~/.claude-isolated"))
    code_data = path(setting(mac, "vscodeDataDir", "~/.vscode-claude-isolated"))
    ordinary = [path("~/.claude"), path("~/.claude.json"), path("~/.vscode"), path("~/Library/Application Support/Code")]
    if overlaps(vault, code_data) or any(overlaps(d, usual) for d in (vault, code_data) for usual in ordinary):
        raise ValueError("isolation directories")
    code = setting(mac, "vscodeExePath", "code")
    fields = [
        ip, "http://127.0.0.1:" + str(port), setting(cfg, "targetTimezone", "UTC"), label,
        path(setting(mac, "singBoxExePath", "bin/sing-box")),
        path(setting(mac, "singBoxConfigPath", "config/sing-box.client.local.json")),
        vault, code_data, code if code == "code" else path(code),
    ]
    sys.stdout.buffer.write(b"\0".join(os.fsencode(v) for v in fields) + b"\0")
except (OSError, ValueError, TypeError, AttributeError):
    sys.exit("请检查 config/env.local.json 的 JSON、出口 IP、回环代理、launchAgentLabel 和独立目录配置。")
PY
    )
    [[ ${#values[@]} -eq 9 ]] || return 1
    expected_exit_ip=${values[0]}
    proxy_url=${values[1]}
    target_timezone=${values[2]}
    launch_agent_label=${values[3]}
    sing_box_exe=${values[4]}
    sing_box_config=${values[5]}
    vault_dir=${values[6]}
    vscode_data_dir=${values[7]}
    vscode_exe=${values[8]}
}

check_tunnel_exit() {
    local observed
    observed=$(NO_PROXY= no_proxy= command curl -q --noproxy '' --proxy "$proxy_url" \
        --fail --silent --max-time 8 https://api64.ipify.org) &&
        [[ -n "$observed" && "$observed" == "$expected_exit_ip" ]]
}

check_client_config() {
    python3 - "$sing_box_config" "${proxy_url##*:}" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding="utf-8-sig") as stream:
        client = json.load(stream)
    inbounds = client["inbounds"]
    if not isinstance(inbounds, list) or len(inbounds) != 1 or not isinstance(inbounds[0], dict):
        sys.exit(1)
    inbound = inbounds[0]
    port = inbound.get("listen_port")
    if inbound.get("type") != "mixed" or inbound.get("listen") != "127.0.0.1" or type(port) is not int or port != int(sys.argv[2]):
        sys.exit(1)
    outbounds = client["outbounds"]
    if not isinstance(outbounds, list) or len(outbounds) != 1 or not isinstance(outbounds[0], dict):
        sys.exit(1)
    kind = outbounds[0].get("type")
    sys.exit(0 if isinstance(kind, str) and kind.strip() and kind == kind.strip() and kind != "direct" else 1)
except (OSError, ValueError, KeyError, TypeError):
    sys.exit(1)
PY
}

prepare_claude_env() {
    check_tunnel_exit || { echo '无法经指定代理确认预期出口，已阻止启动。' >&2; return 1; }
    (umask 077 && mkdir -p -- "$vault_dir") || return 1
    export CLAUDE_CONFIG_DIR="$vault_dir" TZ="$target_timezone"
    export HTTP_PROXY="$proxy_url" HTTPS_PROXY="$proxy_url" ALL_PROXY="$proxy_url"
    export http_proxy="$proxy_url" https_proxy="$proxy_url" all_proxy="$proxy_url"
    export NO_PROXY='localhost,127.0.0.1,::1' no_proxy='localhost,127.0.0.1,::1'
    export DISABLE_TELEMETRY=1 DISABLE_ERROR_REPORTING=1 CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 DO_NOT_TRACK=1
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    [[ $# -eq 1 && $1 == run-tunnel ]] || { echo '用法：tunnel-lib.sh run-tunnel' >&2; exit 2; }
    load_workbench_config || exit 1
    [[ -f "$sing_box_exe" && -x "$sing_box_exe" ]] || { echo '未找到可执行的 sing-box。' >&2; exit 1; }
    check_client_config || { echo '客户端须仅有一个匹配本地代理端口的回环 mixed 入站和一个非 direct 出站。' >&2; exit 1; }
    cd -- "$workbench_root" || exit 1
    umask 077
    exec "$sing_box_exe" run -c "$sing_box_config"
fi
