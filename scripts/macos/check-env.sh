#!/bin/bash
source "$(dirname -- "${BASH_SOURCE[0]}")/tunnel-lib.sh" || exit 1
load_workbench_config || exit 1

failures=0
report() {
    if [[ $1 -eq 0 ]]; then
        printf '[OK] %s\n' "$2"
    else
        printf '[FAIL] %s\n' "$2"
        failures=1
    fi
}

# launchctl may include environment values. Only read its top-level state and PID.
job=$(launchctl print "gui/$(id -u)/$launch_agent_label" 2>/dev/null) || job=''
state=$(awk '/^\tstate = / {print $3; exit}' <<< "$job")
pid=$(awk '/^\tpid = / {print $3; exit}' <<< "$job")
[[ "$state" == running ]]
report $? '当前用户的 launchd 作业正在运行'

executable=''
if [[ "$pid" =~ ^[1-9][0-9]*$ ]]; then
    executable=$(ps -ww -p "$pid" -o comm= 2>/dev/null) || executable=''
fi
[[ -n "$executable" && "$executable" -ef "$sing_box_exe" ]]
report $? '作业 PID 使用配置中的 sing-box 可执行文件'
check_client_config
report $? '客户端的回环 mixed 入站匹配代理端口，且仅有一个非 direct 出站'
check_tunnel_exit
report $? '指定回环代理的出口 IP 匹配'
[[ -d "$vault_dir" ]]
report $? '专属 Claude 配置目录已初始化'

python3 - "$HOME" <<'PY'
import os
import sys

default = os.path.join(sys.argv[1], ".claude")
try:
    clean = not os.path.lexists(os.path.join(sys.argv[1], ".claude.json"))
    if os.path.lexists(default):
        with os.scandir(default) as entries:
            clean = clean and not os.path.islink(default) and next(entries, None) is None
    sys.exit(0 if clean else 1)
except OSError:
    sys.exit(1)
PY
report $? '默认 Claude 目录没有残留，且不存在 ~/.claude.json'
exit "$failures"
