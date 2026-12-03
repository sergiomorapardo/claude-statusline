#!/usr/bin/env bash
# Pruebas de humo: sintaxis, renders con payloads de ejemplo e instalación en una carpeta temporal.
# Corre los scripts con el mismo bash que corre este archivo, así en CI se prueba también /bin/bash 3.2 de macOS.
#
#   bash tests/run.sh
set -uo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh_bin=${BASH:-bash}
passed=0; failed=0

pass() { passed=$((passed + 1)); printf '  ok    %s\n' "$1"; }
fail() { failed=$((failed + 1)); printf '  FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '        %s\n' "$2"; }
strip() { sed $'s/\033\\[[0-9;]*m//g'; }

# render <payload> [VAR=valor ...]: dibuja la statusline sin la configuración del usuario, sin color
render() {
  local payload=$1; shift
  printf '%s' "$payload" | env CLAUDE_STATUSLINE_CONFIG=/dev/null CLAUDE_CONFIG_DIR="$work/claude" COLUMNS=140 "$@" \
    "$sh_bin" "$root/statusline.sh" | strip
}
contains() {
  local name=$1 out=$2 want=$3
  case "$out" in *"$want"*) pass "$name" ;; *) fail "$name" "expected \"$want\" in: $(printf '%s' "$out" | tr '\n' ' ')" ;; esac
}
absent() {
  local name=$1 out=$2 bad=$3
  case "$out" in *"$bad"*) fail "$name" "unexpected \"$bad\" in: $(printf '%s' "$out" | tr '\n' ' ')" ;; *) pass "$name" ;; esac
}

echo "bash $BASH_VERSION"

echo "Syntax"
for f in statusline.sh install.sh tests/run.sh; do
  if "$sh_bin" -n "$root/$f" 2>"$work/err"; then pass "$f"; else fail "$f" "$(cat "$work/err")"; fi
done

echo "Render"
now=$(date +%s)
payload='{"session_id":"s1","model":{"display_name":"Opus 5.5"},"workspace":{"current_dir":"/demo/my-project"},"effort":{"level":"high"},"cost":{"total_cost_usd":3.72,"total_duration_ms":4980000,"total_lines_added":248,"total_lines_removed":61},"context_window":{"used_percentage":35},"prompt_cache":{"hit_ratio":0.91,"warm":true},"rate_limits":{"five_hour":{"used_percentage":43,"resets_at":'$((now + 8040))'},"seven_day":{"used_percentage":67,"resets_at":'$((now + 280000))'}}}'
out=$(render "$payload")
for want in my-project "Opus 5.5" High "Context" "35%" "Today" "Week" "Time 1h 23m" "+248" "Cost \$3.72" "Cache 91%"; do
  contains "p10k shows $want" "$out" "$want"
done
out=$(render "$payload" CLAUDE_STATUSLINE_PRESET=classic)
contains "classic shows the model" "$out" "Opus 5.5"
absent "classic hides cost" "$out" "Cost"
out=$(render "$payload" CLAUDE_STATUSLINE_ICONS=none CLAUDE_STATUSLINE_LAYOUT=compact)
contains "no icons, compact" "$out" "Context"
out=$(render '{}')
[ -n "$out" ] && pass "empty payload renders" || fail "empty payload renders"

# el archivo de configuración nunca se ejecuta
printf 'preset=$(touch %s)\nstyle=`touch %s`\n' "$work/pwned" "$work/pwned" > "$work/evil.conf"
printf '%s' "$payload" | CLAUDE_STATUSLINE_CONFIG="$work/evil.conf" "$sh_bin" "$root/statusline.sh" >/dev/null 2>&1
[ -e "$work/pwned" ] && fail "statusline.conf is never executed" || pass "statusline.conf is never executed"

echo "Tasks"
tasks="$work/claude/tasks/s1"
mkdir -p "$tasks"
out=$(render "$payload")
absent "no task files, no pill" "$out" "Tasks"
printf '{"id":"1","status": "completed"}' > "$tasks/1.json"
printf '{"id":"2","status": "in_progress"}' > "$tasks/2.json"
printf '{\n  "id": "3",\n  "status": "pending",\n  "metadata": {\n    "status": "completed"\n  }\n}' > "$tasks/3.json"
: > "$tasks/.lock"
out=$(render "$payload")
contains "counts left, done and in progress" "$out" "Tasks 2 left · 1/3 ▶1"
for f in 2 3; do printf '{"id":"%s","status":"completed"}' "$f" > "$tasks/$f.json"; done
out=$(render "$payload")
contains "all done" "$out" "Tasks 3/3 ✔"
out=$(render "$payload" CLAUDE_STATUSLINE_SEGMENTS=project,model,time)
absent "hidden when the segment is off" "$out" "Tasks"
mkdir -p "$work/claude/tasks/shared"
printf '{"id":"1","status":"pending"}' > "$work/claude/tasks/shared/1.json"
out=$(render "$payload" CLAUDE_CODE_TASK_LIST_ID=shared)
contains "follows CLAUDE_CODE_TASK_LIST_ID" "$out" "Tasks 1 left · 0/1"
mkdir -p "$work/claude/todos"
printf '[{"content":"a","status":"completed"},{"content":"b","status":"pending"}]' > "$work/claude/todos/s2-agent-s2.json"
out=$(render "${payload/\"s1\"/\"s2\"}")
contains "reads TodoWrite lists" "$out" "Tasks 1 left · 1/2"

