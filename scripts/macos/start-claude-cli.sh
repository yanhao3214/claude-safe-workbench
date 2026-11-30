#!/bin/bash
# Run as a separate process, including when invoked from the shell profile.
source "$(dirname -- "${BASH_SOURCE[0]}")/tunnel-lib.sh" || exit 1
load_workbench_config || exit 1
claude_exe=$(type -P claude) || { echo 'PATH 中没有可执行的 claude。' >&2; exit 1; }
prepare_claude_env || exit 1
exec "$claude_exe" "$@"
