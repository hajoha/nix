# Answers the startup dialogs of the channel session in tmux (ExecStartPost
# of claude-channel), so the bot comes back by itself after a restart.
# Only these exact dialogs, as seen with Claude Code 2.1.332:
#   "Loading development channels"   -> "I am using this for local development"
#                                       (shown on EVERY start)
#   workspace trust                  -> "Yes, I trust this folder"
#                                       (default is "No, exit"!)
#   "New MCP server found ...: matrix" -> "Use this MCP server"
#                                       (default is "Continue without")
#   bypassPermissions warning          -> "Yes, I accept" (normally pre-accepted
#                                       via skipDangerousModePermissionPrompt;
#                                       wording not verified, fallback only)
# Anything else is left alone; attach with `claude-attach` to look.
# Never fails the unit: a stuck dialog is logged, not fatal.
#
# usage: channel-accept <tmux socket> <session>
set +e +o pipefail # writeShellApplication sets -eo pipefail; never fail the unit
sock=$1
session=$2

pane() { tmux -S "$sock" capture-pane -p -t "$session" 2>/dev/null; }
key() { tmux -S "$sock" send-keys -t "$session" "$1"; }

# Move the selection marker (❯) onto the option containing $1, then Enter.
choose() {
  for _ in 1 2 3 4 5 6; do key Up; sleep 0.2; done
  for _ in 1 2 3 4 5 6; do
    if pane | grep '❯' | grep -qF -- "$1"; then
      key Enter
      echo "channel-accept: chose \"$1\""
      return 0
    fi
    key Down
    sleep 0.3
  done
  echo "channel-accept: option \"$1\" not found, leaving the dialog alone"
  return 1
}

last=
for _ in $(seq 1 120); do
  sleep 1
  if ! p=$(pane); then
    # session gone: Claude exited during startup; show what it showed last
    echo "channel-accept: session ended during startup; last screen:"
    printf '%s\n' "$last" | grep -v '^[[:space:]]*$' | sed 's/^/  | /'
    exit 0
  fi
  last=$p
  case $p in
    *"Loading development channels"*"Channels: server:matrix"*)
      choose "I am using this for local development" || break ;;
    *"Is this a project you created or one you trust"*)
      choose "Yes, I trust this folder" || break ;;
    *"New MCP server found in this project: matrix"*)
      choose "Use this MCP server" || break ;;
    *"Bypass Permissions mode"*)
      choose "Yes, I accept" || break ;;
    *"shift+tab to cycle"*)
      echo "channel-accept: session is up"
      exit 0 ;;
    *) continue ;;
  esac
  sleep 2
done
echo "channel-accept: session not ready after 2 min; last screen:"
printf '%s\n' "$last" | grep -v '^[[:space:]]*$' | sed 's/^/  | /'
exit 0
