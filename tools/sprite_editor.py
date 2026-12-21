"""Z-Police figure editor: the humans' and monsters' graphics, sprites/*.json,
and their 56 colours, sprites/palette.json (tools/spritefile.py has the
format).

    python tools/sprite_editor.py [zombie|fast_zombie|ghoul|ghost|banshee|human|lich|devil]

On the left: the figure, its purposes (what the game draws it doing: a
zombie walking towards the camera, side on or away; a human waving or
running to the VTOL; ...), the purpose's frames (played in turn) and every
size the game draws the frame at, one to every row from GFX_MIN_H to
GFX_MAX_H (and any drawn size taller), each with the distance it's drawn at.
A size is either drawn by hand (a level of detail in the file) or generated:
the build makes it from the drawn size for its distance (the next larger, as
a rule), and the editor shows it as the build will make it.  Painting on a
generated size draws it by hand from then on, starting from what was
generated; Size > Back to generated forgets a drawn one.  In the middle the
size's pixels, enlarged; on the right the colours, the tools and a preview,
at the game's size and twice it, playing the frames.

    Left button     paint the left colour      Right button   the right one
    Ctrl+click      pick up the pixel's colour (as the left colour)
    Ctrl+Z          undo                       Ctrl+S         save

Tools: Pencil, Fill (the area of the clicked colour, joined side to side),
Line.  Colour 0 (top left) is transparent.  Edit colour... (or double-click
a swatch) sets a colour's r, g, b (0..7 each): the same colours are in every
city's palette (entries 192-247).

Colours shown (the buttons on the right, or the View menu): normal, or a
vision mode's (night vision green or monochrome, thermal), as the game shows
the figures in it: the mode's palette recolours each colour (the figures'
pixels are the same in every mode).  Edit colour sets the colour for the
mode shown.  Two figures meant to look different in a vision mode need
colours of their own (File > Check lists the shared ones); an outline that
shows in a mode is a second colour, the same in normal view (the ghost's two
whites: in thermal one is its white outline, the other its red body).

Frame menu: add, duplicate, delete, move.  Size menu: draw this size by
hand, back to generated (one size, or every size but the largest in every
frame of the purpose), add a drawn size of any width and height, resize a
drawn size (it moves to its new height), set a drawn size's min_z (blank:
automatic, the distance of its height).  Edit: mirror, flip, shift, clear,
copy the previous frame's size, onion skin (the previous frame faintly under
this one).

Save (Ctrl+S) checks the figure (spritefile.problems) and writes its file
and the colours; build.bat (gengraphics.py) then makes ZPDATA/SPRITES.ZPG.

The devil, the final boss (sprites/devil.json, last in the list), is edited
the same way, but it has one size a frame, DEVIL_W x DEVIL_SRC_H (64 x 128):
the game scales it to its size as it draws it, so there are no generated
sizes and the Size menu doesn't apply.  Two frames a purpose (its legs).
Colour DEVIL_EYE_COLOUR (23) is its eyes: the game draws them in their own
colour, glowing black to blue as it charges its lightning (white in night
vision, red in thermal); they're shown fully charged.  Colours 2, 21, 12
and 13 are its own (spritefile.DEVIL_COLOURS: its palette entries 188-191,
sprites/devil_palette.json): with the devil chosen they show, and Edit
colour sets, its own colours in each mode, not the other figures'.  Its
checks are spritefile.devil_problems; build.bat makes ZPDATA/DEVIL.ZPB from
it.
"""
import copy
import os
import sys
import tkinter as tk
from tkinter import messagebox, simpledialog

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import spritefile as sf

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SWATCH = 22
PREVIEW_MS = 200                        # a preview frame (4 game frames at 20 fps)
FRAMES_SHOWN = 4                        # frames side by side in the editor, at most
PANEL_GAP = 12                          # (pixels between them)
PANEL_TOP = 16                          # (their labels above them)


NAMES = sf.FIGURE_NAMES + [sf.DEVIL]   # (the devil: its own format, last)


def is_devil(f):
    return f == sf.DEVIL


def fig_path(f):
    return sf.devil_path() if is_devil(f) else sf.figure_path(f)


def fig_height(f):
    return sf.DEVIL_H if is_devil(f) else sf.figure_height(f)


def fig_anims(f):
    return sf.DEVIL_ANIMS if is_devil(f) else sf.figure_anims(f)


def fig_problems(f, d):
    return sf.devil_problems(d) if is_devil(f) else sf.problems(f, d)


VIEW_MODES = [("normal", "Normal"), ("NVG", "Night vision green"),
              ("NVM", "Night vision mono"), ("THM", "Thermal")]


def hex_rgb(c):
    return "#%02x%02x%02x" % tuple(round(v * 255 / 7) for v in c)


def blend(c, bg=(4, 4, 4), k=0.35):
    """c faded towards bg (the onion skin)."""
    return tuple(round(bg[i] + (c[i] - bg[i]) * k) for i in range(3))


