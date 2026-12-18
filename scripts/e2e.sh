#!/bin/zsh
# End-to-end test: runs the real app on a throwaway folder and port, drives it over MCP like an agent,
# pushes state over HTTP, checks what every card shows, then saves snapshots of the UI.
# Usage: scripts/e2e.sh [snapshot-folder]   Needs: curl, jq, python3.
set -eu
repo=${0:A:h:h}
shots=${1:-$repo/.build/e2e-snapshots}
home=$(mktemp -d -t ekiben-e2e)
port=$((20000 + RANDOM % 20000))
fake=$((port + 1))
base=http://127.0.0.1:$port
pids=()
cleanup() { for p in $pids; do kill $p 2>/dev/null || true; done; rm -rf "$home"; }
trap cleanup EXIT
fail() { print -u2 "✘ $*"; exit 1; }
ok() { print "✔ $*"; }

swift build --package-path "$repo" --product Ekiben >/dev/null
swift build --package-path "$repo" --product ekiben-cli >/dev/null
cli=$(swift build --package-path "$repo" --show-bin-path)/ekiben-cli
app=$(swift build --package-path "$repo" --show-bin-path)/Ekiben

# A fake OpenAI-compatible model server.
mkdir -p "$home/fake/v1"
print '{"data":[{"id":"test-model"}]}' > "$home/fake/v1/models"
python3 -m http.server $fake --bind 127.0.0.1 --directory "$home/fake" >/dev/null 2>&1 &
pids+=($!)

# Agents may read the inbox only when the user shares it.
mkdir -p "$home/data" && print '{"inboxForAgents":true,"checkForUpdates":false}' > "$home/data/settings.json"
"$app" --no-menu-bar --home "$home/data" --port $port >"$home/app.log" 2>&1 &
pids+=($!)
for i in {1..50}; do curl -sf $base/health >/dev/null && break; sleep 0.2; done
curl -sf $base/health >/dev/null || fail "app didn't start: $(tail -5 $home/app.log)"
token=$(<"$home/data/token")
ok "app is up on :$port"
curl -sf $base/guide.md > "$home/public-guide.md"
cmp "$home/data/guide.md" "$home/public-guide.md" || fail "local and HTTP guides differ"
ok "public guide matches the local guide without authentication"

# MCP over streamable HTTP: replies come as JSON or as server-sent events.
session=""
rpc() {
  local body=$1
  local headers=(-H "Authorization: Bearer $token" -H "Content-Type: application/json" -H "Accept: application/json, text/event-stream")
  [[ -n $session ]] && headers+=(-H "Mcp-Session-Id: $session")
  curl -s -D "$home/headers" "${headers[@]}" --data "$body" $base/mcp | sed -n 's/^data: //; /^{/p' | tail -1
}
call() { rpc "{\"jsonrpc\":\"2.0\",\"id\":$RANDOM,\"method\":\"tools/call\",\"params\":{\"name\":\"$1\",\"arguments\":$2}}"; }
text() { jq -r '.result.content[0].text'; }
is_error() { jq -r '.result.isError // false'; }

[[ $(curl -s -o /dev/null -w '%{http_code}' -X POST $base/mcp --data '{}') == 401 ]] || fail "MCP without a token must be refused"
ok "MCP refuses calls without the token"

