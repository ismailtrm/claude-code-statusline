# Claude Code status line

A three-line status line for [Claude Code](https://code.claude.com), written in bash and jq.

```
[Opus 5.5 · medium] my-app | my-app | feat/login ~1 (+1/-0)
####------ 42% 420k/1M ▲+35k/10m | cache 1h →17:44 | +156/-23
5h 34% ↻18:54 · 7d 71% ↻Sun 00:27
```

1. **Where you are:** model and effort, directory, repo link, git branch, staged (`+`) and modified (`~`) files.
2. **Context:** how full the window is, how much it grew in the last 10 minutes, when the prompt cache expires, and lines changed in this session.
3. **Plan limits:** 5-hour and 7-day usage with reset times. Shown only when Claude Code reports them, so you won't see this line on Bedrock, for example.

## Install with your agent

Paste this into Claude Code or another coding agent:

> Clone https://github.com/ismailtrm/claude-code-statusline, read its AGENTS.md and install the status line for me.

## Install by hand

You need `jq` 1.6+ and `git`. It works whether your shell is zsh, bash or something else: the scripts run in bash, and the 3.2 version that ships with macOS is enough.

| System | Command |
|---|---|
| macOS | `brew install jq` |
| Ubuntu / Debian | `sudo apt install jq git` |
| Windows | use WSL2 and follow the Ubuntu steps |

```bash
git clone https://github.com/ismailtrm/claude-code-statusline.git
cd claude-code-statusline
bash install.sh
```

Then restart Claude Code.

The installer copies `statusline-command.sh` to `~/.claude/` and sets the `statusLine` key in `~/.claude/settings.json`. Your other settings stay as they are, and any file it replaces is backed up next to the original. If you already have a different status line, it asks first (`--yes` skips the question).

To update, run `git pull` and `bash install.sh` again.

## Reading it

- **Context bar:** yellow from 70%, red from 90%. When it changes colour, it is nearly time to `/compact`. If you set `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE`, the colours count toward that threshold instead.
- **`cache 1h →17:44`:** the prompt cache stays warm until 17:44. It turns yellow with 30 minutes left and red with 10.
- **`cache COLD`:** the next request writes the whole conversation to the cache again, which is expensive. After a long break, starting a new session is often cheaper.
- **`~?` next to the branch:** the repo's own git config defines filters (git-crypt does this, for example). Counting modified files would run those programs, so the count is skipped.
- **Plan limits:** yellow from 70%, red from 90%.

## Uninstall

```bash
s=~/.claude/settings.json
jq 'del(.statusLine)' "$s" > /tmp/settings.json && cat /tmp/settings.json > "$s" && rm /tmp/settings.json
rm ~/.claude/statusline-command.sh
rm -r ~/.cache/claude-statusline
```

## License

[MIT](LICENSE)