echo "Context"
# 361K tokens en un modelo de 1M: con la ventana de 400K por defecto compacta en ~367K
proj="$work/proj"; mkdir -p "$proj/.claude"
ctx='{"version":"2.1.334","model":{"id":"claude-opus-5-5[1m]","display_name":"Opus 5.5"},"workspace":{"current_dir":"'$proj'","project_dir":"'$proj'"},"context_window":{"total_input_tokens":361000,"context_window_size":1000000,"used_percentage":36}}'
out=$(render "$ctx")
contains "counts up to the default 400K window" "$out" "98% "; contains "counts up to the default 400K window (point)" "$out" " 361k/367k"
out=$(render "${ctx/2.1.334/2.1.300}")
contains "before 2.1.334 the window is the whole model" "$out" "37% "; contains "before 2.1.334 the window is the whole model (point)" "$out" " 361k/967k"
out=$(render "$ctx" CLAUDE_CODE_AUTO_COMPACT_WINDOW=1M)
contains "reads CLAUDE_CODE_AUTO_COMPACT_WINDOW" "$out" "37% "; contains "reads CLAUDE_CODE_AUTO_COMPACT_WINDOW (point)" "$out" " 361k/967k"
out=$(render "$ctx" CLAUDE_CODE_AUTO_COMPACT_WINDOW=nope)
contains "ignores an invalid window" "$out" "98% "; contains "ignores an invalid window (point)" "$out" " 361k/367k"
printf '{\n  "autoCompactWindow": 500000,\n  "modelSettings": {\n    "claude-opus-5-5": {\n      "autoCompactWindow": 1000000\n    }\n  }\n}\n' > "$work/claude/settings.json"
out=$(render "$ctx")
contains "reads the window /autocompact saves for the model" "$out" "37% "; contains "reads the window /autocompact saves for the model (point)" "$out" " 361k/967k"
out=$(render "${ctx/claude-opus-5-5/claude-sonnet-5-5}")
contains "falls back to autoCompactWindow" "$out" "77% "; contains "falls back to autoCompactWindow (point)" "$out" " 361k/467k"
printf '{"autoCompactWindow":"300k"}' > "$proj/.claude/settings.local.json"
out=$(render "${ctx/claude-opus-5-5/claude-sonnet-5-5}")
contains "project settings beat user settings" "$out" "135% "; contains "project settings beat user settings (point)" "$out" " 361k/267k"
rm -f "$work/claude/settings.json" "$proj/.claude/settings.local.json"
out=$(render '{"model":{"id":"claude-sonnet-4-6"},"context_window":{"total_input_tokens":100000,"context_window_size":200000}}')
contains "200K models compact at ~167K" "$out" "60% "; contains "200K models compact at ~167K (point)" "$out" " 100k/167k"
out=$(render "$ctx" CLAUDE_STATUSLINE_CONTEXT=window)
contains "window mode keeps used_percentage" "$out" "36%"
absent "window mode hides the compaction point" "$out" "367k"
out=$(render "$ctx" CLAUDE_STATUSLINE_ICONS=none)
contains "same text without a Nerd Font" "$out" "98% "; contains "same text without a Nerd Font (point)" "$out" " 361k/367k"
out=$(render "$payload")
absent "no window size, no compaction point" "$out" "k/"

echo "Install"
# install <carpeta> [flags]: instala desde este checkout, sin preguntas
install() {
  local dir=$1; shift
  CLAUDE_CONFIG_DIR="$dir" "$sh_bin" "$root/install.sh" --no-wizard "$@" </dev/null >"$work/install.log" 2>&1
}
setting() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2], {}, {"d": d}))' "$@" 2>/dev/null; }

dir="$work/i1"; mkdir -p "$dir"; printf '{"theme":"dark","env":{"FOO":"1"}}' > "$dir/settings.json"
if install "$dir"; then pass "installs into an existing settings.json"; else fail "installs into an existing settings.json" "$(cat "$work/install.log")"; fi
[ "$(setting "$dir/settings.json" 'd["statusLine"]["command"]')" = "bash $dir/statusline.sh" ] && pass "registers the command" || fail "registers the command"
[ "$(setting "$dir/settings.json" 'd["env"]["CLAUDE_CODE_ENABLE_TODO_TOOLS"]')" = 1 ] && pass "turns on the task tools" || fail "turns on the task tools"
[ "$(setting "$dir/settings.json" 'd["env"]["FOO"] + d["theme"]')" = 1dark ] && pass "keeps other settings" || fail "keeps other settings"

