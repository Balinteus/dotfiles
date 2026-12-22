#!/bin/sh
# Claude Code status line: model | dir | branch | ctx used/total (pct%) | 5h/7d usage | remote control
input=$(cat)

eval "$(echo "$input" | jq -r '
  def fmt: if . >= 1000000 then ((. / 100000 | round) / 10 | tostring) + "m"
           elif . >= 1000 then ((. / 100 | round) / 10 | tostring) + "k"
           else (round | tostring) end;
  def pct: if . == null then "" else (round | tostring) end;
  (.context_window // {}) as $c
  | ($c.context_window_size // null) as $size
  | ($c.current_usage // null) as $u
  | (if $u then (($u.input_tokens // 0) + ($u.cache_creation_input_tokens // 0) + ($u.cache_read_input_tokens // 0))
     elif ($c.used_percentage != null and $size != null) then ($c.used_percentage * $size / 100)
     else null end) as $used
  | (if $c.used_percentage != null then $c.used_percentage
     elif ($used != null and $size != null and $size > 0) then ($used * 100 / $size)
     else null end) as $p
  | "sid=\(.session_id // "" | @sh)",
    "model=\(.model.display_name // "?" | @sh)",
    "dir=\(.workspace.current_dir // .cwd // "" | @sh)",
    "ctx_used=\(if $used != null then ($used | fmt) else "" end | @sh)",
    "ctx_total=\(if $size != null then ($size | fmt) else "" end | @sh)",
    "ctx_pct=\($p | pct | @sh)",
    "five=\(.rate_limits.five_hour.used_percentage | pct | @sh)",
    "week=\(.rate_limits.seven_day.used_percentage | pct | @sh)",
    "cost=\(.cost.total_cost_usd // "" | tostring | @sh)"
')"

sep=$(printf ' \033[2m|\033[0m ')
# palette (256-color)
C_DIR='\033[1;38;5;45m'     # bold turquoise
C_MODEL='\033[1;38;5;183m'  # bold lavender
C_BRANCH='\033[38;5;151m'   # mint
C_OK='\033[38;5;114m'       # soft green
C_WARN='\033[38;5;215m'     # amber
C_CRIT='\033[38;5;204m'     # rose
C_RC='\033[1;38;5;114m'     # bold soft green (remote control)
C_USAGE='\033[38;5;220m'    # yellow (5h / 7d plan usage)
L_CTX='\033[1;38;5;231m'    # bold bright white  (ctx label)
L_USAGE='\033[1;38;5;220m'  # bold yellow        (5h / 7d labels)
R='\033[0m'

out=$(printf "${C_MODEL}%s${R}%s${C_DIR}%s${R}" "$model" "$sep" "$(basename "$dir")")

branch=$(git -C "$dir" --no-optional-locks symbolic-ref --short -q HEAD 2>/dev/null \
  || git -C "$dir" --no-optional-locks rev-parse --short HEAD 2>/dev/null)
[ -n "$branch" ] && out="$out$sep$(printf "${C_BRANCH}%s${R}" "$branch")"

# color for a percentage: green < 50, amber < 80, rose otherwise
pct_color() {
  if [ -n "$FIXED_COLOR" ]; then printf "$FIXED_COLOR"
  elif [ "$1" -lt 50 ]; then printf "$C_OK"
  elif [ "$1" -lt 80 ]; then printf "$C_WARN"
  else printf "$C_CRIT"; fi
}

# bar PCT WIDTH -> colored filled part + dim empty part
bar() {
  p=$1; w=$2
  [ "$p" -gt 100 ] && p=100
  filled=$(( (p * w + 50) / 100 ))
  [ "$p" -gt 0 ] && [ "$filled" -eq 0 ] && filled=1
  b="$(pct_color "$p")"; i=0
  while [ $i -lt "$filled" ]; do b="$b▰"; i=$((i+1)); done
  b="$b\033[0m\033[2m"
  while [ $i -lt "$w" ]; do b="$b▱"; i=$((i+1)); done
  printf '%b\033[0m' "$b"
}

# gauge LABEL PCT WIDTH [EXTRA] -> "label ▰▰▱▱ 42% extra"
gauge() {
  printf "${LABEL_STYLE:-\033[1m}%s${R} %s %b%s%%\033[0m" "$1" "$(bar "$2" "$3")" "$(pct_color "$2")" "$2"
  [ -n "$4" ] && printf ' \033[2m%s\033[0m' "$4"
}

if [ -n "$ctx_pct" ]; then
  extra=''
  [ -n "$ctx_used" ] && [ -n "$ctx_total" ] && extra="$ctx_used/$ctx_total"
  LABEL_STYLE=$L_CTX
  out="$out$sep$(gauge ctx "$ctx_pct" 10 "$extra")"
fi

FIXED_COLOR=$C_USAGE
LABEL_STYLE=$L_USAGE
u=''
[ -n "$five" ] && u="$(gauge 5h "$five" 5)"
[ -n "$week" ] && u="$u${u:+ $(printf '\033[2m·\033[0m') }$(gauge 7d "$week" 5)"
if [ -n "$cost" ]; then
  c=$(printf "${C_USAGE}\$%.2f${R}" "$cost")
  u="$u${u:+ $(printf '\033[2m·\033[0m') }$c"
fi
[ -n "$u" ] && out="$out$sep$u"

# remote control: Claude Code records bridgeSessionId in the session's state file while RC is on
# WARNING: this relies on undocumented Claude Code internals, not on the statusline JSON (which has
# no RC field). The sessions/<pid>.json layout or the bridgeSessionId key may change or vanish in
# any update, which would silently hide (or wrongly show) the indicator.
if [ -n "$sid" ]; then
  sess=$(grep -lF "\"sessionId\":\"$sid\"" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/sessions/*.json 2>/dev/null | head -n1)
  if [ -n "$sess" ] && [ -n "$(jq -r '.bridgeSessionId // empty' "$sess" 2>/dev/null)" ]; then
    out="$out$sep$(printf "${C_RC}⇄ rc${R}")"
  fi
fi

printf '%s' "$out"
