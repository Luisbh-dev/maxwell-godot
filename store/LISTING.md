# Godot Asset Store listing for Maxwell

Everything to paste into https://store.godotengine.org/ for the asset at
https://store.godotengine.org/asset/luisbh/maxwell-ai-agent/manage/
The files referenced are in this folder.

## Overview

**Name**

Maxwell

**Summary**

An AI agent in the Godot editor that builds, tests and fixes your project. Runs on MiniMax M4 and DeepSeek with a single MiniMax API key.

**Description**

Maxwell is an AI agent docked in the Godot editor. Ask for something in plain language and it does the work in your project: it reads and edits scripts, builds and changes scenes, checks the class reference of your exact engine version, runs the game and reads its output, and fixes what it finds.

It runs on MiniMax M4 and DeepSeek V4.1 Flash through a single MiniMax API key. Both a pay-as-you-go key and an M Plan subscription key work.

## What it can do

- **Scripts and files.** List, read, search, create, edit, move and delete files in the project. Moving a file updates everything that refers to it. Every script it writes is checked straight away, and it gets the engine's own error messages with their line numbers.
- **Scenes.** Create scenes, add, remove, rename and move nodes, set properties, create resources such as collision shapes and materials, instance other scenes, connect signals and attach scripts. Scene edits go through the editor's undo history.
- **Project settings.** Add input actions, set the main scene and register autoloads.
- **Class reference.** Look up the properties, methods and signals of any class in the engine you are running, instead of guessing from memory.
- **Run and debug.** Run a scene, then read what the game printed and its errors with script and line.
- **Fix this error.** When a game you run hits an error, one button sends it to Maxwell with its call stack.
- **Sight.** Render the open scene the way the game would frame it, or take a screenshot of the editor, and look at the picture to check layout, sizes and colors.
- **Pictures.** Attach a sketch or a screenshot to your message, paste it or drag it from the FileSystem dock.
- **Sub-agents.** Long, self-contained tasks can go to a sub-agent with a context of its own, on DeepSeek V4.1 Flash by default.
- **Web search.** With an M Plan key it can search the web when the class reference is not enough.
- **Editor awareness.** It knows which scene and script you have open, which nodes are selected and what code you have selected.

## You stay in control

- Anything that changes your project is shown to you first, as a colored diff, and waits for Allow or Reject. You can allow one tool, or everything, for the rest of a chat.
- A card lists the files a turn changed, with a Revert button that puts them back. Scene edits are undone with Ctrl+Z.
- Deleted files go to the system trash, and files with unsaved changes are never written over.
- Ask mode gives you a read-only assistant that cannot change anything.
- Maxwell only touches files inside res://.

## Context and cost

- Pick a context budget from 64k to 1M tokens. When the conversation gets close to it, the older part is compacted into a summary and the work carries on.
- The status line shows context use, the prompt cache hit rate and, with an M Plan key, how much of your allowance is used.
- Chats are saved per project, with a history to go back to earlier ones.

## Requirements

- Godot 4.7.
- A MiniMax API key from https://platform.minimax.io/ (pay-as-you-go or M Plan). Using the API costs money or plan quota; that is between you and MiniMax.
- An internet connection. Requests go from your editor straight to the MiniMax API. The key is stored in your editor settings, never inside the project.

## Getting started

1. Enable Maxwell in Project > Project Settings > Plugins.
2. The Maxwell dock appears next to the Inspector. Paste your MiniMax API key and press Save.
3. Ask for something.

Maxwell is written entirely in GDScript, has no dependencies and adds nothing to your exported game. It is an independent project, not affiliated with MiniMax, DeepSeek or the Godot Foundation.

## Media

| Field | File |
| --- | --- |
| Thumbnail (16:9, 1280x720) | `thumbnail.png` |
| Alternative thumbnail (a crop of a real session) | `thumbnail-screenshot.png` |
| Screenshot 1 | `screenshots/02-result.png` |
| Screenshot 2 | `screenshots/01-approval.png` |
| Screenshot 3 | `screenshots/03-error.png` |
| Screenshot 4 | `screenshots/04-fixed.png` |
| Icon | `icon.svg`, `icon-256.png`, `icon-512.png` |

The store asks for 16:9 pictures of at least 1280x720 and at most 600 KB, uploaded one at a time with a Save after each: of several added together, only one is kept. The screenshots are from a real session with MiniMax M4 in Godot 4.7.2, not mock-ups. The requests in them were "Give the player a double jump: a second jump in the air, once until it lands again. Then look at the level and tell me if the top platform can now be reached straight from the floor." and the Fix this error button on a script with a mistake planted for the picture.

## Version

| Field | Value |
| --- | --- |
| Version name | 0.6.1 |
| File | `maxwell-0.6.1.zip` |
| Minimum Godot version | 4.7 |
| Maximum Godot version | leave empty |
| Changelog | the 0.6.1 section of `CHANGELOG.md` |

## Settings

| Field | Value |
| --- | --- |
| Asset type | Addon |
| License | MIT |
| Link to source code | https://github.com/Luisbh-dev/maxwell-godot (the repository must be public) |
| Tags | Editor, AI, AI Agent, Editor Tool, GDScript, AI Assistant, LLM. They are picked from the suggestions that appear while typing. |

**AI usage disclosure**

The store requires this to be declared, in at most 256 characters:

> Code mostly written with an AI coding assistant, directed, reviewed and tested by the author. Icon and thumbnail made by the same assistant. Screenshots are real captures. The plugin is a client for third-party AI models and ships no model.

## Publishing the update

- [ ] Settings: paste the new description.
- [ ] Media: replace the screenshots.
- [ ] Versions: upload `maxwell-0.6.1.zip` with its changelog, minimum Godot 4.7, stable.