dir="$work/i2"; mkdir -p "$dir"; printf '{"env":{"CLAUDE_CODE_ENABLE_TODO_TOOLS":"0"}}' > "$dir/settings.json"
install "$dir"
[ "$(setting "$dir/settings.json" 'd["env"]["CLAUDE_CODE_ENABLE_TODO_TOOLS"]')" = 0 ] && pass "keeps a value the user set" || fail "keeps a value the user set"

dir="$work/i3"; mkdir -p "$dir"
install "$dir" --no-task-tools
[ "$(setting "$dir/settings.json" '"env" in d')" = False ] && pass "--no-task-tools leaves env alone" || fail "--no-task-tools leaves env alone"

dir="$work/i6"; mkdir -p "$dir"
install "$dir" --context window
grep -qx 'context=window' "$dir/statusline.conf" && pass "--context is saved to statusline.conf" || fail "--context is saved to statusline.conf" "$(cat "$work/install.log")"
install "$dir" --context nope; rc=$?
[ "$rc" -eq 1 ] && pass "rejects an invalid --context" || fail "rejects an invalid --context" "exit $rc"

dir="$work/i4"; mkdir -p "$dir"; printf '{"statusLine":{"type":"command","command":"other.sh"}}' > "$dir/settings.json"
install "$dir"; rc=$?
[ "$rc" -eq 2 ] && [ "$(setting "$dir/settings.json" 'd["statusLine"]["command"]')" = other.sh ] \
  && pass "does not replace another statusline without --force" || fail "does not replace another statusline without --force" "exit $rc"

# sin jq, el instalador usa python3: PATH con todo menos jq
nojq="$work/nojq"; mkdir -p "$nojq"
IFS=: read -r -a path_dirs <<< "$PATH"
for d in "${path_dirs[@]}"; do
  for f in "$d"/*; do
    name=${f##*/}
    [ "$name" = jq ] || [ -e "$nojq/$name" ] || { [ -x "$f" ] && ln -s "$f" "$nojq/$name"; }
  done
done 2>/dev/null
PATH="$nojq" command -v jq >/dev/null && fail "jq is hidden from PATH" || pass "jq is hidden from PATH"
dir="$work/i5"; mkdir -p "$dir"; printf '{"env":{"FOO":"1"}}' > "$dir/settings.json"
if PATH="$nojq" install "$dir" && [ "$(setting "$dir/settings.json" 'd["env"]["CLAUDE_CODE_ENABLE_TODO_TOOLS"] + d["env"]["FOO"]')" = 11 ]; then
  pass "works with python3 when jq is missing"
else
  fail "works with python3 when jq is missing" "$(cat "$work/install.log")"
fi

# asistente en una pseudo-terminal: responde cada pregunta en orden y oculta el último segmento (cache)
wizard() {
  local dir=$1; shift
  python3 - "$sh_bin" "$root/install.sh" "$dir" "$@" <<'PY' >"$work/wizard.log" 2>&1
import os, pty, select, sys, time
sh, script, cfg, answers = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
pid, fd = pty.fork()
if pid == 0:
    os.environ["CLAUDE_CONFIG_DIR"] = cfg
    os.execvp(sh, [sh, script, "--configure"])
out, sent, deadline = b"", 0, time.time() + 30
while time.time() < deadline:
    if select.select([fd], [], [], 0.5)[0]:
        try:
            chunk = os.read(fd, 65536)
        except OSError:
            break
        if not chunk:
            break
        out += chunk
    # una respuesta por cada pregunta nueva que aparece
    prompts = out.count(b"Choice [") + out.count(b"Numbers to show")
    while sent < prompts and sent < len(answers):
        os.write(fd, answers[sent].encode() + b"\n"); sent += 1
    if prompts > len(answers):
        break
sys.stdout.write(out.decode("utf-8", "replace"))
try:
    os.kill(pid, 9)
except OSError:
    pass
_, status = os.waitpid(pid, 0)
sys.exit(0 if os.WIFEXITED(status) and os.WEXITSTATUS(status) == 0 else 1)
PY
}
dir="$work/i7"; mkdir -p "$dir"
# iconos, preset, personalizar, puntas, diseño, barras, colores, relleno, contexto, segmentos y guardar
if wizard "$dir" y 1 y 1 1 1 1 1 1 14 y && grep -qx 'segments=project,rename,branch,pr,model,effort,context,today,week,time,tasks,lines,cost' "$dir/statusline.conf"; then
  pass "the wizard can toggle the last segment"
else
  fail "the wizard can toggle the last segment" "$(tail -c 400 "$work/wizard.log" | strip | tr '\n' ' ')"
fi

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
