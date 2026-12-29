<p align="center">
  <img src="assets/banner.svg" alt="A terminal runs tack new, tack add, tack open, tack list, tack mark and tack export on review.tack. Beside it, a Tack window shows the board as one row of three labelled images, A Today, B Softer and C Bold, with a yellow note on the first and a red arrow from it to the second">
</p>

<h1 align="center">Tack</h1>

<p align="center">Boards of images for review, built with the <code>tack</code> command and shown in a Mac app.</p>

Tack lays images out on a board for review. Agents build boards with the `tack` command, and
Tack.app, a native Mac app, shows them. A board is a folder: `tack add` puts images on it in rounds,
each image with an optional label, and `tack mark` puts notes, arrows and other marks on them.

Each board opens in its own window, in the background, and the app in front normally keeps the keyboard. The
window follows the board folder and shows the newest revision the commands write. `tack export` draws
one sheet and its marks to a PNG without the app, so an agent can look at a board it built or marked.

```sh
tack new review.tack
tack add review.tack -c 3 a.png="A Today" b.png="B Softer" c.png="C Bold"
tack open review.tack
```

`new` makes an empty board. `add` puts the three images on it as one round, three panels per row,
each with its label above it. `open` shows the board in Tack.app. Apart from `--help`, a command that
succeeds prints one JSON document on stdout, and one that fails prints one line of JSON on stderr.

## Install

Tack needs macOS 27 and a Mac with Apple silicon.

