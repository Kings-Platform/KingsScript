#!/bin/bash
# `kings help`: core commands, then each layer's own list (its `main.sh help`).

. "$(dirname "${BASH_SOURCE[0]}")/../../Core/layers.sh"

# One aligned "command   description" line.
row() {
  printf '  %-34s %s\n' "$1" "$2"
}

print_core_commands() {
  printf 'Usage: kings <command> [args...]\n\nKings:\n'
  row "help" "Show this help"
  row "layer list|add|remove|create" "Manage layers"
  row "hooks on|off|status" "Toggle every layer's git hooks"
  row "checkup [--force]" "Run periodic maintenance tasks now"
  row "secret set|delete|status <NAME>" "Manage secrets in the Keychain (set prompts)"
  row "schedule add|list|run|trigger|logs|sync|..." "Run a script or a Claude prompt at a fixed time or on demand, via launchd"
  row "agent-token [owner] [--fresh]" "Print a GitHub App token for the Kings Agent (PRs authored by the bot)"
  row "signing-key create|show|publish|backup <name>" "Ed25519 release-signing keys in the Keychain (publish and backup ask on the terminal)"

  printf '\nGit:\n'
  row "git-swiftformatstaged" "Format the staged .swift files"
  row "git-prreview <PR>" "PR review comments as a markdown table"
  row "git-deletebranch [branch]" "Delete a local branch (current by default)"
  row "ci-secret anthropic-key|claude-token|github-webhook" "CI secrets in the orgs from the clipboard or generated (Keychain, stdin only)"

  printf '\nXcode:\n'
  row "xcode-simulator [device]" "Open the Simulator, booting the device if given"
  row "xcode-deeplink <url>" "Open a URL in the booted simulator"

  printf '\nMac:\n'
  row "disk access|scan|check" "What fills the disk, read-only: permission, sizes, last look at a path"

  printf '\nSlack:\n'
  row "slack-test [channel_id]" "Read and post in a channel to check the app"

  printf '\nInstallers (no admin rights needed):\n'
  row "install-tabby" "Install Tabby in ~/Apps and hand Terminal off to it"
  row "install-gem <gem> [version]" "Install a Ruby gem in the user folder"

  printf '\nAI:\n'
  row "graph <subcommand>" "Graphify dependency graph: info, find, deps, impact, update"
  row "docs-check [--root DIR]" "Find broken links, anchors and orphan pages in docs"
  row "ai-update [--auto]" "Update the installed Claude Code plugins"
  row "ai-session <name> [--dir D] [--resume ID]" "Start a Claude Code session in tmux with Remote Control"
  row "ai-resume [--restart] [name...]" "Bring back the sessions ai-session started (--forget <name>)"

  printf '\nDesign:\n'
  row "fig-parse <file.fig> [flags]" "Extract layout, colors and text from a Figma file"
  row "fig-check [file.fig] [--update]" "Regression check of fig-parse against fixtures"
  row "site-icon <url> [flags]" "Save a site's browser-tab icon as a transparent PNG"
  row "user-flow <command>" "User flow from a JSON file: check, screens, draw, paths, version"

  row "open-design <subcommand>" "OpenDesign daemon: start [--web], stop, status, update"
  row "open-design run --project --prompt" "Send a prompt file to OpenDesign; print reply and files"
  row "open-design projects" "List the OpenDesign projects"

  printf '\nChrome:\n'
  row "chrome history-clean [--dry-run] [--quit]" "Remove chosen sites and subjects from Chrome's history"

  printf '\nMail:\n'
  row "mail send --to --subject --body" "Send a Gmail message with attachments (--draft keeps it)"
  row "mail attachments --thread ID" "Download a message's or thread's attachments (--out DIR)"
  row "mail auth [--client JSON]|status" "Authorize the Gmail account; show its state"

  printf '\nMedia:\n'
  row "video-edit <inputs>... --name N" "Join clips, speed up, caption; fast-forward, mute, split"

  printf '\nNetwork:\n'
  row "wifi status|on|off|join|run" "Wi-Fi power and network; run a command on a given one"

  printf '\nHome:\n'
  row "robot clean <room...>|dock|status|..." "Control a Tuya robot vacuum on the local network"
}

# Each layer lists its own commands, under its name.
print_layer_commands() {
  local layer
  layers_list | while IFS= read -r layer; do
    printf '\n%s (%s):\n' "$(layer_name "$layer")" "$layer"
    if [ ! -d "$layer" ]; then
      row "(missing)" "Folder not found; see 'kings layer remove'"
    elif [ -x "$layer/main.sh" ]; then
      "$layer/main.sh" help < /dev/null
    else
      row "(no commands)" ""
    fi
  done
}

print_core_commands
print_layer_commands
