#!/bin/sh
# Lists Orca, bots and command line agents that are running, and programs they left behind. Prints nothing if it finds none.
# This catches a forgotten program, not an attack: a program can hide from it, and one with an unknown name is not found.
#
#   running-bots.sh [process ID]    of the script that asks. Its own arguments do not count, only where it was started.
#
# Looks at the path of each program, what a shell or an interpreter such as node runs, variables that agents give to the programs
# they start, and the folder a program works in. macOS hides the variables of its own programs. Shows no arguments, which could be private.
set -e
export LC_ALL=C
{
    ps -axwwo pid=,ppid=,comm= | sed 's/^/path /'
    ps -axwwo pid=,command= | sed 's/^/arguments /'
    ps -axEwwo pid=,command= | sed 's/^/variables /'
    { lsof -w -a -u "$(id -u)" -d cwd -Fpn 2>/dev/null || true; } | sed -n 's/^p//p; s/^n/folder /p'  # the process ID on a line before
} | awk -v asks="${1:-0}" '
    # The rest of the line, because paths have spaces
    function rest(fields,  i, text) { text = $0; for (i = 0; i < fields; i++) sub(/^ *[^ ]+ */, "", text); return text }
    function found(pid) { if (pid in path && !(pid in bot)) { bot[pid] = 1; order[++count] = pid } }
    BEGIN { names = "orca|claude|codex|gemini|opencode|openclaw|aider|copilot|cursor-agent|cursor\\.app|windsurf|goose" }
    $1 == "path" {
        path[$2] = rest(3); parent[$2] = $3
        if (tolower(path[$2]) ~ names && path[$2] !~ /^\/(System|usr\/libexec)\//) found($2)
    }
    $1 == "arguments" && $2 != asks {
        name = path[$2]; sub(/.*\//, "", name)
        if (name ~ /^-?(node|bun|deno|[Pp]ython[0-9.]*|ruby|sh|bash|zsh|fish)$/ && tolower(rest(2)) ~ names) found($2)
    }
    $1 == "variables" && / (CLAUDECODE|CLAUDE_CODE_[A-Z_]+|ORCA_[A-Z_]+|CODEX_[A-Z_]+)=/ { found($2) }
    $1 == "folder" { if (tolower(rest(1)) ~ /\/(orca\/workspaces|\.claude|\.codex)(\/|$)/) found(process) }
    NF == 1 { process = $1 }
    # The Proofly that the owner uses may have been started by a bot. It and the programs it started do not count.
    function is_proofly(pid) { return path[pid] ~ /\/Proofly\.app\/Contents\/(MacOS\/Proofly|Helpers\/llama-server)$/ }
    END { for (i = 1; i <= count; i++) { pid = order[i]; if (!is_proofly(pid) && !is_proofly(parent[pid])) print pid, path[pid] } }'
