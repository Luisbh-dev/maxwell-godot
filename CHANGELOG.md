# Changelog

## 0.5.0

First public release.

- Chat dock with streaming answers, the model's reasoning in a foldable block,
  Markdown with code blocks and tables, and an activity line showing what the
  agent is doing.
- Models: MiniMax M4, DeepSeek V4.1 Flash, MiniMax M3.1 Flash and MiniMax M4
  Highspeed, through one MiniMax API key (pay-as-you-go or M Plan). Reasoning
  effort picker.
- Tools for files (list, read, search, write, edit), scenes (create, add,
  remove, rename and move nodes, set properties, create resources, instance
  scenes, connect signals, attach scripts, save), project settings (input
  actions, main scene, autoloads) and the class reference.
- Script errors with their line numbers, straight from the engine's parser.
- Run the project and read what it printed and its runtime errors.
- Sight: a render of the open scene as the game would frame it, or a
  screenshot of the editor.
- Web search with an M Plan key.
- Approvals for anything that changes the project, with "always allow" per
  tool and "allow all" per chat. Ask mode for a read-only assistant.
- Revert the file changes of a turn. Scene edits use the editor's undo.
- Context budget picker with automatic and manual compaction, context use,
  prompt cache hit rate and M Plan quota in the status line.
- Chat history per project.
- Project instructions from `res://MAXWELL.md`.
