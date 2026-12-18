# kindle-todoer — e-ink UI mockups

Design mockups for the Kindle/KOReader to-do plugin. These are rendered design references that follow the built screens, not photos of the device.

![All mockups](contact-sheet.png)

## Screens

### 1. Editable list (portrait)

![Editable list](01-todo-list.png)

- Status row with clock and battery; header with a close **X** and a menu (three dots).
- Tap a checkbox to complete a task; it moves under **Completed** with Undo.
- Tap a task row to open the editor.
- **Add task** opens the editor in add mode, **Reorder** opens the priority editor, **Sleep** suspends with the dashboard showing.
- Long lists page by swipe.

### 2. Completed section open

![Completed open](07-completed-expanded.png)

- Tap **Completed (n)** to expand. Tapping a completed task's box moves it back to open.

### 3. Overflow menu

![Menu](06-menu.png)

- **Rotate screen**, **Clear completed (n)** (archives them, with a confirmation), **About Todo**, **Close Todo**.

### 4. Edit task

![Edit task](03-edit-task.png)

- Tapping the title opens KOReader's keyboard.
- Estimate presets are 25m, 30m, 1h, plus a custom duration.
- Priority can be changed here or in the reorder screen. **Mark as done** and **Delete task** (with confirmation) are available for existing tasks.

### 5. New task and title entry

![New task](08-new-task.png)
![Title entry](09-title-entry.png)

- **Add task** opens the keyboard first (KOReader's input dialog), then the form for the estimate.
- Priority, status and delete are hidden when adding.

### 6. Reorder mode

![Reorder mode](04-reorder-mode.png)

- Explicit up/down arrows rather than drag-and-drop, for e-ink reliability.
- The first row's up arrow and the last row's down arrow are disabled.
- Changes save automatically; **Done** returns to the list.

### 7. Sleep dashboard (portrait)

![Sleep dashboard](02-sleep-dashboard.png)

- Read-only. No buttons or edit controls.
- Shown only when a Todo screen is what goes to sleep. Sleeping from a book keeps the normal KOReader sleep screen.
- Waking returns to the screen you slept from.
- Only open tasks are shown; the footer carries progress and remaining time.

### 8. Landscape list

![Landscape list](05-todo-list-landscape.png)

- Interactive screens adapt to landscape (rotate from the menu).
- The sleep dashboard stays portrait, matching KOReader's screensaver behavior; waking restores the previous orientation.

## Decisions represented here

- Kindle Paperwhite, firmware 5.16.2.1.1 (4097470002), KOReader 2026.07.1.
- E-ink palette only: warm paper, black ink, soft grays.
- Daily rollover: unfinished tasks carry over, completed tasks archive/clear.
- Time estimates are labels plus totals; no countdown timer in v1.
- Local JSON storage; no sync in v1.
- Public release planned under AGPL-3.0.

## Device checklist

Confirmed on the device: the plugin loads from `/mnt/us/koreader/plugins/` and appears under **Tools**; sleep shows the dashboard and wake returns; adding, completing and undo work and persist.

Still to check after the latest build:

1. Editor, reorder screen and the menu behave as drawn.
2. Rotating to landscape from the menu lays the list out correctly, and wake restores it.
3. Paging with a long list (more than about 8 tasks in portrait).
4. Refresh quality: no ghosting after checkbox toggles, editor open/close, or menu.
5. Auto-suspend and the in-app **Sleep** button both reach the dashboard from the editor and reorder screens.

## Regenerating

```sh
python3 mockups/render_mockups.py
```

Requires Pillow. Outputs are written next to the script.