class Editor:
    def __init__(self, root, fig=None):
        self.root = root
        self.zoom = 14
        self.figs = {}                  # name -> data (as loaded / edited)
        self.dirty = set()              # names changed since saved
        self.pal_dirty = False
        self.undo = []
        self.fig = None
        self.anim = None
        self.frame = 0
        self.view0 = 0                          # the first frame shown
        self.panels = []                        # (frame, x, w, h) of each shown
        self.size = 16                  # the size (rows) shown
        self.left, self.right = 1, 0    # colours of the two buttons
        self.tool = tk.StringVar(value="pencil")
        self.onion = tk.BooleanVar(value=False)
        self.grid = tk.BooleanVar(value=True)
        self.playing = tk.BooleanVar(value=True)
        self.stroke = None
        self.line0 = None
        self.pframe = 0
        try:
            self.pal = sf.load_palette()
        except (OSError, ValueError) as e:
            messagebox.showerror("Colours", f"{e}\n\nRun gengraphics.py (build.bat) to make them.")
            self.pal = [(0, 0, 0)] * sf.COLOURS
        try:
            self.vision = sf.load_vision()
        except (OSError, ValueError) as e:
            messagebox.showerror("Vision colours", str(e))
            self.vision = sf.default_vision(self.pal)
        self.view_mode = tk.StringVar(value="normal")
        try:
            self.devil_pal = sf.load_devil_palette()
        except (OSError, ValueError) as e:
            messagebox.showerror("The devil's colours", str(e))
            self.devil_pal = sf.load_devil_palette(path="")
        self.dpal_dirty = False
        for f in NAMES:
            p = fig_path(f)
            try:
                self.figs[f] = sf.load(p)
            except (OSError, ValueError):
                self.figs[f] = {"name": f, "height": fig_height(f), "anims": {}}
        self.build_ui()
        self.select_fig(fig if fig in self.figs else NAMES[0])
        self.root.after(PREVIEW_MS, self.tick)

    # ------------------------------------------------------------------ UI
    def build_ui(self):
        r = self.root
        mb = tk.Menu(r)
        fm = tk.Menu(mb, tearoff=0)
        fm.add_command(label="Save", command=self.cmd_save, accelerator="Ctrl+S")
        fm.add_command(label="Reload this figure", command=self.cmd_reload)
        fm.add_command(label="Check", command=self.cmd_check)
        fm.add_separator()
        fm.add_command(label="Quit", command=self.cmd_quit)
        mb.add_cascade(label="File", menu=fm)
        em = tk.Menu(mb, tearoff=0)
        em.add_command(label="Undo", command=self.cmd_undo, accelerator="Ctrl+Z")
        em.add_separator()
        em.add_command(label="Mirror left-right", command=lambda: self.edit(sf.mirror))
        em.add_command(label="Flip top-bottom", command=lambda: self.edit(lambda p: p[::-1]))
        for name, dx, dy in (("left", -1, 0), ("right", 1, 0), ("up", 0, -1), ("down", 0, 1)):
            em.add_command(label=f"Shift {name}", command=lambda dx=dx, dy=dy: self.edit(
                lambda p, dx=dx, dy=dy: self.shift(p, dx, dy)))
        em.add_command(label="Clear", command=lambda: self.edit(lambda p: [[0] * len(p[0]) for _ in p]))
        em.add_command(label="Copy the previous frame's size", command=self.cmd_copy_prev)
        em.add_separator()
        em.add_command(label="Edit colour...", command=lambda: self.edit_colour(self.left))
        mb.add_cascade(label="Edit", menu=em)
        frm = tk.Menu(mb, tearoff=0)
        frm.add_command(label="Add a blank frame", command=self.cmd_frame_add)
        frm.add_command(label="Duplicate this frame", command=self.cmd_frame_dup)
        frm.add_command(label="Delete this frame", command=self.cmd_frame_del)
        frm.add_command(label="Move earlier", command=lambda: self.cmd_frame_move(-1))
        frm.add_command(label="Move later", command=lambda: self.cmd_frame_move(1))
        mb.add_cascade(label="Frame", menu=frm)
        lm = tk.Menu(mb, tearoff=0)
        lm.add_command(label="Draw this size by hand (from what's shown)", command=self.cmd_pin)
        lm.add_command(label="Back to generated", command=self.cmd_unpin)
        lm.add_separator()
        lm.add_command(label="Add a drawn size...", command=self.cmd_lod_add)
        lm.add_command(label="Resize this drawn size...", command=self.cmd_lod_resize)
        lm.add_command(label="Set min_z...", command=self.cmd_lod_minz)
        lm.add_separator()
        lm.add_command(label="Back to generated: every size but the largest, every frame",
                       command=self.cmd_unpin_all)
        mb.add_cascade(label="Size", menu=lm)
        vm = tk.Menu(mb, tearoff=0)
        for z in (4, 8, 14, 20):
            vm.add_command(label=f"{z} pixels a pixel", command=lambda z=z: self.set_zoom(z))
        vm.add_checkbutton(label="Grid", variable=self.grid, command=self.redraw)
        vm.add_checkbutton(label="Onion skin (previous frame)", variable=self.onion, command=self.redraw)
        vm.add_checkbutton(label="Play the preview", variable=self.playing)
        vm.add_separator()
        for val, name in VIEW_MODES:
            vm.add_radiobutton(label=f"Colours: {name}", variable=self.view_mode, value=val,
                               command=self.redraw)
        mb.add_cascade(label="View", menu=vm)
        r.config(menu=mb)
        r.bind("<Control-s>", lambda e: self.cmd_save())
        r.bind("<Control-z>", lambda e: self.cmd_undo())
        r.protocol("WM_DELETE_WINDOW", self.cmd_quit)

        left = tk.Frame(r, padx=6, pady=6)
        left.pack(side=tk.LEFT, fill=tk.Y)
        tk.Label(left, text="Figure").pack(anchor=tk.W)
        self.figlist = tk.Listbox(left, height=len(NAMES), exportselection=False, width=24)
        for f in NAMES:
            self.figlist.insert(tk.END, f"{f} ({fig_height(f)} units high)")
        self.figlist.pack(anchor=tk.W)
        self.figlist.bind("<<ListboxSelect>>", lambda e: self.on_list(self.figlist, self.select_fig_i))
        tk.Label(left, text="Purpose").pack(anchor=tk.W, pady=(8, 0))
        self.animlist = tk.Listbox(left, height=5, exportselection=False, width=24)
        self.animlist.pack(anchor=tk.W)
        self.animlist.bind("<<ListboxSelect>>", lambda e: self.on_list(self.animlist, self.select_anim_i))
        self.animdesc = tk.Label(left, text="", wraplength=180, justify=tk.LEFT, fg="#404040")
        self.animdesc.pack(anchor=tk.W)
        tk.Label(left, text="Frame").pack(anchor=tk.W, pady=(8, 0))
        self.framelist = tk.Listbox(left, height=6, exportselection=False, width=24)
        self.framelist.pack(anchor=tk.W)
        self.framelist.bind("<<ListboxSelect>>", lambda e: self.on_list(self.framelist, self.select_frame))
        tk.Label(left, text="Size (rows, distance: drawn or generated)").pack(anchor=tk.W, pady=(8, 0))
        sz = tk.Frame(left)
        sz.pack(anchor=tk.W, fill=tk.Y, expand=True)
        self.lodlist = tk.Listbox(sz, height=16, exportselection=False, width=34,
                                  font=("Courier", 9))
        sb = tk.Scrollbar(sz, command=self.lodlist.yview)
        self.lodlist.config(yscrollcommand=sb.set)
        self.lodlist.pack(side=tk.LEFT, fill=tk.Y, expand=True)
        sb.pack(side=tk.LEFT, fill=tk.Y)
        self.lodlist.bind("<<ListboxSelect>>", lambda e: self.on_list(self.lodlist, self.select_size_i))

        mid = tk.Frame(r, padx=6, pady=6)
        mid.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)
        self.canvas = tk.Canvas(mid, bg="#202020", highlightthickness=0, width=600, height=600)
        self.canvas.pack(fill=tk.BOTH, expand=True)
        for b in ("<Button-1>", "<B1-Motion>", "<ButtonRelease-1>",
                  "<Button-3>", "<B3-Motion>", "<ButtonRelease-3>"):
            self.canvas.bind(b, self.on_mouse)
        self.status = tk.Label(mid, text="", anchor=tk.W)
        self.status.pack(fill=tk.X)

        right = tk.Frame(r, padx=6, pady=6)
        right.pack(side=tk.LEFT, fill=tk.Y)
        tk.Label(right, text="Colours (0: transparent)").pack(anchor=tk.W)
        self.pcanvas = tk.Canvas(right, width=8 * (SWATCH + 4), height=7 * (SWATCH + 4),
                                 highlightthickness=0)
        self.pcanvas.pack(anchor=tk.W)
        self.pcanvas.bind("<Button-1>", lambda e: self.on_swatch(e, "left"))
        self.pcanvas.bind("<Button-3>", lambda e: self.on_swatch(e, "right"))
        self.pcanvas.bind("<Double-Button-1>", self.on_swatch_edit)
        self.pick_label = tk.Label(right, text="", justify=tk.LEFT)
        self.pick_label.pack(anchor=tk.W)
        tk.Button(right, text="Edit colour...", command=lambda: self.edit_colour(self.left)).pack(anchor=tk.W)
        tk.Label(right, text="Colours shown (vision mode)").pack(anchor=tk.W, pady=(8, 0))
        vb = tk.Frame(right)
        vb.pack(anchor=tk.W)
        for k, (val, name) in enumerate(VIEW_MODES):
            tk.Radiobutton(vb, text=name, variable=self.view_mode, value=val, indicatoron=False,
                           width=17, command=self.redraw).grid(row=k // 2, column=k % 2, sticky=tk.W)
        tk.Label(right, text="Tool").pack(anchor=tk.W, pady=(8, 0))
        for name, val in (("Pencil", "pencil"), ("Fill", "fill"), ("Line", "line")):
            tk.Radiobutton(right, text=name, variable=self.tool, value=val).pack(anchor=tk.W)
        tk.Label(right, text="Preview (game size, x2)").pack(anchor=tk.W, pady=(8, 0))
        self.preview = tk.Canvas(right, width=200, height=170, bg="#606060", highlightthickness=0)
        self.preview.pack(anchor=tk.W)

    def on_list(self, lb, fn):
        sel = lb.curselection()
        if sel:
            fn(sel[0])

    def say(self, text):
        self.status.config(text=text)

    def set_title(self):
        star = "*" if (self.fig in self.dirty or self.pal_dirty or self.dpal_dirty) else ""
        self.root.title(f"Z-Police figures - {self.fig}{star}")

    def cols(self):
        """The colours shown: the normal ones, or a vision mode's; for the
        devil, its own colours (and its eyes fully charged) where it has
        them"""
        m = self.view_mode.get()
        cols = self.pal if m == "normal" else self.vision[m]
        if not is_devil(self.fig):
            return cols
        cols = list(cols)
        for fc, entry in sf.DEVIL_COLOURS.items():
            cols[fc] = sf.DEVIL_EYE_SHOWN[m] if entry == sf.DEVIL_EYE_ENTRY else self.devil_pal[entry][m]
        return cols

    def mode_name(self):
        return dict(VIEW_MODES)[self.view_mode.get()]

    def set_zoom(self, z):
        self.zoom = z
        self.redraw()

    # ------------------------------------------------------------ selection
    def data(self):
        return self.figs[self.fig]

    def frames(self):
        an = self.data()["anims"].setdefault(self.anim, {"frames": []})
        return an["frames"]

    def lods(self, fi=None):
        return self.frames()[self.frame if fi is None else fi]["lods"]

    def sizes(self, fi=None):
        """Every size listed for frame fi: the game's, and any drawn size
        taller, tallest first."""
        if is_devil(self.fig):                  # (one size: the game scales it)
            return [sf.DEVIL_SRC_H]
        hs = set(range(sf.GFX_MIN_H, sf.GFX_MAX_H + 1))
        hs |= {sf.lod_size(l)[1] for l in self.lods(fi)}
        return sorted(hs, reverse=True)

    def drawn(self, h, fi=None):
        """Frame fi's level drawn h rows high, or None (generated)."""
        return next((l for l in self.lods(fi) if sf.lod_size(l)[1] == h), None)

    def frame_zs(self, fi):
        return sf.min_zs({"height": self.data()["height"],
                          "anims": {self.anim: {"frames": self.frames()}}})[self.anim][fi]

    def source(self, h, fi=None):
        """The drawn level a generated size h is made from (sf.sized's)."""
        fi = self.frame if fi is None else fi
        z = sf.auto_min_z(self.data()["height"], h)
        zs = self.frame_zs(fi)
        k = max(((m, k) for k, m in enumerate(zs) if m <= z), default=(0, 0))[1]
        return self.lods(fi)[k]

    def view_px(self, h=None, fi=None):
        """Frame fi's pixels at size h, as the game draws them."""
        fi = self.frame if fi is None else fi
        h = self.size if h is None else h
        lod = self.drawn(h, fi)
        if lod is None:
            lod = sf.sized(self.lods(fi), self.frame_zs(fi), self.data()["height"], h)
        return sf.pixels(lod)

    def cur_lod(self):
        """The level drawn at the size shown, or None (generated)."""
        fr = self.frames()
        if not fr or not fr[self.frame]["lods"]:
            return None
        return self.drawn(self.size)

    def normalise(self, fi=None):
        """Frame fi's levels tallest first, the first drawn from 0, any other
        left at 0 back to automatic."""
        lods = self.lods(fi)
        lods.sort(key=lambda l: -sf.lod_size(l)[1])
        for k, l in enumerate(lods):
            if k == 0:
                l["min_z"] = 0
            elif l.get("min_z") == 0:
                l["min_z"] = None

    def pin(self):
        """The size shown drawn by hand from now on, from its pixels as shown:
        its level (the one there already, if it is drawn)."""
        lod = self.cur_lod()
        if lod is not None:
            return lod
        lod = {"min_z": None, **sf.from_pixels(self.view_px())}
        self.lods().append(lod)
        self.normalise()
        self.changed()
        return lod

    def select_fig_i(self, i):
        self.select_fig(NAMES[i])

    def select_fig(self, f):
        self.fig = f
        if is_devil(f) and self.zoom > 5:       # (64 x 128: smaller)
            self.zoom = 4
        elif not is_devil(f) and self.zoom < 8:
            self.zoom = 14
        self.figlist.selection_clear(0, tk.END)
        self.figlist.selection_set(NAMES.index(f))
        self.animlist.delete(0, tk.END)
        for a, _ in fig_anims(f):
            n = len(self.data()["anims"].get(a, {}).get("frames", []))
            self.animlist.insert(tk.END, f"{a} ({n} frames)")
        self.select_anim_i(0)
        self.set_title()

    def select_anim_i(self, i):
        a, desc = fig_anims(self.fig)[i]
        self.anim = a
        self.animlist.selection_clear(0, tk.END)
        self.animlist.selection_set(i)
        self.animdesc.config(text=desc)
        if not self.frames():
            size = (sf.DEVIL_W, sf.DEVIL_SRC_H) if is_devil(self.fig) else (8, 16)
            self.frames().append({"lods": [sf.new_lod(*size, 0)]})
        self.frame = min(self.frame, len(self.frames()) - 1)
        self.refresh_frames()
        self.select_frame(self.frame)

    def refresh_frames(self):
        self.framelist.delete(0, tk.END)
        for k, fr in enumerate(self.frames()):
            w, h = sf.lod_size(fr["lods"][0]) if fr["lods"] else (0, 0)
            n = len(fr["lods"])
            self.framelist.insert(tk.END, f"frame {k + 1}: {n} drawn, largest {w}x{h}")

    def select_frame(self, k):
        self.frame = k
        self.framelist.selection_clear(0, tk.END)
        self.framelist.selection_set(k)
        self.refresh_lods()
        self.select_size(self.size)

    def distance(self, h):
        """Where the game draws size h, in metres (12.8 world units a metre):
        its projected height rounds to h.  GFX_MAX_H from there in."""
        if is_devil(self.fig):
            return "any: scaled"
        H = self.data()["height"] * sf.PROJ / 12.8
        if h > sf.GFX_MAX_H:
            return "not drawn: a source"
        far = f"{H / (h - 0.5):.1f}" if h > 0.5 else "-"
        if h == sf.GFX_MAX_H:
            return f"{far} m in"
        if h == sf.GFX_MIN_H:                   # (to where figures stop being drawn)
            return f"{H / (h + 0.5):.1f} m out"
        return f"{H / (h + 0.5):.1f}-{far} m"

    def refresh_lods(self):
        self.lodlist.delete(0, tk.END)
        for h in self.sizes():
            lod = self.drawn(h)
            if lod is not None:
                w = sf.lod_size(lod)[0]
                kind = "DRAWN"
            else:
                w = len(self.view_px(h)[0])
                kind = f"from {sf.lod_size(self.source(h))[1]}"
            self.lodlist.insert(tk.END, f"{h:2} {w:2}x{h:<2} {self.distance(h):>14} {kind}")
            if lod is not None:
                self.lodlist.itemconfig(tk.END, fg="#0000c0")

    def select_size_i(self, i):
        self.select_size(self.sizes()[i])

    def select_size(self, h):
        hs = self.sizes()
        if h not in hs:
            h = min(hs, key=lambda v: abs(v - h))
        self.size = h
        i = hs.index(h)
        self.lodlist.selection_clear(0, tk.END)
        self.lodlist.selection_set(i)
        self.lodlist.see(i)
        self.redraw()

    # -------------------------------------------------------------- drawing
    def shown(self):
        """The frames side by side: up to FRAMES_SHOWN, the selected among them."""
        n = len(self.frames())
        if self.frame < self.view0:
            self.view0 = self.frame
        elif self.frame >= self.view0 + FRAMES_SHOWN:
            self.view0 = self.frame - FRAMES_SHOWN + 1
        self.view0 = max(0, min(self.view0, n - FRAMES_SHOWN))
        return list(range(self.view0, min(n, self.view0 + FRAMES_SHOWN)))

    def redraw(self):
        c = self.canvas
        c.delete("all")
        self.panels = []
        if not self.frames() or not self.lods():
            return
        z = self.zoom
        cols = self.cols()
        grid = "#303030" if self.grid.get() and z >= 8 else ""
        x0, hmax = 0, 0
        for fi in self.shown():
            if not self.lods(fi):
                continue
            px = self.view_px(fi=fi)
            h, w = len(px), len(px[0])
            onion = None
            if self.onion.get() and fi > 0:
                prev = self.view_px(fi=fi - 1)
                if (len(prev), len(prev[0])) == (h, w):
                    onion = prev
            y0 = PANEL_TOP
            for y in range(h):
                for x in range(w):
                    v = px[y][x]
                    if v:
                        fill = hex_rgb(cols[v])
                    elif onion and onion[y][x]:
                        fill = hex_rgb(blend(cols[onion[y][x]]))
                    else:
                        fill = "#505050" if (x + y) % 2 else "#585858"
                    c.create_rectangle(x0 + x * z, y0 + y * z, x0 + (x + 1) * z, y0 + (y + 1) * z,
                                       fill=fill, outline=grid)
            sel = fi == self.frame
            c.create_rectangle(x0 - 2, y0 - 2, x0 + w * z + 1, y0 + h * z + 1,
                               outline="yellow" if sel else "#404040", width=2)
            drawn = self.drawn(self.size, fi) is not None or is_devil(self.fig)
            c.create_text(x0, 1, anchor=tk.NW, fill="yellow" if sel else "#c0c0c0",
                          text=f"frame {fi + 1}" + ("" if drawn else " (generated)"))
            c.create_line(x0 + w * z / 2, y0 + h * z, x0 + w * z / 2, y0 + h * z + 8, fill="yellow")
            self.panels.append((fi, x0, w, h))
            x0 += w * z + PANEL_GAP
            hmax = max(hmax, h)
        lod = self.cur_lod()
        h, w = len(self.view_px()), len(self.view_px()[0])
        if lod is not None:
            how = "drawn by hand"
        else:
            how = (f"generated from the {sf.lod_size(self.source(h))[1]}-row drawing: "
                   "painting draws it by hand")
        if is_devil(self.fig):
            how = (f"the game scales it to its size.  Colour {sf.DEVIL_EYE_COLOUR}: its eyes "
                   "(they glow black to blue in the game)")
        n = len(self.frames())
        more = f"  Frames {self.view0 + 1}-{self.view0 + len(self.panels)} of {n}." if n > FRAMES_SHOWN else ""
        ty = PANEL_TOP + hmax * z + 10
        c.create_text(4, ty, anchor=tk.NW, fill="#c0c0c0",
                      text=f"Frame {self.frame + 1} (yellow), {w}x{h}, {self.distance(h)}: {how}.{more}\n"
                           "Click any frame to edit it.  The bottom centre (yellow) stands on the figure's feet.")
        c.config(width=max(600, x0), height=max(600, ty + 40))
        self.draw_palette()
        self.draw_preview()

    def draw_palette(self):
        pc = self.pcanvas
        pc.delete("all")
        for i, col in enumerate(self.cols()):
            x, y = (i % 8) * (SWATCH + 4) + 2, (i // 8) * (SWATCH + 4) + 2
            if i == 0:
                pc.create_rectangle(x, y, x + SWATCH, y + SWATCH, fill="#808080")
                pc.create_line(x, y, x + SWATCH, y + SWATCH, fill="red", width=2)
            else:
                pc.create_rectangle(x, y, x + SWATCH, y + SWATCH, fill=hex_rgb(col))
            if i == self.left:
                pc.create_rectangle(x - 2, y - 2, x + SWATCH + 2, y + SWATCH + 2, outline="yellow", width=2)
            if i == self.right:
                pc.create_rectangle(x - 1, y - 1, x + SWATCH + 1, y + SWATCH + 1, outline="cyan", width=1)
        self.pick_label.config(text=f"left: colour {self.left} (yellow)\nright: colour {self.right} (cyan)"
                                   f"\nshown: {self.mode_name()}")

    def draw_preview(self):
        pv = self.preview
        pv.delete("all")
        frames = self.frames()
        if not frames:
            return
        fi = self.pframe % len(frames)
        if not frames[fi]["lods"]:
            return
        cols = self.cols()
        px = self.view_px(fi=fi)
        w, h = len(px[0]), len(px)
        if is_devil(self.fig):                  # (half size, and its own)
            for p, ox in ((sf.shrink(px, w // 2, h // 2), 40), (px, 130)):
                for y, row in enumerate(p):
                    for x, v in enumerate(row):
                        if v:
                            X, Y = ox - len(p[0]) // 2 + x, 165 - len(p) + y
                            pv.create_rectangle(X, Y, X + 1, Y + 1, fill=hex_rgb(cols[v]), width=0)
            return
        for scale, ox in ((1, 30), (2, 100)):
            base = 160
            for y in range(h):
                for x in range(w):
                    v = px[y][x]
                    if v:
                        X, Y = ox - (w * scale) // 2 + x * scale, base - (h - y) * scale
                        pv.create_rectangle(X, Y, X + scale, Y + scale, fill=hex_rgb(cols[v]), width=0)

    def tick(self):
        if self.playing.get():
            self.pframe += 1
            self.draw_preview()
        self.root.after(PREVIEW_MS, self.tick)

    # -------------------------------------------------------------- editing
    def push_undo(self):
        self.undo.append((self.fig, self.anim, copy.deepcopy(self.frames()), self.frame, self.size))
        del self.undo[:-100]

    def changed(self):
        self.dirty.add(self.fig)
        self.set_title()

    def set_px(self, px):
        drawn = self.cur_lod() is not None
        lod = self.pin()
        lod["rows"] = sf.from_pixels(px)["rows"]
        self.changed()
        if not drawn:
            self.refresh_frames()
            self.framelist.selection_set(self.frame)
            self.refresh_lods()
            self.select_size(self.size)
        else:
            self.redraw()

    def cell(self, ev):
        """-> (frame, (x, y)) under the mouse, or (None, None)."""
        cx, cy = self.canvas.canvasx(ev.x), self.canvas.canvasy(ev.y) - PANEL_TOP
        for fi, x0, w, h in self.panels:
            x, y = int((cx - x0) // self.zoom), int(cy // self.zoom)
            if 0 <= x < w and 0 <= y < h and cx >= x0:
                return fi, (x, y)
        return None, None

    def on_mouse(self, ev):
        if not self.frames() or not self.lods():
            return
        t = ev.type.name                # (str() of it is the number on Python 3.11 on)
        btn_right = ev.num == 3 or (ev.state & 0x400)
        colour = self.right if btn_right else self.left
        fi, at = self.cell(ev)
        if t == "ButtonPress" and fi is not None and fi != self.frame:
            self.select_frame(fi)                       # (that frame to edit)
        elif fi != self.frame:
            at = None                                   # (a stroke stays in its frame)
        if t == "ButtonPress" and (ev.state & 0x4):     # Ctrl: pick up
            if at:
                v = self.view_px()[at[1]][at[0]]
                if btn_right:
                    self.right = v
                else:
                    self.left = v
                self.draw_palette()
            return
        tool = self.tool.get()
        if t == "ButtonPress":
            self.push_undo()
            if tool == "fill" and at:
                px = self.view_px()
                self.fill(px, at, colour)
                self.set_px(px)
            elif tool == "line":
                self.line0 = at
            elif at:
                self.paint(at, colour)
        elif t == "Motion" and tool == "pencil" and at:
            self.paint(at, colour)
        elif t == "ButtonRelease" and tool == "line" and self.line0 and at:
            px = self.view_px()
            for x, y in self.line_cells(self.line0, at):
                px[y][x] = colour
            self.line0 = None
            self.set_px(px)

    def paint(self, at, colour):
        px = self.view_px()
        if px[at[1]][at[0]] != colour:
            px[at[1]][at[0]] = colour
            self.set_px(px)

    @staticmethod
    def fill(px, at, colour):
        h, w = len(px), len(px[0])
        old = px[at[1]][at[0]]
        if old == colour:
            return
        todo = [at]
        while todo:
            x, y = todo.pop()
            if 0 <= x < w and 0 <= y < h and px[y][x] == old:
                px[y][x] = colour
                todo += [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)]

    @staticmethod
    def line_cells(a, b):
        (x0, y0), (x1, y1) = a, b
        n = max(abs(x1 - x0), abs(y1 - y0), 1)
        return {(round(x0 + (x1 - x0) * k / n), round(y0 + (y1 - y0) * k / n)) for k in range(n + 1)}

    @staticmethod
    def shift(px, dx, dy):
        h, w = len(px), len(px[0])
        return [[px[y - dy][x - dx] if 0 <= x - dx < w and 0 <= y - dy < h else 0
                 for x in range(w)] for y in range(h)]

    def edit(self, fn):
        if not self.frames() or not self.lods():
            return
        self.push_undo()
        self.set_px(fn(self.view_px()))

    def cmd_undo(self):
        if not self.undo:
            return self.say("nothing to undo")
        fig, anim, frames, fr, size = self.undo.pop()
        self.figs[fig]["anims"][anim]["frames"] = frames
        if fig != self.fig:
            self.select_fig(fig)
        self.anim = anim
        self.frame, self.size = min(fr, len(frames) - 1), size
        self.dirty.add(fig)
        self.select_anim_i([a for a, _ in sf.figure_anims(self.fig)].index(anim))
        self.say("undone")

    def cmd_copy_prev(self):
        if self.frame == 0:
            return self.say("this is the first frame")
        self.push_undo()
        self.set_px(self.view_px(fi=self.frame - 1))
        self.select_frame(self.frame)

    # ------------------------------------------------------------- colours
    def swatch_at(self, ev):
        i = (ev.y // (SWATCH + 4)) * 8 + ev.x // (SWATCH + 4)
        return i if 0 <= i < sf.COLOURS else None

    def on_swatch(self, ev, which):
        i = self.swatch_at(ev)
        if i is None:
            return
        setattr(self, which, i)
        self.draw_palette()

    def on_swatch_edit(self, ev):
        i = self.swatch_at(ev)
        if i is not None:
            self.edit_colour(i)

    def edit_colour(self, i):
        if i == 0:
            return messagebox.showinfo("Colour 0", "Colour 0 is transparent: it is never drawn.")
        own = sf.DEVIL_COLOURS.get(i) if is_devil(self.fig) else None
        if own == sf.DEVIL_EYE_ENTRY:
            return messagebox.showinfo(f"Colour {i}", "The devil's eyes: the game sets their colour as "
                                       "they charge, black to blue (white in night vision, red in "
                                       "thermal). Shown fully charged.")
        cols = self.cols()
        w = tk.Toplevel(self.root)
        w.title(f"Colour {i}: {self.mode_name()}" + (" (the devil's own)" if own else ""))
        w.transient(self.root)
        vs = []
        for j, name in enumerate("rgb"):
            tk.Label(w, text=name).grid(row=0, column=j)
            v = tk.IntVar(value=cols[i][j])
            tk.Spinbox(w, from_=0, to=7, width=3, textvariable=v).grid(row=1, column=j, padx=4)
            vs.append(v)
        sw = tk.Canvas(w, width=40, height=24, bg=hex_rgb(cols[i]))
        sw.grid(row=1, column=3, padx=6)

        def ok():
            try:
                c = tuple(max(0, min(7, int(v.get()))) for v in vs)
            except (tk.TclError, ValueError):
                return
            if sf.is_transparent(c):
                return messagebox.showerror("Transparent", f"{c} is Layer 2's transparent colour: "
                                            "it would never show.", parent=w)
            if own:                     # the devil's own colour, this mode's
                self.devil_pal[own][self.view_mode.get()] = c
                self.dpal_dirty = True
            else:
                cols[i] = c
                self.pal_dirty = True
            self.set_title()
            self.redraw()
            w.destroy()
        tk.Button(w, text="OK", command=ok).grid(row=2, column=0, columnspan=2, pady=6)
        tk.Button(w, text="Cancel", command=w.destroy).grid(row=2, column=2, columnspan=2)

    # -------------------------------------------------------- frames, levels
    def cmd_frame_add(self):
        self.push_undo()
        lods = self.frames()[self.frame]["lods"]
        self.frames().insert(self.frame + 1, {"lods": [
            {"min_z": l.get("min_z"), "rows": ["." * sf.lod_size(l)[0]] * sf.lod_size(l)[1]} for l in lods]})
        self.after_frames(self.frame + 1)

    def cmd_frame_dup(self):
        self.push_undo()
        self.frames().insert(self.frame + 1, copy.deepcopy(self.frames()[self.frame]))
        self.after_frames(self.frame + 1)

    def cmd_frame_del(self):
        if len(self.frames()) == 1:
            return self.say("a purpose needs a frame")
        self.push_undo()
        del self.frames()[self.frame]
        self.after_frames(min(self.frame, len(self.frames()) - 1))

    def cmd_frame_move(self, d):
        k = self.frame + d
        if not 0 <= k < len(self.frames()):
            return
        self.push_undo()
        f = self.frames()
        f[self.frame], f[k] = f[k], f[self.frame]
        self.after_frames(k)

    def after_frames(self, k):
        self.changed()
        self.refresh_frames()
        self.select_frame(k)
        self.select_fig_anim_counts()

    def select_fig_anim_counts(self):
        sel = self.animlist.curselection()
        for i, (a, _) in enumerate(fig_anims(self.fig)):
            n = len(self.data()["anims"].get(a, {}).get("frames", []))
            self.animlist.delete(i)
            self.animlist.insert(i, f"{a} ({n} frames)")
        if sel:
            self.animlist.selection_set(sel[0])

    def ask_size(self, title, w0, h0):
        s = simpledialog.askstring(title, "Width x height, pixels (e.g. 8x16):",
                                   initialvalue=f"{w0}x{h0}", parent=self.root)
        if not s:
            return None
        try:
            w, h = (int(v) for v in s.lower().replace(" ", "").split("x"))
        except ValueError:
            messagebox.showerror(title, "As width x height, e.g. 8x16")
            return None
        if not (1 <= w <= sf.MAX_W and 1 <= h <= sf.MAX_H):
            messagebox.showerror(title, f"1x1 to {sf.MAX_W}x{sf.MAX_H}")
            return None
        return w, h

    def ask_minz(self, initial):
        s = simpledialog.askstring("min_z", "The nearest distance (world units) to draw it from;\n"
                                   "blank: automatic (from the figure's height and this level's)",
                                   initialvalue="" if initial is None else str(initial), parent=self.root)
        if s is None:
            return False, None
        s = s.strip()
        if not s:
            return True, None
        try:
            return True, max(0, int(s))
        except ValueError:
            return False, None

    def no_sizes(self):
        """The devil: one size, no Size menu (True, and says so)"""
        if is_devil(self.fig):
            messagebox.showinfo("Size", f"The devil has one size, {sf.DEVIL_W}x{sf.DEVIL_SRC_H}: "
                                "the game scales it to its size as it draws it.")
            return True
        return False

    def after_sizes(self, h):
        self.changed()
        self.refresh_frames()
        self.framelist.selection_set(self.frame)
        self.refresh_lods()
        self.select_size(h)

    def cmd_pin(self):
        if self.no_sizes():
            return
        if self.cur_lod() is not None:
            return self.say(f"{self.size} rows is drawn by hand already")
        self.push_undo()
        self.pin()
        self.after_sizes(self.size)
        self.say(f"{self.size} rows: drawn by hand from now on")

    def cmd_unpin(self):
        if self.no_sizes():
            return
        lod = self.cur_lod()
        if lod is None:
            return self.say(f"{self.size} rows is generated already")
        lods = self.lods()
        if len(lods) == 1:
            return self.say("a frame needs one drawn size: the others are made from it")
        self.push_undo()
        lods.remove(lod)
        self.normalise()
        self.after_sizes(self.size)
        self.say(f"{self.size} rows: generated again")

    def cmd_unpin_all(self):
        if self.no_sizes():
            return
        if not messagebox.askyesno("Back to generated", "Every frame of this purpose: every "
                                   "drawn size but the largest forgotten, so the build makes "
                                   "them all from the largest?  Hand edits to them are lost."):
            return
        self.push_undo()
        for fi in range(len(self.frames())):
            self.normalise(fi)
            del self.lods(fi)[1:]
        self.after_sizes(self.size)

    def cmd_lod_add(self):
        if self.no_sizes():
            return
        w0, h0 = len(self.view_px()[0]), len(self.view_px())
        size = self.ask_size("Add a drawn size (blank)", w0, h0)
        if not size:
            return
        if self.drawn(size[1]) is not None:
            return messagebox.showerror("Add a drawn size", f"{size[1]} rows is drawn already")
        self.push_undo()
        self.lods().append(sf.new_lod(*size))
        self.normalise()
        self.after_sizes(size[1])

    def cmd_lod_resize(self):
        if self.no_sizes():
            return
        lod = self.cur_lod()
        if lod is None:
            return self.say("a generated size: draw it by hand first (Size menu)")
        w0, h0 = sf.lod_size(lod)
        size = self.ask_size("Resize this drawn size (the pixels kept, bottom centre)", w0, h0)
        if not size:
            return
        w, h = size
        if h != h0 and self.drawn(h) is not None:
            return messagebox.showerror("Resize", f"{h} rows is drawn already")
        px = sf.pixels(lod)
        ox, oy = (w - w0) // 2, h - h0           # keep the feet where they are
        out = [[0] * w for _ in range(h)]
        for y in range(h0):
            for x in range(w0):
                if 0 <= x + ox < w and 0 <= y + oy < h:
                    out[y + oy][x + ox] = px[y][x]
        self.push_undo()
        lod["rows"] = sf.from_pixels(out)["rows"]
        self.normalise()
        self.after_sizes(h)

    def cmd_lod_minz(self):
        if self.no_sizes():
            return
        lod = self.cur_lod()
        if lod is None:
            return self.say("a generated size: draw it by hand first (Size menu)")
        if lod is self.lods()[0]:
            return messagebox.showinfo("min_z", "The largest drawn size is used from 0 (nearer "
                                       "than the next one's min_z).")
        ok, z = self.ask_minz(lod.get("min_z"))
        if not ok:
            return
        self.push_undo()
        lod["min_z"] = z
        self.after_sizes(self.size)

    # ---------------------------------------------------------------- files
    def cmd_check(self):
        errs = fig_problems(self.fig, self.data()) + sf.palette_problems(self.pal, self.vision)
        shared = {c: fs for c, fs in sf.shared_colours(self.figs).items()
                  if self.fig in fs and set(fs) != {"zombie", "fast_zombie"}}
        note = "".join(f"\n- colour {c} is used by {', '.join(fs)}: a vision mode colours them alike"
                       for c, fs in shared.items())
        if errs:
            messagebox.showwarning("Check", "- " + "\n- ".join(errs) + note)
        elif note:
            messagebox.showinfo("Check", f"The game can use {self.fig}.  Shared colours:" + note)
        else:
            messagebox.showinfo("Check", f"No problems: the game can use {self.fig}.")

    def cmd_save(self):
        errs = []
        for f in sorted(self.dirty):
            d = self.figs[f]
            for k, fr in enumerate(d["anims"].values()):
                for f2 in fr["frames"]:
                    if f2["lods"]:
                        f2["lods"][0]["min_z"] = 0
            errs += [f"{f}: {e}" for e in fig_problems(f, d)]
            try:
                sf.save(fig_path(f), d)
            except OSError as e:
                return messagebox.showerror("Can't save", str(e))
        if self.pal_dirty:
            errs += sf.palette_problems(self.pal, self.vision)
            try:
                sf.save_palette(self.pal, self.vision)
            except OSError as e:
                return messagebox.showerror("Can't save", str(e))
        if self.dpal_dirty:
            errs += [f"the devil's colours: {e}" for e in sf.devil_palette_problems(self.devil_pal)]
            try:
                sf.save_devil_palette(self.devil_pal)
            except OSError as e:
                return messagebox.showerror("Can't save", str(e))
        saved = (sorted(self.dirty) + (["the colours"] if self.pal_dirty else [])
                 + (["the devil's colours"] if self.dpal_dirty else []))
        self.dirty, self.pal_dirty, self.dpal_dirty = set(), False, False
        self.set_title()
        self.say("saved " + (", ".join(saved) if saved else "(nothing changed)")
                 + "; build.bat puts them in the game")
        if errs:
            messagebox.showwarning("Saved, with problems",
                                   "Saved, but the game can't use them until these are fixed "
                                   "(build.bat will stop on them):\n\n- " + "\n- ".join(errs))

    def cmd_reload(self):
        if self.fig in self.dirty and not messagebox.askyesno(
                "Reload", f"Throw away the changes to {self.fig}?"):
            return
        try:
            self.figs[self.fig] = sf.load(fig_path(self.fig))
        except (OSError, ValueError) as e:
            return messagebox.showerror("Can't load", str(e))
        self.dirty.discard(self.fig)
        self.select_fig(self.fig)

    def cmd_quit(self):
        if (self.dirty or self.pal_dirty or self.dpal_dirty) and not messagebox.askyesno(
                "Unsaved changes", "Quit without saving the changes?"):
            return
        self.root.destroy()


def main():
    root = tk.Tk()
    Editor(root, sys.argv[1] if len(sys.argv) > 1 else None)
    root.mainloop()


if __name__ == "__main__":
    main()
