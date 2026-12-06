#!/bin/bash
# Antigravity CLI (agy) status line, modeled on ai/claude/claude-statusline.sh.
input=$(cat)

bold=$'\033[1m'
dim=$'\033[2m'
cyan=$'\033[36m'
green=$'\033[32m'
yellow=$'\033[33m'
red=$'\033[31m'
reset=$'\033[0m'
blue=$'\033[38;2;66;133;244m'   # Antigravity brand color

cwd=$(echo "$input" | jq -r '.cwd // .workspace.current_dir // empty')

name=$(echo "$input" | jq -r '.conversation_title // empty')
if [ -n "$name" ] && [ ${#name} -gt 28 ]; then
  name="${name:0:27}…"
fi

session_id=$(echo "$input" | jq -r '.conversation_id // .session_id // empty')
session_code=${session_id:0:8}

# Current wormhole project/task for the session's directory.
task=""
if [ -n "$cwd" ] && command -v wormhole >/dev/null 2>&1; then
  task=$(cd "$cwd" 2>/dev/null && timeout 1 wormhole project show -o json 2>/dev/null \
    | jq -r 'if .branch then "\(.name):\(.branch)" else .name end' 2>/dev/null)
fi

model=$(echo "$input" | jq -r '.model.display_name // .model.id // empty')
mode=$(echo "$input" | jq -r '.cycle_mode // empty')
[ -n "$mode" ] && model="${model:+$model }[$mode]"

# Context usage relative to context window size, color-coded by percentage.
ctx_data=$(echo "$input" | jq -r '
  .context_window as $c
  | if $c == null then empty
    else
      (($c.total_input_tokens // 0) + ($c.total_output_tokens // 0)) as $used
      | ($c.context_window_size // 0) as $max
      | ($c.used_percentage // (if $max > 0 then ($used / $max * 100) else 0 end)) as $pct
      | if $max > 0 then
          "\($pct | floor)\t\($used / 1000 | floor)k/\($max / 1000 | floor)k (\($pct | floor)%)"
        elif $used > 0 then
          "0\t\($used / 1000 | floor)k"
        else empty end
    end')
ctx=""
if [ -n "$ctx_data" ]; then
  pct="${ctx_data%%$'\t'*}"
  ctx_text="${ctx_data#*$'\t'}"
  if [ "$pct" -ge 80 ]; then ctx="$red$ctx_text$reset"
  elif [ "$pct" -ge 50 ]; then ctx="$yellow$ctx_text$reset"
  else ctx="$green$ctx_text$reset"
  fi
fi

cost_usd=$(echo "$input" | jq -r '.cost.total_usd // empty')
cost=""
if [ -n "$cost_usd" ]; then
  cost=$(printf '$%.2f' "$cost_usd")
fi

# AI credits are not in the statusline input. Fetching them takes ~1.5s, so the
# value shown comes from a cache refreshed in the background and may be up to a
# minute stale (and is absent on the very first render).
credits_cache="${XDG_CACHE_HOME:-$HOME/.cache}/agy-statusline/credits"
mkdir -p "${credits_cache%/*}"
if [ -z "$(find "$credits_cache" -mmin -1 2>/dev/null)" ]; then
  touch "$credits_cache"
  (timeout 20 agy -p /credits --output-format json 2>/dev/null \
    | jq -r '.command.data.remaining_credits // empty' > "$credits_cache.tmp" \
    && mv "$credits_cache.tmp" "$credits_cache") >/dev/null 2>&1 &
fi
credits=$(head -1 "$credits_cache" 2>/dev/null)

email=$(echo "$input" | jq -r '.email // empty')
payer=""
case "$email" in
  *@temporal.io) payer="${dim}temporal$reset" ;;
  "") payer="" ;;
  *) payer="$bold${yellow}${email%@*}$reset" ;;
esac

# Active background tasks or running subagents, if any.
bg=""
task_count=$(echo "$input" | jq -r '.task_count // 0')
running_subagents=$(echo "$input" | jq -r '[.subagents[]? | select(.status == "running")] | length')
[ "${running_subagents:-0}" -gt 0 ] && bg="${bg:+$bg }${running_subagents}ag"
[ "${task_count:-0}" -gt 0 ] && bg="${bg:+$bg }${task_count}bg"

identity="$bold${blue}agy$reset$bold${name:+: $name}$reset"
[ -n "$session_code" ] && identity="$identity  $dim#$session_code$reset"

line=""
[ -n "$task" ] && line="$cyan$task$reset | "
line="$line$identity"
[ -n "$model" ] && line="$line │ $dim$model$reset"
billing="${cost:+$dim$cost$reset}${cost:+${payer:+ }}$payer"
[ -n "$credits" ] && billing="${billing:+$billing }${dim}${credits}cr$reset"
[ -n "$billing" ] && line="$line │ $billing"
[ -n "$ctx" ] && line="$line │ $ctx"
[ -n "$bg" ] && line="$line │ $yellow$bg$reset"

echo "$line"
