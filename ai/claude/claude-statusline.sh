#!/bin/bash
# Claude Code status line: show the conversation name in the footer and the
# terminal tab/pane title. Prefers an explicit session name (--name / /rename),
# falling back to the auto-generated ai-title from the transcript, truncated.
input=$(cat)

bold=$'\033[1m'
dim=$'\033[2m'
cyan=$'\033[36m'
green=$'\033[32m'
yellow=$'\033[33m'
red=$'\033[31m'
reset=$'\033[0m'

transcript="" cwd="" name="" model="" effort="" model_id="" pct="" ctx="" cost_usd="" session_id=""
eval "$(jq -r '
  (.context_window // null) as $c
  | (($c.total_input_tokens // 0)) as $used
  | (if $used > 0 then
       (($c.context_window_size // 200000)) as $max
       | (($c.used_percentage // (($used / $max) * 100)) | floor) as $p
       | [($p | tostring), "\($used / 1000 | floor)k/\($max / 1000 | floor)k (\($p)%)"]
     else ["", ""] end) as [$pct, $ctx]
  | "transcript=\((.transcript_path // "") | @sh)\n" +
    "cwd=\((.cwd // "") | @sh)\n" +
    "name=\((.session_name // "") | @sh)\n" +
    "model=\((.model.display_name // "") | @sh)\n" +
    "effort=\((.effort.level // "") | @sh)\n" +
    "model_id=\((.model.id // "") | @sh)\n" +
    "pct=\($pct | @sh)\n" +
    "ctx=\($ctx | @sh)\n" +
    "cost_usd=\((.cost.total_cost_usd // "") | tostring | @sh)\n" +
    "session_id=\((.session_id // "") | @sh)"
' <<< "$input" 2>/dev/null)"
[ -f "$transcript" ] || transcript=""

# Single pass over the transcript for custom/ai title, last user-turn timestamp,
# turn count, write-back turn, and `agent ctx` sources.
custom_title="" ai_title="" age="" turns="" sources=""
if [ -n "$transcript" ]; then
  eval "$(jq -rn '
    def typed: .type=="user" and (.message.content|type)=="string"
      and (.message.content|test("^\\s*<(local-command|task-notification|system-reminder|bash-)")|not);
    def kind: if startswith("issue:") or test("^https://github.com/") then "issue"
      elif startswith("slack:") or test("^https://[^/]+\\.slack\\.com/") then "slack"
      else split(":")[0] end;
    reduce inputs as $r ({custom: null, ai: null, ts: null, turn: 0, wb: null, ctx: null};
      (if $r.type=="custom-title" then .custom = $r.customTitle
       elif $r.type=="ai-title" then .ai = $r.aiTitle
       else . end)
      | (if $r.type=="user" and ($r.message.content|type)=="string" then .ts = $r.timestamp else . end)
      | (if ($r|typed) then
           .turn += 1
           | if .turn == 1 and ($r.message.content|test("^\\s*(<pasted_content[^>]*>\\s*)?# Context\n"))
             then .ctx = $r.message.content else . end
         elif $r.type=="assistant" and any($r.message.content[]?;
             .type=="tool_use" and ((.input.command // "")|test("gh issue (comment|edit|create)")))
         then .wb = .turn
         else . end))
    | (if .ts == null then "" else
         (.ts | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 | localtime | strftime("%b %d %H:%M"))
       end) as $age
    | (.ctx // "" | [splits("\n")] as $lines
       | ($lines | map(capture("^Recipe: \\S*/(?<n>[^/]+)\\.toml ")) | first | .n // "") as $recipe
       | ($lines | map(capture("^\\| (?<uri>.*) \\| raw \\| (?<t>[0-9]+) \\|$"))) as $rows
       | if ($rows|length) == 0 then "" else
           ($rows | group_by(.uri|kind) | map("\(.[0].uri|kind)×\(length)") | join(" ")) as $kinds
           | "\($recipe)\(if $recipe == "" then "" else " " end)[\($kinds), \(($rows | map(.t|tonumber) | add) / 1000 | floor)k]"
         end) as $sources
    | "custom_title=\((.custom // "") | @sh)\n" +
      "ai_title=\((.ai // "") | @sh)\n" +
      "age=\($age | @sh)\n" +
      "turns=\("turn \(.turn) [written back \(.wb // "never")]" | @sh)\n" +
      "sources=\($sources | @sh)"
  ' "$transcript" 2>/dev/null)"
fi
# /rename records a custom-title in the transcript but does not set session_name.
if [ -z "$name" ] && [ -n "$custom_title" ]; then
  name="$custom_title"
fi
if [ -z "$name" ] && [ -n "$ai_title" ]; then
  name="$ai_title"
  [ ${#name} -gt 24 ] && name="${name:0:23}…"
fi

[ -n "$effort" ] && model="${model:+$model }($effort)"
model="claude${model:+ $model}"
case "$model_id" in
  *opus*) model_color=$dim ;;
  *) model_color=$red ;;
esac

# Who is billed: an API key overrides the logged-in account.
if [ -n "$ANTHROPIC_API_KEY" ]; then
  payer="${yellow}api-key$reset"
else
  email=$(jq -r '.oauthAccount.emailAddress // empty' "${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json" 2>/dev/null)
  # The default store is the work account's; any other store is personal.
  if [ -z "$CLAUDE_CONFIG_DIR" ]; then store=temporal; else store=personal; fi
  case "$email" in
    *@temporal.io) login=temporal ;;
    "") login="" ;;
    *) login=personal ;;
  esac
  if [ -n "$login" ] && [ "$login" != "$store" ]; then
    payer="$bold$red$login login in $store store$reset"
  elif [ "$login" = personal ]; then
    payer="$bold${yellow}personal$reset"
  elif [ "$login" = temporal ]; then
    payer="${dim}temporal$reset"
  else
    payer=""
  fi
fi

if [ -n "$ctx" ]; then
  if [ "$pct" -ge 80 ]; then ctx="$red$ctx$reset"
  elif [ "$pct" -ge 50 ]; then ctx="$yellow$ctx$reset"
  else ctx="$green$ctx$reset"
  fi
fi

[ -n "$cost_usd" ] && cost=$(printf '$%.2f' "$cost_usd")

session_code=${session_id:0:8}

# Clickable link to this conversation's agent-sessions view (assumes it has
# been synced into the index already; syncing is a separate concern).
link_open="" link_close=""
if [ -n "$session_id" ]; then
  link_open=$'\033]8;;http://127.0.0.1:7118/session/claude:'"$session_id"$'\033\\'
  link_close=$'\033]8;;\033\\'
fi

# Current wormhole project/task for the session's directory, e.g. "api-go" or
# "api-go:some-branch" when the project is checked out as a task worktree.
task=""
if [ -n "$cwd" ] && command -v wormhole >/dev/null 2>&1; then
  task=$(cd "$cwd" 2>/dev/null && timeout 0.5 wormhole project show -o json 2>/dev/null \
    | jq -r 'if .branch then "\(.name):\(.branch)" else .name end' 2>/dev/null)
fi

{ printf '\033]0;%s\007' "${name:-claude}" > /dev/tty; } 2>/dev/null   # tab/pane title

# wormhole task, then session identity, then run stats — each stat its own
# "│"-separated field so the busiest/most-variable info sits at the end.
if [ -n "$name" ]; then
  identity="$bold$link_open$name$link_close$reset"
  [ -n "$session_code" ] && identity="$identity  $dim#$session_code$reset"
elif [ -n "$session_code" ]; then
  identity="$dim$link_open#$session_code$link_close$reset"
else
  identity=""
fi

line=""
[ -n "$task" ] && line="$cyan$task$reset"
[ -n "$identity" ] && line="${line:+$line | }$identity"
[ -n "$turns" ] && line="${line:+$line │ }$dim$turns$reset"
[ -n "$sources" ] && line="${line:+$line │ }$cyan$sources$reset"

line="${line:+$line │ }$model_color$model$reset"
billing="${cost:+$dim$cost$reset}${cost:+${payer:+ }}$payer"
[ -n "$billing" ] && line="$line │ $billing"
[ -n "$ctx" ] && line="$line │ $ctx"
[ -n "$age" ] && line="$line │ $dim$age$reset"

echo "$line"
