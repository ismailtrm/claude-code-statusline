#!/usr/bin/env bash

# Claude Code Status Line (3-line: git info, context + prompt cache, plan limits)
# Single jq call for performance. Works with bash 3.2+ on Linux and macOS, whatever the login shell is

IFS= read -r -d '' input
now=${EPOCHSECONDS:-$(date +%s)}  # EPOCHSECONDS is bash 5+; macOS ships bash 3.2

# Context growth needs history: a few (time, tokens) samples per session
session_id="nosession"
[[ $input =~ \"session_id\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9_-]+)\" ]] && session_id="${BASH_REMATCH[1]}"
# State lives in a private per-user directory: predictable names in /tmp could be planted by another user
STATE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/claude-statusline"
[ -d "$STATE_DIR" ] || (umask 077; mkdir -p "$STATE_DIR")
CTX_STATE="${STATE_DIR}/ctx-${session_id}"
samples=""
if [ -f "$CTX_STATE" ]; then samples=$(<"$CTX_STATE")
else find "$STATE_DIR" -type f -mtime +7 -delete 2>/dev/null; fi

# Extract and derive all values in a single jq invocation
eval "$(jq -r --argjson now "$now" --arg st "$samples" '
  def k: if . >= 999500 then ((. / 100000 | round) / 10 | tostring) + "M"
         elif . >= 1000 then (. / 1000 | round | tostring) + "k"
         else (round | tostring) end;
  (.context_window // {}) as $cw
  | ($cw.current_usage // {}) as $cu
  | ($cw.context_window_size // 200000) as $win
  | (($cu.input_tokens // 0) + ($cu.cache_creation_input_tokens // 0) + ($cu.cache_read_input_tokens // 0)) as $cu_sum
  | (if ($cw.total_input_tokens // 0) > 0 then $cw.total_input_tokens else $cu_sum end) as $tok
  | ($cw.used_percentage // (if $win > 0 then $tok / $win * 100 else 0 end)) as $pct
  # Samples: at most one per 20s, restarted when the context shrinks by half (compact, clear)
  | ($st | try fromjson catch [] | if type == "array" then . else [] end) as $old
  | ($old | last) as $last
  | (if $tok <= 0 then $old
     elif $last == null or $tok < $last[1] * 0.5 then [[$now, $tok]]
     elif $tok != $last[1] and $now - $last[0] >= 20 then $old + [[$now, $tok]]
     else $old end) as $s
  # Keep the last 10 minutes plus the newest older sample, which is the baseline
  | ([($s | map(select(.[0] < $now - 600)) | last)] + ($s | map(select(.[0] >= $now - 600))) | map(select(. != null))) as $kept
  | (if $tok > 0 and ($kept | length) > 0 then $tok - $kept[0][1] else 0 end) as $delta
  | (.prompt_cache // {}) as $pc
  | (if ($pc.caching_observed // false) | not then "none"
     elif ($pc.warm // false) and (($pc.expires_at // 0) > $now) then "warm"
     else "cold" end) as $cache_state
  | (.rate_limits // {}) as $rl
  | [ "model=\(.model.display_name // "N/A" | @sh)",
      "effort=\(.effort.level // "" | @sh)",
      "lines_added=\(.cost.total_lines_added // 0 | @sh)",
      "lines_removed=\(.cost.total_lines_removed // 0 | @sh)",
      "agent_name=\(.agent.name // "" | @sh)",
      "directory=\(.workspace.current_dir // "~" | @sh)",
      "repo_host=\(.workspace.repo.host // "" | @sh)",
      "repo_owner=\(.workspace.repo.owner // "" | @sh)",
      "repo_name=\(.workspace.repo.name // "" | @sh)",
      "fast_mode=\(.fast_mode // false | @sh)",
      "used_int=\($pct | round | @sh)",
      "remaining_int=\($cw.remaining_percentage // (100 - $pct) | round | @sh)",
      "ctx_tokens=\(if $tok > 0 then "\($tok | k)/\($win | k)" else "" end | @sh)",
      "ctx_delta=\(if $delta >= 1000 then "▲+\($delta | k)/10m" elif $delta <= -1000 then "▼-\(-$delta | k)/10m" else "" end | @sh)",
      "cache_state=\($cache_state | @sh)",
      "cache_ttl=\($pc.ttl // "" | @sh)",
      "cache_until=\(if $cache_state == "warm" then ($pc.expires_at | strflocaltime("%H:%M")) else "" end | @sh)",
      "cache_left_min=\(if $cache_state == "warm" then (($pc.expires_at - $now) / 60 | floor) else 0 end | @sh)",
      "cache_recache=\($pc.recache_tokens_if_cold // 0 | if . > 0 then k else "" end | @sh)",
      "cache_misses=\($pc.misses // 0 | @sh)",
      "cache_miss_cause=\($pc.last_miss_cause.causes[0]? // "" | @sh)",
      "five_pct=\($rl.five_hour.used_percentage // "" | if . == "" then . else round end | @sh)",
      "five_resets=\($rl.five_hour.resets_at // "" | if . == "" then . else strflocaltime("%H:%M") end | @sh)",
      "seven_pct=\($rl.seven_day.used_percentage // "" | if . == "" then . else round end | @sh)",
      "seven_resets=\($rl.seven_day.resets_at // "" | if . == "" then . else strflocaltime("%a %H:%M") end | @sh)",
      "new_samples=\($kept | tojson | @sh)"
    ] | .[]
' <<< "$input")"

if [ -n "$new_samples" ] && [ "$new_samples" != "[]" ] && [ "$new_samples" != "$samples" ]; then
    printf '%s' "$new_samples" > "${CTX_STATE}.$$" && mv "${CTX_STATE}.$$" "$CTX_STATE"
fi

dir_name="${directory##*/}"
# Names come from outside (a cloned repo, a directory): drop control characters so they cannot drive the terminal
for v in model effort agent_name dir_name repo_host repo_owner repo_name cache_ttl cache_miss_cause; do
    printf -v "$v" '%s' "${!v//[[:cntrl:]]/}"
done
used_int=${used_int:-0}

# Colors
CYAN=$'\033[36m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'
RED=$'\033[31m'; MAGENTA=$'\033[35m'; DIM=$'\033[2m'; RESET=$'\033[0m'

# Git caching (5s TTL)
cache_key=${directory//[^A-Za-z0-9]/_}
# a negative offset past the start yields nothing, so only a longer key is cut
[ "${#cache_key}" -gt 100 ] && cache_key=${cache_key: -100}
CACHE_FILE="${STATE_DIR}/git-${cache_key}"
# Read-only git that does not run programs named by the repo's own config (fsmonitor, hooks, external diff, textconv)
safe_git() {
    GIT_OPTIONAL_LOCKS=0 GIT_NO_LAZY_FETCH=1 git -c core.fsmonitor=false -c core.hooksPath=/dev/null \
        -c diff.autoRefreshIndex=false -c safe.bareRepository=explicit -C "$directory" "$@" 2>/dev/null
}
# A working-tree diff runs clean filters. Filters from the user's own config (git-lfs) are fine,
# ones defined by the repo itself (or plugged into git-lfs by it) are not; if that cannot be determined, assume the repo has them
repo_has_filters() {
    local out
    out=$(safe_git config --includes --show-scope --name-only --list) || return 0
    # Bytewise: in a UTF-8 locale a name with invalid bytes would not match
    printf '%s\n' "$out" | LC_ALL=C grep -qiE '^(local|worktree)[[:space:]]+(filter|lfs\.extension)\.'
}
refresh_git_cache() {
    local cts
    if [ -f "$CACHE_FILE" ]; then
        IFS='|' read -r cts _ < "$CACHE_FILE"
        [[ $cts =~ ^[0-9]+$ ]] && [ "$cts" -le "$now" ] && [ $((now - cts)) -le 5 ] && return
    fi
    if safe_git rev-parse --git-dir > /dev/null; then
        branch=$(safe_git branch --show-current)
        cached_out=$(safe_git diff --no-ext-diff --no-textconv --ignore-submodules=dirty --cached --numstat)
        unstaged_out=""; unstaged_skipped=""
        if repo_has_filters; then unstaged_skipped=1
        else unstaged_out=$(safe_git diff --no-ext-diff --no-textconv --ignore-submodules=dirty --numstat); fi
        read -r staged modified lines_add lines_del < <(printf '%s\n@@\n%s\n' "$cached_out" "$unstaged_out" | awk '/^@@$/{u=1;next} NF{if(u)m++;else s++;a+=$1;d+=$2} END{print s+0,m+0,a+0,d+0}')
        [ -n "$unstaged_skipped" ] && modified="?"
        echo "$now|$branch|$staged|$modified|$lines_add|$lines_del" > "$CACHE_FILE"
    else
        echo "$now|||||" > "$CACHE_FILE"
    fi
}
refresh_git_cache
IFS='|' read -r _ branch staged modified lines_add lines_del < "$CACHE_FILE"
remote=""
[ -n "$repo_host" ] && [ -n "$repo_owner" ] && [ -n "$repo_name" ] && remote="https://${repo_host}/${repo_owner}/${repo_name}"

# Build git info
git_info=""
if [ -n "$branch" ]; then
    if [ -n "$remote" ]; then
        git_info=" | "$'\033]8;;'"${remote}"$'\a'"${repo_name}"$'\033]8;;\a'" | ${CYAN}${branch}${RESET}"
    else
        git_info=" | ${CYAN}${branch}${RESET}"
    fi
    [ "$staged" -gt 0 ] 2>/dev/null && git_info="${git_info} ${GREEN}+${staged}${RESET}"
    { [ "$modified" = "?" ] || [ "$modified" -gt 0 ] 2>/dev/null; } && git_info="${git_info} ${YELLOW}~${modified}${RESET}"
    if [ "${lines_add:-0}" -gt 0 ] || [ "${lines_del:-0}" -gt 0 ] 2>/dev/null; then
        git_info="${git_info} ${DIM}(${GREEN}+${lines_add:-0}${RESET}${DIM}/${RED}-${lines_del:-0}${RESET}${DIM})${RESET}"
    fi
fi

agent_display=""
[ -n "$agent_name" ] && agent_display=" | ${MAGENTA}Agent: ${agent_name}${RESET}"

model_display="$model"
[ -n "$effort" ] && model_display="${model} · ${effort}"
[ "$fast_mode" = "true" ] && model_display="${model_display} · fast"

# LINE 1: Model, effort, directory, git, agent
printf '%s\n' "${DIM}[${model_display}] ${dir_name}${git_info}${agent_display}${RESET}"

# Context bar. With an auto-compact threshold set, the colour counts toward it, not toward a full window
tokens_suffix=""
[ -n "$ctx_tokens" ] && tokens_suffix=" ${ctx_tokens}"
compact_at="${CLAUDE_AUTOCOMPACT_PCT_OVERRIDE:-}"
[[ $compact_at =~ ^[0-9]+$ ]] && [ "$compact_at" -ge 1 ] && [ "$compact_at" -le 100 ] || compact_at=""
filled=$((used_int / 10)); [ "$filled" -gt 10 ] && filled=10
empty=$((10 - filled))
bar=""
if [ "$filled" -gt 0 ]; then printf -v bar "%${filled}s" ''; bar=${bar// /#}; fi
if [ "$empty" -gt 0 ]; then printf -v pad "%${empty}s" ''; bar="${bar}${pad// /-}"; fi
# Bands use the shown percentage (yellow from threshold-20, red from threshold-10). Claude Code applies
# the threshold to (window - 20000), so compaction itself fires a point or two below the shown threshold
if [ -n "$compact_at" ]; then
    ctx_color="$GREEN"; compact_note=""
    if [ "$used_int" -ge $((compact_at - 10)) ]; then ctx_color="$RED"; compact_note=" · compact ${compact_at}%"
    elif [ "$used_int" -ge $((compact_at - 20)) ]; then ctx_color="$YELLOW"; compact_note=" · compact ${compact_at}%"; fi
    ctx_status="${ctx_color}${bar}${RESET} ${used_int}%${tokens_suffix}${ctx_color}${compact_note}${RESET}"
elif [ "$used_int" -ge 90 ] 2>/dev/null; then
    ctx_status="${RED}!! ${used_int}%${tokens_suffix} !! (${remaining_int:-?}% left)${RESET}"
elif [ "$used_int" -ge 70 ] 2>/dev/null; then
    ctx_status="${YELLOW}! ${used_int}%${tokens_suffix}${RESET}"
else
    ctx_status="${GREEN}${bar}${RESET} ${used_int}%${tokens_suffix}"
fi
[ -n "$ctx_delta" ] && ctx_status="${ctx_status} ${ctx_delta}"

# Prompt cache: a cold cache re-writes the whole context on the next request
cache_display=""
if [ "$cache_state" = "warm" ]; then
    cache_color="$GREEN"
    [ "$cache_left_min" -le 30 ] 2>/dev/null && cache_color="$YELLOW"
    [ "$cache_left_min" -le 10 ] 2>/dev/null && cache_color="$RED"
    cache_display=" | ${cache_color}cache ${cache_ttl:+${cache_ttl} }→${cache_until}${RESET}"
elif [ "$cache_state" = "cold" ]; then
    cache_display=" | ${RED}cache COLD${cache_recache:+ (re-cache ${cache_recache})}${RESET}"
fi
if [ -n "$cache_display" ] && [ "${cache_misses:-0}" -gt 0 ] 2>/dev/null; then
    cache_display="${cache_display} ${YELLOW}· ${cache_misses} miss${cache_miss_cause:+ (${cache_miss_cause})}${RESET}"
fi

# Lines changed
lines_display=""
total_lines=$((lines_added + lines_removed))
[ "$total_lines" -gt 0 ] && lines_display=" | ${GREEN}+${lines_added}${RESET}/${RED}-${lines_removed}${RESET}"

# LINE 2: Context bar, growth, prompt cache, lines
printf '%s\n' "${DIM}${ctx_status}${cache_display}${lines_display}${RESET}"

# Plan limits (reported by Claude Code after the first response of a session)
limit_color() {
    if [ "$1" -ge 90 ] 2>/dev/null; then printf '%s' "$RED"
    elif [ "$1" -ge 70 ] 2>/dev/null; then printf '%s' "$YELLOW"
    else printf '%s' "$GREEN"; fi
}
plan_display=""
if [ -n "$five_pct" ]; then
    plan_display="$(limit_color "$five_pct")5h ${five_pct}%${five_resets:+ ↻${five_resets}}${RESET}"
fi
if [ -n "$seven_pct" ]; then
    [ -n "$plan_display" ] && plan_display="${plan_display}${DIM} · ${RESET}"
    plan_display="${plan_display}$(limit_color "$seven_pct")7d ${seven_pct}%${seven_resets:+ ↻${seven_resets}}${RESET}"
fi

# LINE 3: Plan limits
[ -n "$plan_display" ] && printf '%s\n' "${plan_display}"
exit 0
