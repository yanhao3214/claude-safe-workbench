# Put these lines in ~/.zshrc or ~/.bashrc (replace the path):
# CLAUDE_WORKBENCH_ROOT='/absolute/path/to/claude-safe-workbench'
# source "$CLAUDE_WORKBENCH_ROOT/scripts/macos/zshrc-snippet.sh"

if [ -z "${CLAUDE_WORKBENCH_ROOT:-}" ] || [ ! -f "$CLAUDE_WORKBENCH_ROOT/scripts/macos/start-claude-cli.sh" ]; then
    printf '%s\n' '请先将 CLAUDE_WORKBENCH_ROOT 设为此仓库的绝对路径。' >&2
    return 1
fi
unalias claude 2>/dev/null || :
function claude {
    /bin/bash "$CLAUDE_WORKBENCH_ROOT/scripts/macos/start-claude-cli.sh" "$@"
}
