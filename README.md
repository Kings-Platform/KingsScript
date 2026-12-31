# KingsScript

[![Version](https://img.shields.io/github/v/release/Kings-Platform/KingsScript?label=version&color=orange)](https://github.com/Kings-Platform/KingsScript/releases/latest)
[![CI](https://img.shields.io/github/actions/workflow/status/Kings-Platform/KingsScript/release.yml?branch=main&event=push&label=CI)](https://github.com/Kings-Platform/KingsScript/actions/workflows/release.yml?query=branch%3Amain)
![Bash](https://img.shields.io/badge/bash-3.2+-blue?logo=gnubash)
![macOS](https://img.shields.io/badge/macOS-000000?logo=apple&logoColor=white)
[![License](https://img.shields.io/badge/license-GPL--3.0-brightgreen)](./LICENSE)

Personal scripts for macOS behind a single command, `kings`. Your own scripts join it as **layers**, one
per company or project, each in its own folder or repository.

<details>
<summary>Index</summary>

- [Requirements](#requirements)
- [Install](#install)
- [Commands](#commands)
- [Add your own scripts](#add-your-own-scripts)
- [Documentation](#documentation)
- [Author](#author)

</details>

## Requirements

| Tool | When |
|---|---|
| macOS and Git | Always |
| [Other tools](install/README.md#tools-some-commands-need) | Some commands, which say so when one is missing |

## Install

```bash
# Clone anywhere: the repo stays there
git clone https://github.com/Kings-Platform/KingsScript.git

# Create ~/.kingsScripts, the kings command, the git hooks and a block in ~/.zshrc
./KingsScript/install/install.sh

# Load it in the current terminal and list the commands
source ~/.zshrc
kings help
```

To remove it, run `./KingsScript/install/uninstall.sh`.

## Commands

Scripts for Git, Xcode, Mac, Claude Code, design files, mail, calendar and video, plus jobs at a fixed
time with `kings schedule`.

<details>
<summary>Every command</summary>

**Kings**

| Command | What it does |
|---|---|
| `kings help` | Lists every command |
| [`kings layer`](Scripts/Kings/Layer/README.md) | Manages the layers of this machine |
| `kings hooks on \| off \| status` | Turns every layer's git hooks on or off |
| [`kings checkup [--force]`](Scripts/Kings/Layer/README.md#checkup) | Runs the periodic tasks now |
| `kings secret set \| delete \| status <NAME>` | Keeps secrets in the Keychain |
| [`kings schedule`](Scripts/Kings/Schedule/README.md) | Runs a script or a Claude prompt at a fixed time or on demand |
| [`kings agent-token`](Scripts/Kings/AgentToken/README.md) | Prints a GitHub App token for the Kings Agent |
| [`kings signing-key`](Scripts/Kings/SigningKey/README.md) | Manages the keys that sign app releases |

**Tools**

| Area | Command | What it does |
|---|---|---|
| Git | `git-swiftformatstaged` | Formats the staged `.swift` files, except partially staged ones |
| | `git-prreview <PR>` | PR review comments as a markdown table |
| | `git-deletebranch [branch]` | Deletes a local branch, the current one by default |
| | [`ci-secret`](Scripts/Git/CiSecret/README.md) | Stores CI secrets in GitHub organizations |
| Xcode | `xcode-simulator [device]` | Opens the Simulator, booting the device if given |
| | `xcode-deeplink <url>` | Opens a URL in the booted simulator |
| Mac | [`disk`](Scripts/Mac/Disk/README.md) | Shows what fills the disk, read-only |
| Slack | [`slack-test [channel]`](Scripts/Slack/Test/README.md) | Reads and posts in a channel to check a Slack app |
| Installers | [`install-tabby`](Scripts/Installers/README.md) | Installs Tabby without admin rights |
| | [`install-gem <gem> [version]`](Scripts/Installers/README.md) | Installs a Ruby gem without admin rights |
| AI | [`graph`](Scripts/AI/Graph/README.md) | Queries the repo's Graphify dependency graph |
| | [`docs-check`](Scripts/AI/DocsCheck/README.md) | Finds broken links, anchors and orphan pages in docs |
| | `ai-update [--auto]` | Updates the Claude Code plugins, pulling local clones first |
| | [`ai-session <name>`](Scripts/AI/Session/README.md) | Starts a Claude Code session in tmux with Remote Control |
| | [`ai-resume [name...]`](Scripts/AI/Session/README.md) | Brings those sessions back |
| Design | [`fig-parse <file.fig>`](Scripts/Design/Figma/README.md) | Extracts layout, colors and text from a Figma file |
| | [`fig-check [file.fig]`](Scripts/Design/Figma/README.md) | Regression check of `fig-parse` |
| | [`site-icon <url>`](Scripts/Design/SiteIcon/README.md) | Saves a site's tab icon as a transparent PNG |
| | [`user-flow`](Scripts/Design/UserFlow/README.md) | Draws a user flow from a JSON file |
| | [`open-design`](Scripts/Design/OpenDesign/README.md) | Drives a local OpenDesign checkout |
| Chrome | [`chrome history-clean`](Scripts/Chrome/History/README.md) | Removes chosen sites and subjects from Chrome's history |
| Mail | [`mail`](Scripts/Mail/Gmail/README.md) | Sends Gmail messages with attachments and downloads attachments |
| Calendar | [`calendar`](Scripts/Calendar/Google/README.md) | Lists, creates and deletes Google Calendar events through a service account |
| Media | [`video-edit <inputs>...`](Scripts/Media/Video/README.md) | Joins clips, speeds them up and burns captions |

</details>

## Add your own scripts

```bash
# Create a layer from the template and register it
kings layer create ~/my-scripts
kings layer add ~/my-scripts

# Its example command
kings hello
```

A layer can also bring git hooks and periodic tasks: [Layers](Scripts/Kings/Layer/README.md).

## Documentation

- [Install details](install/README.md): optional tools, what is created, a snippet for AI agents
- [Scheduled jobs](Scripts/Kings/Schedule/README.md): times, options, retries and limits
- [Core library](Scripts/Core/README.md): functions for the scripts of a layer

## Author

<table>
    <tr>
        <td align="center">
            <a href="https://github.com/Gui25Reis">
                <img src="https://avatars1.githubusercontent.com/u/48360732" width="100px;" alt="Gui Reis's profile picture at GitHub"/><br>
                <sub>
                    <b>Gui Reis</b>
                </sub>
            </a>
        </td>
    </tr>
</table>
