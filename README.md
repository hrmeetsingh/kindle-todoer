# kindle-todoer

A daily to-do list plugin for [KOReader](https://koreader.rocks) on Kindle. Plan your day on the e-ink screen, and when the device goes to sleep from the list, the sleep screen becomes a read-only dashboard of what is left.

Built and tested against a Kindle Paperwhite 5 (firmware 5.16.2.1.1) running KOReader 2026.07.1.

> The images below are rendered design references that follow the built screens. They are not photos of the device.

![All screens](mockups/contact-sheet.png)

## Features

- **Tap the box to complete.** The task moves to **Completed**, and an Undo toast appears for six seconds.
- **Tap a row to edit.** The editor has a title, estimate presets (25m, 30m, 1h or a custom length), a priority position, a Mark as done checkbox and Delete.
- **Reorder with arrows.** No drag and drop, which is unreliable on e-ink. Moves save automatically.
- **Sleep dashboard.** Sleeping from any Todo screen shows open tasks, progress and time remaining. Sleeping from a book keeps your normal KOReader sleep screen.
- **Daily rollover.** Unfinished tasks carry over to the next day. Completed tasks are archived and pruned after 30 days.
- **Long lists.** Swipe left or right to turn pages.
- **Menu.** Rotate the screen, clear completed tasks, or close the plugin.
- **Safe local storage.** One JSON file with an atomic write and a `.bak` fallback. No network, no sync.

## Screens

| | |
|---|---|
| **List** ![List](mockups/01-todo-list.png) | **Completed open** ![Completed open](mockups/07-completed-expanded.png) |
| **Menu** ![Menu](mockups/06-menu.png) | **Edit task** ![Edit task](mockups/03-edit-task.png) |
| **New task** ![New task](mockups/08-new-task.png) | **Title entry** ![Title entry](mockups/09-title-entry.png) |
| **Reorder** ![Reorder](mockups/04-reorder-mode.png) | **Sleep dashboard** ![Sleep dashboard](mockups/02-sleep-dashboard.png) |

**Landscape**

![Landscape list](mockups/05-todo-list-landscape.png)

## Install

1. Connect the Kindle over USB.
2. Copy the `todo.koplugin` folder to `koreader/plugins/` on the device, so you end up with `/mnt/us/koreader/plugins/todo.koplugin/`.
3. Restart KOReader.
4. Open **Tools → Todo** from the top menu.

## Using it

| Action | How |
|---|---|
| Complete a task | Tap its checkbox, then **Undo** in the toast if you slipped |
| Edit a task | Tap the task title |
| Add a task | **Add task**, type a title, press OK, then **Add task** again to save |
| Reorder | **Reorder**, then use the arrows |
| Leave the plugin | The **X** in the header, a swipe down from the top edge, or the Back key |
| Rotate | Menu (the three dots), then **Rotate screen** |
| Sleep with the dashboard | **Sleep**, the power button, or KOReader's auto-suspend while a Todo screen is open |

Waking the device returns you to the screen you went to sleep from. The dashboard always shows in portrait, and the previous orientation is restored on wake.

## Where data lives

`/mnt/us/koreader/todo/tasks.json`, plus `tasks.json.bak`, which is the previous good copy. Completed tasks are archived at each daily rollover and entries older than 30 days are deleted, so the file stays small (about 126 KB after four months of 20 tasks a day).

## How the sleep screen works

KOReader has no plugin hook for custom sleep screens, so the plugin wraps `Screensaver:show`. When the top visible window is a Todo screen it paints the dashboard in place of the normal sleep screen. Otherwise it calls the original function untouched. Transient widgets such as the Undo toast are ignored when deciding what is on top.

## Layout

```
todo.koplugin/
  _meta.lua        plugin metadata
  main.lua         menu entry, storage wiring, sleep-screen hook
  todo_store.lua   task store: pure Lua, no KOReader dependencies
  todo_screen.lua  list, editor, reorder and dashboard screens
  todo_theme.lua   e-ink drawing helpers and palette
  todo_undo.lua    Undo toast
mockups/           design renders and the script that draws them
tests/             host unit tests for the store
```

## Development

Run the store tests on your computer with any LuaJIT:

```sh
luajit tests/test_store.lua
```

Regenerate the mockups (needs Pillow):

```sh
python3 mockups/render_mockups.py
```

The screens themselves run only inside KOReader, so UI changes need a check on a device or in the KOReader emulator.

## Status

Version 0.1.0. The store is unit-tested. The UI has been run on a Paperwhite for sleep and wake, adding tasks, saving, and undo. The editor, reorder screen, paging, menu and rotation were added after that and still need a pass on the device.

## License

[AGPL-3.0](LICENSE), the same license as KOReader.
