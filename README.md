# Maxwell

An AI agent docked in the Godot editor. Ask for something in plain language and
Maxwell does the work in your project: it reads and edits scripts, builds and
changes scenes, checks the class reference of your exact engine version, runs
the game and fixes what it finds.

It runs on **MiniMax M4** and **DeepSeek V4.1 Flash** through a single MiniMax
API key. Both a pay-as-you-go key and an **M Plan** subscription key work, and
with an M Plan key the dock shows how much of your allowance is left.

Maxwell is an early release. It is written entirely in GDScript, has no
dependencies and adds nothing to your exported game.

[![Watch the Maxwell presentation video on YouTube](store/video-thumbnail.jpg)](https://www.youtube.com/watch?v=FMR_vGf0alI)

**[Watch the video on YouTube](https://www.youtube.com/watch?v=FMR_vGf0alI)**
(2:24, in English): a tour of Maxwell and a short demo in the Godot editor.

## What it can do

- **Scripts and files**: list, read, search, create and edit text files in the
  project. Every script it writes is checked straight away, and it gets the
  engine's own error messages with their line numbers, so it fixes mistakes
  before moving on.
- **Scenes**: create scenes, add, remove, rename and move nodes, set
  properties, create resources such as collision shapes and materials,
  instance other scenes, connect signals, attach scripts and save. Scene edits
  go through the editor's undo history, so Ctrl+Z works on them.
- **Project settings**: add input actions, set the main scene and register
  autoloads.
- **Class reference**: look up the properties, methods and signals of any
  class in the engine you are running, instead of guessing from memory.
- **Run and debug**: run the main scene or any other scene, then read what the
  game printed and its errors with script and line, and fix what it finds.
- **Sight**: it can render the open scene the way the game would frame it, or
  take a screenshot of the editor, and look at the picture to check layout,
  sizes and colors instead of assuming.
- **Web search**: with an M Plan key it can search the web when the class
  reference is not enough, for example for an error message or a how-to.
- **Sub-agents**: a long, self-contained task can be handed to a sub-agent
  with a context of its own, on DeepSeek V4.1 Flash by default (you can pick
  the model or turn them off in the settings). It reports back when done.
- **Pictures**: attach a sketch or a screenshot to your message, paste it with
  Ctrl+V or drag it from the FileSystem dock.
- **Fix this error**: when a game you run hits an error, a button sends it to
  Maxwell with its script, line and call stack.
- **Moving and deleting files**: references are updated when a file moves, and
  deleted files go to the system trash.
- **Editor awareness**: it knows which scene and script you have open, which
  nodes are selected, where your cursor is and what code you have selected, so
  "fix this" works.
- **Conversations that last**: chats are saved per project. The last one comes
  back when you reopen the editor, and the history button lets you return to
  any earlier one.

## Context and cost

Next to the model picker you choose a **context budget** (64k to 1M tokens,
up to what the model accepts). When the conversation gets close to it, Maxwell
compacts the older part into a summary and carries on, so long sessions do not
stop or grow without limit. A smaller budget is cheaper and faster; a larger
one keeps more detail. The **Compact** button does it on demand.

The status line under the chat shows how much of the budget is in use, the
**cache hit** of the last request (the share of input tokens MiniMax read from
its prompt cache, which is cheaper and faster) and, with an M Plan key, how
much of your allowance is used.

## You stay in control

Anything that changes your project is shown to you first, with the file
content or the diff, and waits for **Allow** or **Reject**. You can allow one
tool, or every action, for the rest of the chat, or turn approvals off in the
settings.

After a turn that changed files, a **Revert these changes** button puts them
back exactly as they were. Scene edits are undone with Ctrl+Z.

Switch the picker next to the Send button from **Agent** to **Ask** for a
read-only assistant: it can look at the project and answer or propose, but it
is not given any tool that changes something.

Maxwell only touches files inside `res://`, and cannot modify its own addon
folder or `.godot/`.

Files you have open with unsaved changes are never written over: Maxwell asks
for them to be saved first.

Reading the game's output relies on Godot's file logging, which is on by
default on desktop. To read the log Maxwell stops the game it started, because
the log is only written when the game closes.

## Requirements

- Godot 4.7 (developed and tested on 4.7.2).
- A MiniMax API key from [platform.minimax.io](https://platform.minimax.io/),
  either pay-as-you-go or an M Plan subscription key.
- An internet connection. Requests go from your editor straight to the MiniMax
  API; there is no server in between.

Using the API costs money or plan quota. That is between you and MiniMax.

## Installation

You do not need the Godot Asset Store. To install Maxwell by hand:

1. Download `maxwell-<version>.zip` from the
   [latest release](https://github.com/Luisbh-dev/maxwell-godot/releases/latest)
   (the file under **Assets**, not "Source code").
2. Extract it into the root of your project, the folder that has
   `project.godot`. The ZIP already contains `addons/maxwell`, so you should end
   up with `addons/maxwell/plugin.cfg`.
3. Open the project in Godot, go to **Project > Project Settings > Plugins** and
   enable **Maxwell**.
4. The **Maxwell** dock appears next to the Inspector. Paste your MiniMax API
   key in the field it shows and press Save.

To update, close the project, delete the `addons/maxwell` folder and extract the
new ZIP in its place. Your key, settings and chats are kept elsewhere, so they
stay.

The key is saved in your editor settings on your computer, not in the project,
so it does not end up in version control. You can set the `MINIMAX_API_KEY`
environment variable instead.

## Models

| Model | ID sent to the API | M Plan | Pay-as-you-go |
| --- | --- | --- | --- |
| MiniMax M4 | `MiniMax-M4` | Yes | Yes |
| DeepSeek V4.1 Flash | `DeepSeek-Flash` | Yes | Yes |
| MiniMax M3.1 Flash | `MiniMax-M3.1-Flash` | Yes | Yes |
| MiniMax M4 Highspeed | `MiniMax-M4-Highspeed` | No | Yes |

Pick the model and the reasoning effort at the top of the dock. Higher effort
thinks longer and uses more quota. `none` turns thinking off and only applies
to DeepSeek; MiniMax models always think, so they use `low` instead.

In the settings you can also add another model ID, switch to the US endpoint
(pay-as-you-go keys only) or enter a custom base URL.

## Project instructions

Create a `MAXWELL.md` file in the root of your project to tell Maxwell how you
work: naming and folder conventions, the architecture of the game, things it
should never touch. It is read at the start of every request.

## Privacy

To do its job Maxwell sends the conversation, the contents of the files and
scenes it reads, the pictures it takes or you attach and its web search
queries to the MiniMax API endpoint you configured. Web search can be turned
off in the settings. Nothing is sent anywhere else, and nothing is sent until
you send a message.

## Development

This repository is a Godot project used to develop the addon. Only
`addons/maxwell` ships.

`addons/maxwell_selftest` is a development plugin that does nothing unless one
of these environment variables is set when the editor starts:

```sh
# End-to-end test against a scripted mock of the API (no key, no cost).
node tests/mock_server.js 8765 &
MAXWELL_SELFTEST=http://127.0.0.1:8765/v1 godot --headless --editor --path .

# Files, the script editor, game errors and saved pictures. Needs no server.
MAXWELL_FILES=1 godot --headless --editor --path .

# One real task against the live API. Uses a little quota.
MINIMAX_API_KEY=... MAXWELL_LIVE=MiniMax-M4 godot --headless --editor --path .
```

Each prints a `PASS` or `FAIL` line and quits.

## License

MIT. See [LICENSE](LICENSE).

Maxwell is an independent project. It is not affiliated with or endorsed by
MiniMax, DeepSeek or the Godot Foundation.
