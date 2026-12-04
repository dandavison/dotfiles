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

cwd="" name="" session_id="" model="" mode="" pct="" ctx_text="" cost_usd="" email="" task_count=0 running_subagents=0
eval "$(jq -r '
  (.context_window // null) as $c
  | (if $c == null then ["", ""]
     else
       (($c.total_input_tokens // 0) + ($c.total_output_tokens // 0)) as $used
       | ($c.context_window_size // 0) as $max
       | ($c.used_percentage // (if $max > 0 then ($used / $max * 100) else 0 end)) as $pct
       | if $max > 0 then
           [($pct | floor | tostring), "\($used / 1000 | floor)k/\($max / 1000 | floor)k (\($pct | floor)%)"]
         elif $used > 0 then
           ["0", "\($used / 1000 | floor)k"]
         else ["", ""] end
     end) as [$pct, $ctx_text]
  | "cwd=\((.cwd // .workspace.current_dir // "") | @sh)\n" +
    "name=\((.conversation_title // "") | @sh)\n" +
    "session_id=\((.conversation_id // .session_id // "") | @sh)\n" +
    "model=\((.model.display_name // .model.id // "") | @sh)\n" +
    "mode=\((.cycle_mode // "") | @sh)\n" +
    "pct=\($pct | @sh)\n" +
    "ctx_text=\($ctx_text | @sh)\n" +
    "cost_usd=\((.cost.total_usd // "") | tostring | @sh)\n" +
    "email=\((.email // "") | @sh)\n" +
    "task_count=\((.task_count // 0) | tostring | @sh)\n" +
    "running_subagents=\(([.subagents[]? | select(.status == "running")] | length) | tostring | @sh)"
' <<< "$input" 2>/dev/null)"

if [ -n "$name" ] && [ ${#name} -gt 28 ]; then
  name="${name:0:27}…"
fi

session_code=${session_id:0:8}

# Current wormhole project/task for the session's directory.
task=""
if [ -n "$cwd" ] && command -v wormhole >/dev/null 2>&1; then
  task=$(cd "$cwd" 2>/dev/null && timeout 0.5 wormhole project show -o json 2>/dev/null \
    | jq -r 'if .branch then "\(.name):\(.branch)" else .name end' 2>/dev/null)
fi

[ -n "$mode" ] && model="${model:+$model }[$mode]"
model="agy${model:+ $model}"

ctx=""
if [ -n "$ctx_text" ]; then
  if [ "${pct:-0}" -ge 80 ]; then ctx="$red$ctx_text$reset"
  elif [ "${pct:-0}" -ge 50 ]; then ctx="$yellow$ctx_text$reset"
  else ctx="$green$ctx_text$reset"
  fi
fi

cost=""
if [ -n "$cost_usd" ]; then
  cost=$(printf '$%.2f' "$cost_usd")
fi

payer=""
case "$email" in
  *@temporal.io) payer="${dim}temporal$reset" ;;
  "") payer="" ;;
  *) payer="$bold${yellow}${email%@*}$reset" ;;
esac

# Active background tasks or running subagents, if any.
bg=""
[ "${running_subagents:-0}" -gt 0 ] && bg="${bg:+$bg }${running_subagents}ag"
[ "${task_count:-0}" -gt 0 ] && bg="${bg:+$bg }${task_count}bg"

identity=""
[ -n "$name" ] && identity="$bold$name$reset"
[ -n "$session_code" ] && identity="${identity:+$identity  }$dim#$session_code$reset"

line=""
[ -n "$task" ] && line="$cyan$task$reset"
[ -n "$identity" ] && line="${line:+$line | }$identity"
line="${line:+$line │ }$dim$model$reset"
billing="${cost:+$dim$cost$reset}${cost:+${payer:+ }}$payer"
[ -n "$billing" ] && line="$line │ $billing"
[ -n "$ctx" ] && line="$line │ $ctx"
[ -n "$bg" ] && line="$line │ $yellow$bg$reset"

echo "$line"
