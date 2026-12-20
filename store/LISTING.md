# Godot Asset Store listing for Maxwell

Everything to paste into https://store.godotengine.org/ when submitting.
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

- **Scripts and files.** List, read, search, create and edit text files in the project. Every script it writes is checked straight away, and it gets the engine's own error messages with their line numbers.
- **Scenes.** Create scenes, add, remove, rename and move nodes, set properties, create resources such as collision shapes and materials, instance other scenes, connect signals and attach scripts. Scene edits go through the editor's undo history.
- **Project settings.** Add input actions, set the main scene and register autoloads.
- **Class reference.** Look up the properties, methods and signals of any class in the engine you are running, instead of guessing from memory.
- **Run and debug.** Run a scene, then read what the game printed and its errors with script and line.
- **Sight.** Render the open scene the way the game would frame it, or take a screenshot of the editor, and look at the picture to check layout, sizes and colors.
- **Web search.** With an M Plan key it can search the web when the class reference is not enough.
- **Editor awareness.** It knows which scene and script you have open, which nodes are selected and what code you have selected.

## You stay in control

- Anything that changes your project is shown to you first, with the file content or the diff, and waits for Allow or Reject. You can allow one tool, or everything, for the rest of a chat.
- A Revert button puts back the files a turn changed. Scene edits are undone with Ctrl+Z.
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
| Screenshot 3 | `screenshots/03-dock.png` |
| Icon | `icon.svg`, `icon-256.png`, `icon-512.png` |

The screenshots are from a real session against the MiniMax API in Godot 4.7.2, not mock-ups. The request in them was: "Make a small 2D platformer level: a player I can move with A/D and jump with Space, a floor and three platforms at different heights."

## Version

| Field | Value |
| --- | --- |
| Version name | 0.5.0 |
| File | `maxwell-0.5.0.zip`, attached to the v0.5.0 release on GitHub |
| Minimum Godot version | 4.7 |
| Maximum Godot version | leave empty |
| Changelog | the 0.5.0 section of `CHANGELOG.md` |

## Settings

| Field | Value |
| --- | --- |
| Asset type | Addon |
| License | MIT |
| Link to source code | https://github.com/Luisbh-dev/maxwell-godot (the repository must be public) |
| Tags | ai, assistant, agent, llm, editor, tools, gdscript, productivity. Use the ones that already exist in the store and do not add a singular next to an existing plural. |

**AI usage disclosure**

The store requires this to be declared. Suggested text:

> The plugin's code was mostly written with an AI coding assistant, directed, reviewed and tested by the author. The icon and thumbnail were made by the same assistant from simple shapes. The screenshots are real captures of the plugin in use. The plugin itself is a client for third-party AI models (MiniMax M4, DeepSeek) and ships no model or AI-generated game content.

## Before submitting

- [ ] Make the GitHub repository public.
- [ ] Check in the store's search that no other asset is called Maxwell.
- [ ] Upload `maxwell-0.5.0.zip` as the version file.
- [ ] Read the AI disclosure and adjust it so that it says what is true for you.
