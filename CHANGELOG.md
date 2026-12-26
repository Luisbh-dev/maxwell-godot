# Changelog

## Unreleased

### Fixed

- A long line in a file change no longer makes the whole chat wider than the
  dock, which cut off the text on the right. Code scrolls sideways instead.
- Headings and the Copy and Insert links have the right size when the editor is
  scaled for a high-resolution screen.

## 0.6.0

### New

- **Sub-agents.** Maxwell can hand a long, self-contained task to a sub-agent
  with a context of its own, which reports back when it is done, so the job
  does not fill up the main conversation. Sub-agents run on DeepSeek V4.1
  Flash by default; the model, and whether they are used at all, are in the
  settings. Their steps are listed under the call that started them, they ask
  for the same approvals, and their file changes are part of the turn's Revert.
- **Fix this error.** When a game you run hits an error, a notice shows it with
  a link to the line and a button that sends it to Maxwell with its call stack.
- **Pictures in your messages.** Attach files, paste with Ctrl+V or drag them
  from the FileSystem dock. Dragging any other file writes its path. Pictures
  are saved with the chat.
- **Deleting and moving files.** Deleted files go to the system trash, and the
  approval says what still uses them. Moving or renaming a file updates the
  scenes, resources, scripts and project settings that refer to it. Both are
  part of the turn's Revert.
- **Colored diffs.** File changes are shown with added and removed lines tinted
  and GDScript highlighted, when approving and afterwards by clicking the row.
- **Links.** Project paths in answers (`res://player.gd:12`) open the file at
  that line. Tool rows have a button that opens the file or selects the node.
- Code blocks are highlighted in the editor's own colors, with Copy and Insert
  at cursor.
- The pictures Maxwell takes are shown in the chat; click one to enlarge it.
- After a turn, a card lists the files it changed, next to the Revert button,
  with how many actions it took and how long.
- A line above the message box says what Maxwell sees: the open scene, the
  selected nodes, the open script and whether code is selected.
- Starter prompts on an empty chat, a bar showing how full the context is, a
  button to jump to the latest message, and more compact tool rows with icons.

### Fixed

- Editing a script that has a `class_name` no longer reports a parse error that
  is not there, and scripts that use autoloads are checked correctly.
- Scripts and scenes open in the editor are refreshed when Maxwell changes or
  reverts them. Before, saving the old tab could undo the change.
- Files with unsaved changes in the editor are left alone: Maxwell asks for them
  to be saved first instead of writing over them.
- Without a connection, each attempt gives up after 10 seconds instead of 30.
- Searching in a single file works.
- The plugin's own folder is protected from edits whatever the upper and lower
  case of the path, which Windows and macOS ignore.
- The dock is no longer partly translated by the editor.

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
