# Instructions for the installing agent

Your task: install the status line in this repo into the user's Claude Code. Talk to the user in their own language. Check the result of every step and report it briefly. If something fails, stop and ask.

## Rules

1. Before installing a system package or running anything with `sudo`, show the command and get approval.
2. Do not edit `~/.claude/settings.json` by hand. Change it only through `install.sh`, which makes a backup and writes only the `statusLine` key.
3. If the user already has a different status line, `install.sh` asks before replacing it. That decision is the user's: show them the current value, and pass `--yes` only after they agree.
4. Do not modify the files in this repo.

## Steps

1. Detect the operating system. On Windows, tell the user this has to run inside WSL2 (Ubuntu).
2. Check `jq --version` (1.6 or newer), `command -v bash`, `command -v git` and `command -v claude`. Any bash from 3.2 up works, and the user's login shell (zsh, fish, ...) does not matter. Show what is missing and install it once approved (macOS: `brew install jq`, Ubuntu: `sudo apt install jq git`).
3. From the repo root, run `bash install.sh`. The output must contain `Test run:  OK`.
4. Show the setting with `jq .statusLine ~/.claude/settings.json`.
5. Tell the user to restart Claude Code, summarize "Reading it" from the README, and list what changed: the installed file and any backups.