init=$(rpc '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"e2e","version":"1"}}}')
session=$(grep -i '^mcp-session-id:' "$home/headers" | tr -d '\r' | awk '{print $2}')
[[ -n $session ]] || fail "no MCP session: $init"
rpc '{"jsonrpc":"2.0","method":"notifications/initialized"}' >/dev/null
tools=$(rpc '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | jq -r '[.result.tools[].name] | join(",")')
[[ $tools == report,list_inbox,guide,list_presets,add_from_preset,list_widgets,get_widget,add_widget,update_widget,remove_widget,validate_output,set_state,run_action ]] \
  || fail "tools: $tools"
ok "MCP session with 13 tools"

[[ $(call add_from_preset '{"preset":"system","params":{"metric":"cpu"}}' | is_error) == false ]] || fail "add system preset"
[[ $(call add_from_preset '{"preset":"system"}' | is_error) == false ]] || fail "add system overview"
[[ $(call add_from_preset "{\"preset\":\"model-server\",\"params\":{\"title\":\"Model\",\"url\":\"http://127.0.0.1:$fake\"}}" | is_error) == false ]] \
  || fail "add model-server preset"
[[ $(call add_widget '{"widget":{"id":"job","title":"Job","group":"Work","source":{"type":"push"}}}' | is_error) == false ]] || fail "add push widget"
print '#!/bin/sh\necho "{\\"v\\":1,\\"value\\":42}"' > "$home/script.sh"; chmod +x "$home/script.sh"
[[ $(call add_widget "{\"widget\":{\"id\":\"script\",\"title\":\"Script\",\"source\":{\"type\":\"command\",\"command\":[\"$home/script.sh\"]}}}" | is_error) == false ]] \
  || fail "add command widget"
bad=$(call add_widget '{"widget":{"id":"Bad","title":"","source":{"type":"http","url":"https://example.com"}}}')
[[ $(print -r -- $bad | is_error) == true && $(print -r -- $bad | text) == *"source.url"* ]] || fail "invalid widget accepted: $bad"
# Only system cards are readable by agents by default; the user shares the others.
[[ $(call get_widget '{"id":"model"}' | text) == *"not shared with agents"* ]] || fail "model card must be private by default"
for i in {1..30}; do health=$(call get_widget '{"id":"script"}' | text); [[ $health == *"Health: waiting for approval"* ]] && break; sleep 0.3; done
[[ $health == *"Health: waiting for approval"*"Next: Waiting for the user's approval"* ]] || fail "health must show on a private card: $health"
model=$(call get_widget '{"id":"model"}' | text | sed '/^$/,$d' | jq -c '.agents=true')
[[ $(call update_widget "{\"widget\":$model}" | text) == *"set by the user"* ]] || fail "agents must not share cards themselves"
# The user shares them, as the editor's switch does: in the widget files.
for w in model job script; do
  jq '.agents=true' "$home/data/widgets/$w.json" > "$home/w.json" && mv "$home/w.json" "$home/data/widgets/$w.json"
done
ok "presets and widgets added; invalid ones refused; card data private until the user shares it"

[[ $(call set_state '{"id":"job","output":{"v":1,"state":"Running tests","progress":0.25}}' | is_error) == false ]] || fail "set_state"
reply=$(curl -s -H "Authorization: Bearer $token" --data '{"v":1,"status":"busy","state":"Running tests","progress":0.75,"progressLabel":"9 / 12","spark":[3,5,4,7,6,9],"rows":[{"label":"Failures","value":0,"status":"ok"},{"label":"Elapsed","value":"4 min"}]}' $base/state/job)
[[ $reply == "job updated" ]] || fail "POST /state: $reply"
[[ $(curl -s -o /dev/null -w '%{http_code}' --data '{"v":1}' $base/state/job) == 401 ]] || fail "POST /state without a token must be refused"
long=$(printf 'x%.0s' {1..50})
[[ $(call set_state "{\"id\":\"job\",\"output\":{\"v\":1,\"progress\":0.75,\"rows\":[{\"label\":\"$long\",\"value\":1}]}}" | text) == *"Shortened 1 row label to 40 characters"* ]] \
  || fail "an over-long label must be shortened, not refused"
curl -s -H "Authorization: Bearer $token" --data '{"v":1,"status":"busy","state":"Running tests","progress":0.75,"progressLabel":"9 / 12","spark":[3,5,4,7,6,9],"rows":[{"label":"Failures","value":0,"status":"ok"},{"label":"Elapsed","value":"4 min"}]}' $base/state/job >/dev/null
ok "state pushed over MCP and HTTP; over-long text is shortened with a warning"

[[ $(curl -s -o /dev/null -w '%{http_code}' --data '{"title":"Unauthorized"}' $base/inbox) == 401 ]] || fail "Inbox without a token must be refused"
receipt=$(call report '{"title":"Build complete","severity":"success","source":"e2e","dedupKey":"build-1"}' | text)
[[ $(print -r -- "$receipt" | jq -r .created) == true ]] || fail "MCP report: $receipt"
item_id=$(print -r -- "$receipt" | jq -r .item.id)
repeat_receipt=$(curl -sf -H "Authorization: Bearer $token" -H 'Content-Type: application/json' --data '{"title":"Build complete","source":"e2e","dedupKey":"build-1"}' $base/inbox)
[[ $(print -r -- "$repeat_receipt" | jq -r .created) == false && $(print -r -- "$repeat_receipt" | jq -r .item.id) == $item_id ]] || fail "HTTP dedup must share MCP store"
cli_receipt=$(print -r -- '{"title":"Script complete","source":"cli","dedupKey":"script-1"}' | env EKIBEN_HOME="$home/data" EKIBEN_PORT=$port "$cli" report --json -)
[[ $(print -r -- "$cli_receipt" | jq -r .created) == true ]] || fail "CLI report: $cli_receipt"
[[ $(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $token" --data '{"title":"Invalid","link":"file:///tmp/test"}' $base/inbox) == 400 ]] || fail "Invalid inbox link must fail"
[[ $(call list_inbox '{}' | text | jq '.items | length') == 2 ]] || fail "Inbox should contain exactly two reports"
ok "inbox reports share MCP, authenticated HTTP and CLI storage; retries deduplicate"
python3 "$repo/scripts/check-bridge.py" --helper "$cli" --ekiben-home "$home/data" --port $port
ok "stdio bridge initializes, lists tools, reports and exits on stdin EOF"
# A piped client writes everything and closes stdin at once: every reply must still come out.
piped=$(printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"pipe","version":"1"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_widget","arguments":{"id":"script"}}}' \
  | "$cli" mcp --home="$home/data" --port=$port)
[[ $(print -r -- "$piped" | jq -rs 'map(.id) | sort | tostring') == '[1,2]' ]] || fail "piped bridge replies: $piped"
print -r -- "$piped" | jq -r 'select(.id==2) | .result.content[0].text' | grep -q '^Health: ' || fail "piped get_widget has no health: $piped"
ok "stdio bridge answers piped requests before exiting at stdin EOF"


for i in {1..30}; do
  list=$(call list_widgets '{}' | text)
  [[ $list == *'cpu (CPU): system'*'"unit":"%"'* && $list == *'"state":"Ready"'* && $list == *'"progress":0.75'* ]] && break
  sleep 0.3
done
[[ $list == *'cpu (CPU): system'*'"unit":"%"'* ]] || fail "cpu card: $list"
[[ $list == *'"title":"test-model"'* && $list == *'"state":"Ready"'* ]] || fail "model card: $list"
[[ $list == *'"progress":0.75'* ]] || fail "job card: $list"
[[ $list == *'system (System): system'*'"gauges":[{"label":"CPU"'* ]] || fail "overview card: $list"
[[ $list == *"script (Script): command — health: waiting for approval — waits for the user to approve"* ]] || fail "script must wait for approval: $list"
ok "cards show system, model server, pushed state, and the script waits for approval"

[[ $(call run_action '{"id":"job","action":"nope"}' | is_error) == true ]] || fail "unknown action must fail"
[[ $(call remove_widget '{"id":"script"}' | is_error) == false ]] || fail "remove"
ok "actions are checked; widgets can be removed"

# Two cards that need the user, so the snapshots show the status colour, word and edge.
[[ $(call add_widget "{\"widget\":{\"id\":\"backup\",\"title\":\"Backup\",\"group\":\"Work\",\"source\":{\"type\":\"command\",\"command\":[\"$home/script.sh\"]}}}" | is_error) == false ]] \
  || fail "add backup widget"
[[ $(call add_widget '{"widget":{"id":"disk","title":"Disk","source":{"type":"push"}}}' | is_error) == false ]] || fail "add disk widget"
[[ $(call set_state '{"id":"disk","output":{"v":1,"status":"warn","state":"Almost full","value":"91","unit":"%"}}' | is_error) == false ]] \
  || fail "set disk state"
# Two single values, so the snapshots show half cells side by side: one with a state line, one without.
[[ $(call add_widget '{"widget":{"id":"stock","title":"Stock","icon":"chart.line.uptrend.xyaxis","source":{"type":"push"}}}' | is_error) == false ]] || fail "add stock widget"
[[ $(call add_widget '{"widget":{"id":"subs","title":"Subscribers","icon":"play.rectangle","accent":"pink","source":{"type":"push"}}}' | is_error) == false ]] \
  || fail "add subscribers widget"
[[ $(call set_state '{"id":"stock","output":{"v":1,"state":"Open","value":"231.40","unit":"USD"}}' | is_error) == false ]] || fail "set stock state"
[[ $(call set_state '{"id":"subs","output":{"v":1,"value":"12.4k","spark":[10.9,11.2,11.5,11.9,12.1,12.4]}}' | is_error) == false ]] \
  || fail "set subscribers state"
# A long state beside a pushed age in a half cell: the state keeps its room, the age shortens.
[[ $(call add_widget '{"widget":{"id":"services","title":"Services","icon":"server.rack","source":{"type":"push"}}}' | is_error) == false ]] \
  || fail "add services widget"
[[ $(call set_state '{"id":"services","output":{"v":1,"status":"ok","state":"All services up","value":"3","unit":"of 3"}}' | is_error) == false ]] \
  || fail "set services state"
# A Small list and a Wide card with rows, so the snapshots show both sizes (the Wide one splits on the Widgets page).
[[ $(call add_widget '{"widget":{"id":"todos","title":"To-Dos","icon":"checklist","accent":"gray","size":"small","source":{"type":"push"}}}' | is_error) == false ]] \
  || fail "add small widget"
[[ $(call set_state '{"id":"todos","output":{"v":1,"value":"83","unit":"pending","rows":[{"label":"Failed pipelines","value":"34"},{"label":"Mentions","value":"24"},{"label":"Can'\''t merge","value":"14"},{"label":"Addressed to you","value":"4"}]}}' | is_error) == false ]] \
  || fail "set small state"
# A Small card with no value of its own: its first tile becomes its main value (25 %), never a bare word.
[[ $(call add_widget '{"widget":{"id":"quota","title":"Quota","icon":"chart.bar","accent":"blue","size":"small","source":{"type":"push"}}}' | is_error) == false ]] \
  || fail "add small widget without a value"
[[ $(call set_state '{"id":"quota","output":{"v":1,"status":"warn","tiles":[{"label":"7 days","value":"25 %"}],"rows":[{"label":"Captured","value":"10 min ago","status":"warn"}]}}' | is_error) == false ]] \
  || fail "set small state without a value"
[[ $(call add_widget '{"widget":{"id":"usage","title":"AI usage","icon":"gauge.with.dots.needle.67percent","accent":"purple","size":"wide","source":{"type":"push"}}}' | is_error) == false ]] \
  || fail "add wide widget"
[[ $(call set_state '{"id":"usage","output":{"v":1,"status":"ok","state":"Peak 73%","gauges":[{"label":"Claude","value":0.73},{"label":"Codex","value":0.19}],"rows":[{"label":"Claude session","value":"73% · resets in 2h 54m"},{"label":"Codex session","value":"19% · resets in 2h 04m"}]}}' | is_error) == false ]] \
  || fail "set wide state"
[[ $(jq -r .size "$home/data/widgets/todos.json") == small && $(jq -r .size "$home/data/widgets/usage.json") == wide ]] || fail "size not stored"
bad=$(call add_widget '{"widget":{"id":"big","title":"Big","size":"big","source":{"type":"push"}}}')
[[ $(print -r -- "$bad" | is_error) == true && $(print -r -- "$bad" | text) == *'size must be one of auto, small, wide'* ]] || fail "wrong size accepted: $bad"
ok "cards that need the user, a Small card and a Wide card are in place for the snapshots"

kill ${pids[-1]}; pids[-1]=()
# Wait until the terminated app has released its listener before checking the stopped-app path.
for i in {1..30}; do curl -sf $base/health >/dev/null || break; sleep 0.1; done
if print -r -- '{"title":"Stopped"}' | env EKIBEN_HOME="$home/data" EKIBEN_PORT=$port "$cli" report --json - >"$home/stopped.log" 2>&1; then
  fail "CLI must fail when the app is stopped"
fi
ok "CLI reports fail clearly when Ekiben is stopped"
rm -rf "$shots"
"$app" --no-menu-bar --home "$home/data" --port $((port + 2)) --snapshot "$shots" >/dev/null 2>&1 || true
for name in panel-light panel-dark add-light add-dark agents-light general-dark edit-light edit-dark; do
  [[ -s $shots/$name.png ]] || fail "snapshot $name.png missing"
done
ok "snapshots in $shots"
print "All e2e checks passed."
