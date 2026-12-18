"""Render e-ink style UI mockups for kindle-todoer.

Outputs (all in this folder):
  01-todo-list.png            portrait editable list
  02-sleep-dashboard.png      portrait sleep screen
  03-edit-task.png            portrait task editor
  04-reorder-mode.png         portrait reorder mode
  05-todo-list-landscape.png  landscape editable list
  06-menu.png                 overflow (kebab) menu
  07-completed-expanded.png   list with the Completed section open
  08-new-task.png             add-task form
  09-title-entry.png          title entry with KOReader's keyboard
  contact-sheet.png           all screens on one page

The mockups are design references, not screenshots of the plugin.
"""

from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

OUT = Path(__file__).resolve().parent

# Kindle Paperwhite 5 native resolutions
PW = (1236, 1648)
LS = (1648, 1236)

# E-ink palette: warm paper, ink, soft grays. No color.
BG = "#F8F7F2"
INK = "#141412"
GRAY = "#62615A"
MUTED = "#96948B"
LINE = "#D8D7CF"
LIGHT = "#EAE9E2"
WHITE = "#FFFFFF"

FONT_REG = "/System/Library/Fonts/Supplemental/Arial.ttf"
FONT_BOLD = "/System/Library/Fonts/Supplemental/Arial Bold.ttf"
_fonts = {}

TASKS = [
    ("Finish todo plugin mockups", "1h"),
    ("Reply to Sam about launch", "25m"),
    ("Review pull request #42", "30m"),
    ("Plan weekend trip", "25m"),
    ("Buy groceries for the week", "30m"),
]


DONE_TASKS = [
    ("Draft release notes", "25m"),
    ("Book dentist appointment", "25m"),
]


def F(size, bold=False):
    key = (size, bold)
    if key not in _fonts:
        _fonts[key] = ImageFont.truetype(FONT_BOLD if bold else FONT_REG, size)
    return _fonts[key]


def T(d, xy, s, size=30, fill=INK, bold=False, anchor="la"):
    d.text(xy, s, font=F(size, bold), fill=fill, anchor=anchor)


