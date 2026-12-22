<p align="center">
  <img src="assets/banner.svg" alt="A terminal runs tack new, tack add, tack open, tack list, tack mark and tack export on review.tack. Beside it, a Tack window shows the board as one row of three labelled images, A Today, B Softer and C Bold, with a yellow note on the first and a red arrow from it to the second">
</p>

<h1 align="center">Tack</h1>

<p align="center">Boards of images for review, built with the <code>tack</code> command and shown in a Mac app.</p>

Tack lays images out on a board for review. Agents build boards with the `tack` command, and
Tack.app, a native Mac app, shows them. A board is a folder: `tack add` puts images on it in rounds,
each image with an optional label, and `tack mark` puts notes, arrows and other marks on them.

Each board opens in its own window, in the background, so the app in front keeps the keyboard. The
window follows the board folder and shows the newest revision the commands write. `tack export` draws
the board and its marks to a PNG without the app, so an agent can look at a board it built or marked.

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

Once `hex/tap` holds the Homebrew cask, `brew install --cask hex/tap/tack` installs the app and makes
the link to `tack` itself. Keep that link and skip step 3.

### Updates

Tack > Check for Updates… looks for a newer version and offers to install it. Before it opens the
disk image, Tack checks that Tack's developer signed the update, and refuses it if not. The second
time you open Tack, it asks once whether to check for updates automatically. A Tack you build
yourself with `scripts/build-app` gets no updates.

## First run

1. Open Tack.app. It shows a blank board. Drop images on it to start a temporary board, or drop a
   Tack board to open it. File > Save… keeps a temporary board.
2. In a folder with `a.png`, `b.png` and `c.png`, run the three commands above. The board opens
   fitted to its window. Scroll to pan, pinch or use the mouse wheel to zoom, and use the arrow keys
   to go from panel to panel. The controls at the bottom step through the panels in order, zoom, fit
   the board to the window and share it as a PNG.
3. Put a note on the first panel; its image has to be at least 432 px wide for this one.
   `tack list review.tack` gives the board's revision, 1 after that add. Send `tack mark` a batch made
   at that revision:

   ```sh
   printf '%s\n' '{"revision":1,"ops":[{"op":"create","type":"note","on":{"label":"A Today"},"at":[40,60],"text":"Softer shadow"}]}' | tack mark review.tack -
   ```

   The open window draws the note. When the note's box crosses an edge of the image, `mark` refuses
   the batch and suggests an `at` that moves the box only as far as needed.
4. Run `tack export review.tack --width 2000 review.png` for a PNG of the board and its marks,
   2000 px wide.

## What you get

- The `tack` command, with `new`, `add`, `list`, `mark`, `open` and `export`. `tack --help` lists
  them, and `tack mark --help` prints a batch you can paste.
- A folder per board, holding `board.json`, the images, named by the SHA-256 of their bytes, and their
  thumbnails. Tack only adds images and never changes one.
- Writes that are safe to run at the same time and to interrupt. Parallel adds each land as their
  own round, and a `tack` killed during a write leaves the whole old board or the whole new one.
- Seven types of mark, `note`, `circle`, `rect`, `line`, `dashed`, `arrow` and `pen`, on one
  panel or across the board.
- A window per board, drawn with Metal at the display's pixel density. Each image keeps its colour
  profile, converted to sRGB, and the window uses no GPU time at rest.
- Zoom up to 3200%, with images drawn pixel for pixel at whole zooms such as 100% and 200%.
- Temporary boards for the images you drop on the app. Closing the window or quitting asks whether
  to save one, and File > Recover Temporary Boards… lists the ones a crash left.
- A card that says what the window cannot show: the first three problems, one per line as
  `error-code: message`, and a count of the rest. Its Copy button copies every one.

## Reference

[docs/REFERENCE.md](docs/REFERENCE.md) has the details:

- [Install tack command](docs/REFERENCE.md#install-tack-command), and how to remove the link
- The [commands](docs/REFERENCE.md#commands) [`new`](docs/REFERENCE.md#new),
  [`add`](docs/REFERENCE.md#add), [`list`](docs/REFERENCE.md#list), [`mark`](docs/REFERENCE.md#mark),
  [`open`](docs/REFERENCE.md#open) and [`export`](docs/REFERENCE.md#export), and their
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
