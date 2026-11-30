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

cwd=$(echo "$input" | jq -r '.cwd // .workspace.current_dir // empty')

name=$(echo "$input" | jq -r '.conversation_title // empty')
if [ -n "$name" ] && [ ${#name} -gt 28 ]; then
  name="${name:0:27}…"
fi
[ -z "$name" ] && name="agy"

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

identity="$bold$name$reset"
[ -n "$session_code" ] && identity="$identity  $dim#$session_code$reset"

line=""
[ -n "$task" ] && line="$cyan$task$reset | "
line="$line$identity"
[ -n "$model" ] && line="$line │ $dim$model$reset"
billing="${cost:+$dim$cost$reset}${cost:+${payer:+ }}$payer"
[ -n "$billing" ] && line="$line │ $billing"
[ -n "$ctx" ] && line="$line │ $ctx"
[ -n "$bg" ] && line="$line │ $yellow$bg$reset"

echo "$line"