def paper(w, h):
    """Warm paper background with a very subtle e-ink grain."""
    img = Image.new("RGB", (w, h), BG)
    noise = Image.effect_noise((max(2, w // 2), max(2, h // 2)), 16)
    noise = noise.filter(ImageFilter.GaussianBlur(0.7))
    noise = noise.resize((w, h), Image.Resampling.BILINEAR).convert("RGB")
    img = Image.blend(img, noise, 0.022)
    d = ImageDraw.Draw(img)
    d.rectangle((0, 0, w - 1, h - 1), outline="#DCDBD3", width=1)
    return img, d


def battery(d, x, y, pct=82):
    w, h = 38, 19
    d.rounded_rectangle((x, y, x + w, y + h), radius=3, outline=GRAY, width=2)
    d.rounded_rectangle((x + w + 2, y + 5, x + w + 6, y + h - 5), radius=1, fill=GRAY)
    fillw = int((w - 6) * pct / 100)
    d.rounded_rectangle((x + 3, y + 3, x + 3 + fillw, y + h - 3), radius=1, fill=GRAY)


def kebab(d, x, y, color=GRAY):
    for i in range(3):
        d.ellipse((x - 4, y + i * 20 - 4, x + 4, y + i * 20 + 4), fill=color)


def checkbox(d, x, y, size, checked=False):
    d.rounded_rectangle(
        (x, y, x + size, y + size),
        radius=8,
        fill=INK if checked else WHITE,
        outline=INK,
        width=3,
    )
    if checked:
        p1 = (x + size * 0.24, y + size * 0.52)
        p2 = (x + size * 0.43, y + size * 0.72)
        p3 = (x + size * 0.78, y + size * 0.29)
        d.line([p1, p2, p3], fill=WHITE, width=max(3, size // 9), joint="curve")


def estimate_pill(d, x, y, text, w=120, h=52):
    d.rounded_rectangle((x, y, x + w, y + h), radius=h // 2, fill=LIGHT)
    T(d, (x + w / 2, y + h / 2 + 1), text, 27, GRAY, anchor="mm")


def chevron(d, x, y, direction="right", size=14, color=GRAY, width=3):
    if direction == "right":
        pts = [(x - size / 2, y - size), (x + size / 2, y), (x - size / 2, y + size)]
    else:
        pts = [(x - size, y - size / 2), (x, y + size / 2), (x + size, y - size / 2)]
    d.line(pts, fill=color, width=width, joint="curve")


def arrow(d, cx, cy, direction="up", size=14, color=INK, width=4):
    if direction == "up":
        d.line([(cx, cy + size), (cx, cy - size)], fill=color, width=width)
        d.line(
            [(cx - size, cy - size + 10), (cx, cy - size), (cx + size, cy - size + 10)],
            fill=color,
            width=width,
            joint="curve",
        )
    else:
        d.line([(cx, cy - size), (cx, cy + size)], fill=color, width=width)
        d.line(
            [(cx - size, cy + size - 10), (cx, cy + size), (cx + size, cy + size - 10)],
            fill=color,
            width=width,
            joint="curve",
        )


def plus(d, cx, cy, size=13, color=WHITE, width=4):
    d.line([(cx - size, cy), (cx + size, cy)], fill=color, width=width)
    d.line([(cx, cy - size), (cx, cy + size)], fill=color, width=width)


def moon(d, cx, cy, r=14, color=GRAY, bg=BG):
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=color)
    d.ellipse((cx - r + 8, cy - r - 3, cx + r + 8, cy + r - 3), fill=bg)


def trash(d, cx, cy, size=15, color=GRAY):
    d.rounded_rectangle(
        (cx - size + 4, cy - size + 4, cx + size - 4, cy + size),
        radius=3,
        outline=color,
        width=2,
    )
    d.line([(cx - size, cy - size + 2), (cx + size, cy - size + 2)], fill=color, width=2)
    d.line([(cx - 5, cy - size - 4), (cx + 5, cy - size - 4)], fill=color, width=2)
    d.line([(cx - 4, cy - 4), (cx - 4, cy + 8)], fill=color, width=2)
    d.line([(cx + 4, cy - 4), (cx + 4, cy + 8)], fill=color, width=2)


def clock(d, cx, cy, r=9, color=MUTED):
    d.ellipse((cx - r, cy - r, cx + r, cy + r), outline=color, width=2)
    d.line([(cx, cy - r + 3), (cx, cy), (cx + r - 4, cy + 3)], fill=color, width=2, joint="curve")


def close_x(d, cx, cy, r=18, color=INK, width=4):
    d.line([(cx - r, cy - r), (cx + r, cy + r)], fill=color, width=width)
    d.line([(cx - r, cy + r), (cx + r, cy - r)], fill=color, width=width)


def dialog_box(d, x0, y0, x1, labels, row_h=112, size=34):
    """KOReader-style ButtonDialog: bordered box, one full-width button per row."""
    y1 = y0 + row_h * len(labels)
    d.rounded_rectangle((x0 + 6, y0 + 8, x1 + 6, y1 + 8), radius=16, fill="#CFCEC6")
    d.rounded_rectangle((x0, y0, x1, y1), radius=16, fill=WHITE, outline=INK, width=3)
    for i, label in enumerate(labels):
        cy = y0 + row_h * i + row_h / 2
        if i:
            d.line((x0 + 2, y0 + row_h * i, x1 - 2, y0 + row_h * i), fill=LINE, width=2)
        T(d, ((x0 + x1) / 2, cy + 1), label, size, INK, anchor="mm")


def outline_button(d, box, label, size=28, icon=None):
    x0, y0, x1, y1 = box
    d.rounded_rectangle(box, radius=14, fill=WHITE, outline=INK, width=2)
    tw = d.textlength(label, font=F(size))
    iconw = 28 if icon else 0
    gap = 12 if icon else 0
    total = iconw + gap + tw
    sx = x0 + ((x1 - x0) - total) / 2
    cy = (y0 + y1) / 2
    if icon == "moon":
        moon(d, sx + 12, cy, r=12, color=INK, bg=WHITE)
    elif icon == "reorder":
        arrow(d, sx + 9, cy - 9, "up", size=8, width=3)
        arrow(d, sx + 21, cy + 9, "down", size=8, width=3)
    T(d, (sx + iconw + gap, cy + 1), label, size, INK, anchor="lm")


def primary_button(d, box, label, size=34, icon=None):
    x0, y0, x1, y1 = box
    d.rounded_rectangle(box, radius=14, fill=INK, outline=INK, width=2)
    tw = d.textlength(label, font=F(size, True))
    iconw = 26 if icon else 0
    gap = 14 if icon else 0
    total = iconw + gap + tw
    sx = x0 + ((x1 - x0) - total) / 2
    cy = (y0 + y1) / 2
    if icon == "plus":
        plus(d, sx + 13, cy, size=12, color=WHITE, width=4)
    T(d, (sx + iconw + gap, cy + 1), label, size, WHITE, bold=True, anchor="lm")


def portrait_list(out="01-todo-list.png", expanded=False, menu=False):
    w, h = PW
    img, d = paper(w, h)

    T(d, (64, 46), "7:42", 28, GRAY)
    battery(d, 1092, 44)
    T(d, (1076, 58), "82%", 24, GRAY, anchor="rm")

    T(d, (64, 108), "Today", 72, INK, bold=True)
    T(d, (64, 202), "Friday, 18 December", 30, GRAY)
    close_x(d, 1046, 140)
    kebab(d, 1152, 116)

    T(d, (64, 272), "5 open  ·  2h 50m", 30, GRAY)
    T(d, (1172, 272), "2 of 7 done", 26, GRAY, anchor="ra")
    d.rounded_rectangle((64, 318, 1172, 326), radius=4, fill=LIGHT)
    d.rounded_rectangle((64, 318, 64 + int(1108 * 2 / 7), 326), radius=4, fill=INK)

    y = 370
    for title, est in TASKS:
        checkbox(d, 64, y + 48, 44)
        T(d, (132, y + 70), title, 38, INK, anchor="lm")
        estimate_pill(d, 1052, y + 44, est)
        d.line((64, y + 139, 1172, y + 139), fill=LINE, width=1)
        y += 140

    checkbox(d, 64, y + 30, 36, checked=True)
    T(d, (132, y + 50), "Completed (2)", 32, GRAY, anchor="lm")
    chevron(d, 1146, y + 56 if expanded else y + 50, "up" if expanded else "down")
    d.line((64, y + 96, 1172, y + 96), fill=LINE, width=1)
    if expanded:
        y += 96
        for title, est in DONE_TASKS:
            checkbox(d, 64, y + 28, 44, checked=True)
            T(d, (132, y + 50), title, 36, MUTED, anchor="lm")
            estimate_pill(d, 1052, y + 24, est)
            d.line((64, y + 99, 1172, y + 99), fill=LINE, width=1)
            y += 100
        T(d, (64, y + 40), "Tap a box to move a task back to open", 24, MUTED)
    else:
        T(d, (64, y + 134), "Tap a task to edit  ·  tap the box to complete", 24, MUTED)

    d.line((64, 1440, 1172, 1440), fill=LINE, width=1)
    primary_button(d, (64, 1478, 584, 1574), "Add task", size=34, icon="plus")
    outline_button(d, (608, 1478, 872, 1574), "Reorder", size=28, icon="reorder")
    outline_button(d, (896, 1478, 1172, 1574), "Sleep", size=28, icon="moon")

    if menu:
        dialog_box(d, 318, 520, 918, ["Rotate screen", "Clear completed (2)", "About Todo", "Close Todo"])

    img.save(OUT / out)


def sleep_dashboard():
    w, h = PW
    img, d = paper(w, h)

    T(d, (64, 118), "Today", 82, INK, bold=True)
    T(d, (64, 222), "Friday, 18 December", 32, GRAY)
    T(d, (64, 300), "5 tasks  ·  2h 50m", 30, GRAY)
    d.line((64, 352, 1172, 352), fill=LINE, width=1)

    y = 400
    for title, est in TASKS:
        checkbox(d, 64, y + 56, 48)
        T(d, (136, y + 80), title, 44, INK, anchor="lm")
        clock(d, 1070, y + 80, r=9, color=MUTED)
        T(d, (1172, y + 80), est, 32, GRAY, anchor="rm")
        d.line((64, y + 169, 1172, y + 169), fill=LINE, width=1)
        y += 170

    d.line((64, 1310, 1172, 1310), fill=LINE, width=1)
    T(d, (64, 1350), "2 of 7 done", 32, INK, bold=True)
    T(d, (64, 1396), "2h 50m remaining", 28, GRAY)
    wake_text = "Press power to wake"
    wake_w = d.textlength(wake_text, font=F(24))
    wake_x = 1172 - wake_w
    moon(d, wake_x - 28, 1372, r=12, color=GRAY, bg=BG)
    T(d, (1172, 1372), wake_text, 24, GRAY, anchor="rm")

    img.save(OUT / "02-sleep-dashboard.png")


def edit_task(out="03-edit-task.png", add=False):
    w, h = PW
    img, d = paper(w, h)

    T(d, (64, 62), "Cancel", 30, GRAY, anchor="lm")
    T(d, (618, 62), "New task" if add else "Edit task", 34, INK, bold=True, anchor="mm")
    d.line((64, 110, 1172, 110), fill=LINE, width=1)

    T(d, (64, 158), "TASK", 22, MUTED)
    d.rounded_rectangle((64, 196, 1172, 346), radius=12, fill=WHITE, outline=INK, width=2)
    field_text = "Call the dentist" if add else "Review pull request #42"
    T(d, (92, 271), field_text, 44, INK, anchor="lm")
    if not add:
        tw = d.textlength(field_text, font=F(44))
        d.line((92 + tw + 5, 244, 92 + tw + 5, 298), fill=INK, width=3)
    T(d, (64, 374), "Tap the title to open KOReader's keyboard", 24, MUTED)

    T(d, (64, 448), "TIME ESTIMATE", 22, MUTED)
    chips = [("25m", 150, add), ("30m", 150, not add), ("1h", 150, False), ("Custom…", 220, False)]
    x = 64
    for label, cw, selected in chips:
        d.rounded_rectangle(
            (x, 486, x + cw, 566),
            radius=40,
            fill=INK if selected else WHITE,
            outline=INK if selected else LINE,
            width=2,
        )
        if selected:
            d.line([(x + 28, 526), (x + 38, 537), (x + 54, 514)], fill=WHITE, width=4, joint="curve")
            T(d, (x + 68, 527), label, 28, WHITE, anchor="lm")
        else:
            T(d, (x + cw / 2, 527), label, 28, INK, anchor="mm")
        x += cw + 24

    if not add:
        T(d, (64, 626), "PRIORITY", 22, MUTED)
        d.rounded_rectangle((64, 664, 1172, 774), radius=12, fill=WHITE, outline=LINE, width=2)
        T(d, (92, 719), "Position 3 of 5", 34, INK, anchor="lm")
        for bx, direction in [(1016, "up"), (1100, "down")]:
            d.rounded_rectangle((bx, 683, bx + 72, 755), radius=10, fill=WHITE, outline=LINE, width=2)
            arrow(d, bx + 36, 719, direction, size=13, color=INK, width=4)

        T(d, (64, 826), "STATUS", 22, MUTED)
        checkbox(d, 64, 866, 40)
        T(d, (124, 886), "Mark as done", 32, INK, anchor="lm")
        T(d, (124, 934), "Moves to Completed when you save", 24, MUTED)

        label = "Delete task"
        tw = d.textlength(label, font=F(28))
        iconw, gap = 30, 12
        sx = (w - (tw + gap + iconw)) / 2
        trash(d, sx + 14, 1340, size=13, color=GRAY)
        T(d, (sx + iconw + gap, 1341), label, 28, GRAY, anchor="lm")
    
    d.line((64, 1410, 1172, 1410), fill=LINE, width=1)
    primary_button(d, (64, 1450, 1172, 1550), "Add task" if add else "Save changes", size=36)

    img.save(OUT / out)


def reorder_mode():
    w, h = PW
    img, d = paper(w, h)

    T(d, (64, 68), "Reorder tasks", 44, INK, bold=True, anchor="lm")
    d.line((64, 120, 1172, 120), fill=LINE, width=1)
    T(d, (64, 170), "Top = highest priority. Use the arrows to move tasks.", 26, GRAY)

    y = 240
    for i, (title, est) in enumerate(TASKS):
        d.rounded_rectangle((64, y, 1172, y + 150), radius=14, fill=WHITE, outline=LINE, width=2)
        T(d, (92, y + 75), str(i + 1), 32, MUTED, bold=True, anchor="lm")
        T(d, (150, y + 75), title, 36, INK, anchor="lm")
        T(d, (960, y + 75), est, 28, GRAY, anchor="rm")
        up_enabled = i > 0
        down_enabled = i < len(TASKS) - 1
        for bx, direction, enabled in [(1016, "up", up_enabled), (1100, "down", down_enabled)]:
            d.rounded_rectangle(
                (bx, y + 39, bx + 72, y + 111),
                radius=10,
                fill=WHITE if enabled else "#F2F1EB",
                outline=LINE,
                width=2,
            )
            arrow(
                d,
                bx + 36,
                y + 75,
                direction,
                size=13,
                color=INK if enabled else "#BDBBB2",
                width=4,
            )
        y += 168

    T(d, (618, 1400), "Changes save automatically", 24, MUTED, anchor="mm")
    primary_button(d, (64, 1470, 1172, 1566), "Done", size=34)

    img.save(OUT / "04-reorder-mode.png")


def landscape_list():
    w, h = LS
    img, d = paper(w, h)

    T(d, (64, 40), "7:42", 28, GRAY)
    battery(d, 1504, 38)
    T(d, (1488, 52), "82%", 24, GRAY, anchor="rm")

    T(d, (64, 96), "Today", 72, INK, bold=True)
    T(d, (64, 190), "Friday, 18 December", 30, GRAY)
    close_x(d, 1476, 112)
    kebab(d, 1584, 94)

    T(d, (1584, 154), "5 open  ·  2h 50m", 30, GRAY, anchor="ra")
    T(d, (1584, 200), "2 of 7 done", 26, GRAY, anchor="ra")
    d.rounded_rectangle((1100, 238, 1584, 246), radius=4, fill=LIGHT)
    d.rounded_rectangle((1100, 238, 1100 + int(484 * 2 / 7), 246), radius=4, fill=INK)

    y = 300
    for title, est in TASKS:
        checkbox(d, 64, y + 38, 44)
        T(d, (132, y + 60), title, 38, INK, anchor="lm")
        estimate_pill(d, 1440, y + 34, est, w=144)
        d.line((64, y + 119, 1584, y + 119), fill=LINE, width=1)
        y += 120

    checkbox(d, 64, y + 26, 36, checked=True)
    T(d, (132, y + 46), "Completed (2)", 32, GRAY, anchor="lm")
    chevron(d, 1558, y + 46, "down")
    d.line((64, y + 92, 1584, y + 92), fill=LINE, width=1)
    T(d, (64, y + 130), "Tap a task to edit  ·  tap the box to complete", 24, MUTED)

    d.line((64, 1080, 1584, 1080), fill=LINE, width=1)
    primary_button(d, (64, 1108, 764, 1204), "Add task", size=34, icon="plus")
    outline_button(d, (788, 1108, 1168, 1204), "Reorder", size=28, icon="reorder")
    outline_button(d, (1192, 1108, 1584, 1204), "Sleep", size=28, icon="moon")

    img.save(OUT / "05-todo-list-landscape.png")


def title_entry():
    """KOReader's InputDialog + keyboard, shown first when adding a task."""
    w, h = PW
    img, d = paper(w, h)

    # dialog at the top
    d.rounded_rectangle((40, 60, 1196, 520), radius=16, fill=WHITE, outline=INK, width=3)
    T(d, (80, 112), "Task", 36, INK, bold=True, anchor="lm")
    d.line((40, 160, 1196, 160), fill=LINE, width=2)
    d.rounded_rectangle((80, 196, 1156, 316), radius=10, fill=WHITE, outline=INK, width=2)
    text = "Call the dentist"
    T(d, (108, 256), text, 42, INK, anchor="lm")
    tw = d.textlength(text, font=F(42))
    d.line((108 + tw + 5, 228, 108 + tw + 5, 284), fill=INK, width=3)
    d.line((40, 400, 1196, 400), fill=LINE, width=2)
    d.line((618, 400, 618, 520), fill=LINE, width=2)
    T(d, (329, 460), "Cancel", 34, INK, anchor="mm")
    T(d, (907, 460), "OK", 34, INK, bold=True, anchor="mm")

    # keyboard
    kb_top = 1000
    d.rectangle((0, kb_top - 20, w, h), fill=LIGHT)
    rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    key_h, gap = 130, 14
    kw = (w - 40 - gap * 11) / 10
    y = kb_top

    def key(x0, y0, x1, y1):
        d.rounded_rectangle((x0, y0, x1, y1), radius=12, fill=WHITE, outline=LINE, width=2)

    for ri, row in enumerate(rows):
        n = len(row)
        wide = kw * 1.5 + gap * 0.5 if ri == 2 else 0
        total = n * kw + (n - 1) * gap + (2 * (wide + gap) if ri == 2 else 0)
        x = (w - total) / 2
        if ri == 2:
            key(x, y, x + wide, y + key_h)  # shift
            cx, cy = x + wide / 2, y + key_h / 2
            d.polygon([(cx, cy - 20), (cx + 22, cy + 2), (cx + 9, cy + 2), (cx + 9, cy + 20),
                       (cx - 9, cy + 20), (cx - 9, cy + 2), (cx - 22, cy + 2)], outline=INK, width=3)
            x += wide + gap
        for ch in row:
            key(x, y, x + kw, y + key_h)
            T(d, (x + kw / 2, y + key_h / 2), ch, 44, INK, anchor="mm")
            x += kw + gap
        if ri == 2:
            key(x, y, x + wide, y + key_h)  # backspace
            cx, cy = x + wide / 2, y + key_h / 2
            d.polygon([(cx - 26, cy), (cx - 8, cy - 20), (cx + 26, cy - 20), (cx + 26, cy + 20), (cx - 8, cy + 20)],
                      outline=INK, width=3)
            d.line([(cx - 2, cy - 9), (cx + 14, cy + 9)], fill=INK, width=3)
            d.line([(cx - 2, cy + 9), (cx + 14, cy - 9)], fill=INK, width=3)
        y += key_h + gap
    key(34, y, 250, y + key_h)
    T(d, (142, y + key_h / 2), "?123", 34, INK, anchor="mm")
    key(264, y, 972, y + key_h)
    key(986, y, 1202, y + key_h)  # enter
    cx, cy = 1094, y + key_h / 2
    d.line([(cx + 22, cy - 22), (cx + 22, cy), (cx - 22, cy)], fill=INK, width=4, joint="curve")
    d.line([(cx - 8, cy - 14), (cx - 22, cy), (cx - 8, cy + 14)], fill=INK, width=4, joint="curve")

    img.save(OUT / "09-title-entry.png")


def contact_sheet():
    """All screens on one dark page for quick review."""
    canvas_w, canvas_h = 1960, 2170
    sheet = Image.new("RGB", (canvas_w, canvas_h), "#1C1C1A")
    d = ImageDraw.Draw(sheet)

    T(d, (90, 58), "kindle-todoer", 50, "#F4F2EA", bold=True)
    T(
        d,
        (90, 122),
        "E-ink UI mockups  ·  Kindle Paperwhite 5  ·  portrait dashboard, portrait and landscape editing",
        25,
        "#A9A79D",
    )

    def place(path, x, y, w, h, label):
        thumb = Image.open(OUT / path).convert("RGB")
        thumb = thumb.resize((w, h), Image.Resampling.LANCZOS)
        sheet.paste(thumb, (x, y))
        d.rectangle((x - 1, y - 1, x + w, y + h), outline="#3A3A36", width=1)
        T(d, (x, y - 30), label, 22, "#D5D2C8")

    tw, th = 400, 533
    xs = [90, 540, 990, 1440]
    rows = [230, 853, 1476]
    grid = [
        ("01-todo-list.png", "01 · Editable list"),
        ("07-completed-expanded.png", "02 · Completed section open"),
        ("06-menu.png", "03 · Overflow menu"),
        ("03-edit-task.png", "04 · Edit task"),
        ("08-new-task.png", "05 · New task"),
        ("09-title-entry.png", "06 · Title entry"),
        ("04-reorder-mode.png", "07 · Reorder mode"),
        ("02-sleep-dashboard.png", "08 · Sleep dashboard"),
    ]
    for i, (path, label) in enumerate(grid):
        place(path, xs[i % 4], rows[i // 4], tw, th, label)

    place("05-todo-list-landscape.png", 90, rows[2], 711, th, "09 · Landscape list")

    T(d, (880, 1506), "INTERACTION", 24, "#D5D2C8", bold=True)
    notes = [
        "Tap the box → complete (Undo toast)",
        "Tap the row → edit",
        "Menu → rotate, clear completed",
        "Swipe → turn pages of long lists",
        "Reorder → arrows, autosave",
        "Sleep → portrait dashboard",
    ]
    for i, line in enumerate(notes):
        T(d, (880, 1554 + i * 40), "·  " + line, 22, "#A9A79D")

    T(d, (1440, 1506), "V1 SCOPE", 24, "#D5D2C8", bold=True)
    scope = [
        "Daily rollover",
        "25 / 30 / 60 + custom",
        "Local JSON, no sync",
        "Public release, AGPL-3.0",
    ]
    for i, line in enumerate(scope):
        T(d, (1440, 1554 + i * 40), "·  " + line, 22, "#A9A79D")

    T(d, (90, 2070), "Portrait dashboard  ·  landscape editing  ·  daily rollover  ·  25/30/60 min estimates", 22, "#A9A79D")
    T(d, (90, 2110), "Target: firmware 5.16.2.1.1 (4097470002)  ·  KOReader 2026.07.1  ·  Todo 0.1.0", 22, "#A9A79D")

    sheet.save(OUT / "contact-sheet.png")


if __name__ == "__main__":
    portrait_list()
    portrait_list("06-menu.png", menu=True)
    portrait_list("07-completed-expanded.png", expanded=True)
    sleep_dashboard()
    edit_task()
    edit_task("08-new-task.png", add=True)
    title_entry()
    reorder_mode()
    landscape_list()
    contact_sheet()
    print("Rendered:")
    for path in sorted(OUT.glob("*.png")):
        print(f"  {path.name}  {Image.open(path).size}")
