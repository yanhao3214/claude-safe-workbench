#!/bin/bash
source "$(dirname -- "${BASH_SOURCE[0]}")/tunnel-lib.sh" || exit 1
load_workbench_config || exit 1
if [[ "$vscode_exe" == code ]]; then
    vscode_exe=$(type -P code) || { echo '请安装 code 命令或设置 macos.vscodeExePath。' >&2; exit 1; }
fi
[[ -f "$vscode_exe" && -x "$vscode_exe" ]] || { echo '找不到配置的 VS Code CLI。' >&2; exit 1; }
for arg in "$@"; do
    case "${arg%%=*}" in
        --user-data-dir|--extensions-dir|--proxy-server|--no-proxy-server|--proxy-bypass-list|--proxy-pac-url|--proxy-auto-detect)
            echo '启动器负责设置独立目录和代理，请移除冲突参数。' >&2; exit 2 ;;
    esac
done
prepare_claude_env || exit 1
(umask 077 && mkdir -p -- "$vscode_data_dir/extensions") || exit 1
# An integrated terminal may point the CLI at its existing VS Code instance.
unset VSCODE_IPC_HOOK_CLI VSCODE_PORTABLE VSCODE_EXTENSIONS VSCODE_APPDATA VSCODE_CWD
exec "$vscode_exe" --user-data-dir "$vscode_data_dir" --extensions-dir "$vscode_data_dir/extensions" \
    --proxy-server="$proxy_url" "$@"