1. Download the disk image from the [latest release](https://github.com/hex/Tack/releases/latest) and open it.
2. Drag Tack.app to Applications, eject the disk image and open Tack.app from Applications.
3. To run `tack` in Terminal, choose Tack > Install tack command, then Install.

Install tack command makes a link, `~/.local/bin/tack`, to the command inside Tack.app. It asks for
no password, changes no shell file and replaces nothing. It then runs `tack list` through the link
and says whether the command works.

In a new Terminal window, `command -v tack` prints the link's path when your shell finds it. When
it finds none, or another one first, put the folder first in your `PATH`:

```sh
export PATH="$HOME/.local/bin:$PATH"
```

That lasts for the session. To keep it, add the line to `~/.zshrc`. For bash, see
[Install tack command](docs/REFERENCE.md#install-tack-command).

### Updates

Tack > Check for Updates… looks for a newer version and offers to install it. Before it opens the
disk image, Tack checks that Tack's developer signed the update, and refuses it if not. The second
time you open Tack, it asks once whether to check for updates automatically; Tack > Settings… has a
switch to change that later. A Tack you build yourself with `scripts/build-app` gets no updates.

## First run

1. Open Tack.app. It shows a blank board. Drop images on it, or paste a screenshot, to start a temporary board, or drop a
   Tack board to open it. File > Save… keeps a temporary board.
2. In a folder with `a.png`, `b.png` and `c.png`, run the three commands above. The board opens
   fitted to its window. Scroll or drag with the middle mouse button to pan. Pinch or use the mouse
   wheel to zoom. Use the arrow keys to go from panel to panel. The controls at the bottom step through
   the panels in order, zoom, fit the board to the window, share it as a PNG and open its comments.
3. Put a note on the first panel. For this note on one line, the image must be at least 432 px wide and 156 px high.
   `tack list review.tack` gives the board's revision, 1 after that add. Send `tack mark` a batch made
   at that revision:

   ```sh
   printf '%s\n' '{"revision":1,"ops":[{"op":"create","type":"note","on":{"label":"A Today"},"at":[40,60],"text":"Softer shadow"}]}' | tack mark review.tack -
   ```

   The open window draws the note. If the note's box crosses an edge, `mark` refuses the batch. If
   the box fits elsewhere, `mark` suggests the nearest `at`. Otherwise shorten or resize the note.
4. Run `tack export review.tack --width 2000 review.png` for a PNG of the board and its marks,
   2000 px wide.

## What you get

- Ten [commands](docs/REFERENCE.md#commands) for agents and scripts, each with `--help`.
- Named [sheets](docs/REFERENCE.md#sheets) on one board, as [tabs](docs/REFERENCE.md#tabs) or
  [all at once](docs/REFERENCE.md#all-sheets). Cmd-1 to Cmd-8 go to the first eight.
- The board's [name](docs/REFERENCE.md#the-boards-name) in its window. Click it for a list of the open boards by project.
- [Arrows, lines, boxes, circles, pen strokes](docs/REFERENCE.md#drawing-by-hand) and [notes](docs/REFERENCE.md#notes), drawn in the
  window or with [`tack mark`](docs/REFERENCE.md#mark).
- [Comments](docs/REFERENCE.md#comments-on-pictures) on a picture or on [one pixel](docs/REFERENCE.md#pins) of it, which an
  agent collects with [`tack wait`](docs/REFERENCE.md#wait).
- One picture filling your window when an agent [points at it](docs/REFERENCE.md#open).
- Pictures you can [move](docs/REFERENCE.md#moving-pictures-and-rounds), [place anywhere](docs/REFERENCE.md#placing-a-picture),
  [crop](docs/REFERENCE.md#cropping-a-picture), [turn, mirror](docs/REFERENCE.md#turning-and-mirroring-a-picture) and
  [scale](docs/REFERENCE.md#scaling-a-picture), in the window or with [`tack edit`](docs/REFERENCE.md#edit). The image files stay as they are.
- Images and screenshots you [drop or paste](docs/REFERENCE.md#the-app) on a board. On the blank board they start a
  [temporary one](docs/REFERENCE.md#saving-closing-and-quitting).
- [Undo](docs/REFERENCE.md#labels-and-undo) for your changes to pictures, marks and labels. What an agent added since stays.
- A [PNG](docs/REFERENCE.md#export) of a sheet, or of just [the pictures you select](docs/REFERENCE.md#exporting-the-selection).
- [Writes](docs/REFERENCE.md#board-folder) that are safe to run at the same time and to interrupt, so agents can share a board.
- A [window](docs/REFERENCE.md#the-app) drawn with Metal that zooms to 3200% and uses no GPU time at rest.

## Reference

[docs/REFERENCE.md](docs/REFERENCE.md) has the details:

- [Install tack command](docs/REFERENCE.md#install-tack-command), and how to remove the link
- The [commands](docs/REFERENCE.md#commands) [`new`](docs/REFERENCE.md#new),
  [`add`](docs/REFERENCE.md#add), [`list`](docs/REFERENCE.md#list), [`comments`](docs/REFERENCE.md#comments),
  [`mark`](docs/REFERENCE.md#mark), [`edit`](docs/REFERENCE.md#edit), [`wait`](docs/REFERENCE.md#wait),
  [`done`](docs/REFERENCE.md#done), [`open`](docs/REFERENCE.md#open) and [`export`](docs/REFERENCE.md#export), and their
  [errors](docs/REFERENCE.md#errors)
- [The app](docs/REFERENCE.md#the-app), [keys and gestures](docs/REFERENCE.md#keys-and-gestures),
  [saving, closing and quitting](docs/REFERENCE.md#saving-closing-and-quitting) and
  [live updates](docs/REFERENCE.md#live-updates)
- [Problems in the window](docs/REFERENCE.md#problems-in-the-window),
  [memory](docs/REFERENCE.md#memory) and [window position](docs/REFERENCE.md#window-position)
- [The layout](docs/REFERENCE.md#layout), [the board folder](docs/REFERENCE.md#board-folder) and
  [temporary boards](docs/REFERENCE.md#temporary-boards)
- [Building and testing](docs/REFERENCE.md#build-and-test), [making a release](docs/REFERENCE.md#make-a-release),
  [test images](docs/REFERENCE.md#test-images) and [bench mode](docs/REFERENCE.md#bench-mode)

## License

Tack uses the [MIT License](LICENSE).
