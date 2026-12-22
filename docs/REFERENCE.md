# Tack reference

Tack lays images out on a board for review. Agents build boards with the `tack` command;
a native Mac app, Tack.app, shows them.

This package holds:

- `TackCore`: the board model, board.json parsing and writing, mark batches, the layout, every
  write to a board folder, the checks a stored image passes before it is decoded, opening stored
  images and flattening them onto the canvas colour, laying out labels, drawing a board or a panel
  and its marks to a PNG, and reading and writing thumbnail files. The command and the app both use it.
- `tack`: the command (`new`, `add`, `list`, `mark`, `open`, `export`).
- `TackViewer`: the app's logic that needs no window: what each launch, opening, drop, pick, save,
  close and quit does, and the words a window says about it, the camera and what each input and glide
  does to it, zoom limits, arrow-key flips, sampling, the visible set, the board folder watcher,
  what each texture is waiting for, which level of its image each panel needs, the shared cap on
  larger levels, each window's thumbnail read slots, and the per-frame upload budget.
- `TackApp`: the app's windows, menus, input and Metal drawing. `scripts/build-app` makes it
  into Tack.app.
- `make-fixture`: writes test images shaped like the largest review board, to measure the app with.
- `TackBench`: bench mode's frame log, when a path starts, the rules that count its slow frames,
  cold open and time to sharp, and its memory budget. The paths the scenarios play are in
  `TackApp`.
- `bench-report`: prints what a bench log measured.
- `Tests/TackTests`: tests that run the built `tack`, `make-fixture` and `bench-report`
  commands, and tests of `TackViewer` and `TackBench`.

## Install

Tack needs macOS 27 and a Mac with Apple silicon.

1. Download the disk image from the [latest release](https://github.com/hex/Tack/releases/latest) and open it.
2. Drag Tack.app to Applications, eject the disk image and open Tack.app from Applications.
3. To run `tack` in Terminal, see [Install tack command](#install-tack-command).

Once `hex/tap` holds the Homebrew cask, `brew install --cask hex/tap/tack` installs the app and makes the
link to `tack` itself. Keep that link and skip step 3.

Tack > Check for Updates… looks for a newer version and offers to install it. Before it opens the disk image,
Tack checks that Tack's developer signed the update, and refuses it if not. The second time you open Tack,
it asks once whether to check for updates automatically. A Tack you build yourself with `scripts/build-app` gets
no updates, and neither does bench mode. In both, Check for Updates… is off.

## Build and test

Requires macOS 27 and Swift 6.4. The first build downloads Sparkle 2.11.0, the framework Tack updates
itself with, from GitHub.

```sh
swift build -c release        # .build/release/tack, make-fixture, bench-report and bench-marks-report
scripts/build-app release     # also .build/release/Tack.app
swift test                    # builds tack first; the tests run it
```

The tests write to the system temporary folder and remove what they create. They never launch the
app.

`scripts/build-app [debug|release]` (default `debug`) runs `swift build`, then assembles
Tack.app in the build products folder: the app executable, the `tack` command as
`Contents/Helpers/tack`, `Sparkle.framework` in `Contents/Frameworks`, `Info.plist`,
`default.metallib` compiled from `Sources/TackApp/Shaders.metal` with `xcrun metal` and
`xcrun metallib`, and the app icon.
`xcrun actool` compiles `Icon/AppIcon.icon` into `Assets.car` and `AppIcon.icns`. The script signs
the command and then the bundle ad hoc (`codesign --sign -`), checks both with
`codesign --verify --strict`, and prints the app's path. `Sparkle.framework` keeps the signatures it
came with. The script builds the package that holds the
script, also when it runs through a link to the script. The script assembles the bundle in a folder
that `mktemp` makes for it in the build products folder, `.Tack.app.` and six random characters, and
on exit removes that folder unless another entry has taken its place. Builds of one configuration in
one package take turns through two lock files at the package root: `.Tack.debug.lock` and
`.Tack.debug.anchor.lock` for debug, `.Tack.release.lock` and `.Tack.release.anchor.lock` for
release. A second build that finds a lock held prints a waiting message. The 60-second limit for
each lock applies only when `lockf` can receive `SIGALRM`, the timeout signal. If the lock is still
held when the wait expires, the script exits 75. If `lockf` cannot take a lock for any other reason,
the script stops with `lockf`'s exit status. The script exits 1 without
locking when a lock file is a symbolic link or not a regular file. It also exits 1 when a lock file
no longer names the file it locked, or the app or its `tack` command is no longer the one it signed:
it checks the lock files before it replaces the app, and all four around both verifications. If you
kill only the shell that holds the locks, the system releases both locks. The packaging process it
started can keep running and may still replace Tack.app after another build has started. A
`swift build` you run yourself takes neither lock. If it replaces the app executable, the `tack`
command or `Sparkle.framework` before the script has copied all three, Tack.app mixes two builds. Any
other argument, or more than one, prints the usage line and exits 2. When the build products folder
holds no `Sparkle.framework` folder after `swift build`, the script exits 1, names its path and leaves
the app already there alone. When actool fails, the script
stops with actool's exit status. When actool exits 0 but either file is missing, empty, a symbolic
link or not a regular file, or when `iconutil` cannot convert `AppIcon.icns` or `assetutil --info`
fails on `Assets.car`, the script exits 1. `Info.plist` names the icon in `CFBundleIconFile` and
`CFBundleIconName`, so actool's partial Info.plist stays in the build products folder as
`AppIcon.partial.plist`, unmerged. The script exits 1 unless both keys hold exactly the string
`AppIcon` in the copy of `Info.plist` in the bundle.
The package has no Xcode project.

To run `tack` from any folder, put a link to `Tack.app/Contents/Helpers/tack` in a folder on your
`PATH`: `open` follows the link to the app. The `tack` that `swift build` makes sits in no app, so
its `open` fails with `app-not-found`; its other commands work.

### Install tack command

Tack can make that link for you. Open Tack.app from `/Applications` or `~/Applications`, or a folder
inside them, and choose Tack > Install tack command. From any other place, a disk image or a build
folder included, Tack asks you to move it first.

1. Under "Use tack in Terminal", Tack shows the command and a row for the link `~/.local/bin/tack`
   and for each folder it has to make, which can be `~/.local` and `~/.local/bin`.
2. Install makes them. It asks for no password, changes no shell file and replaces nothing: when
   something else has the link's name, Tack leaves it alone, and Reveal shows it in Finder. If the link
   is there already, the button is Verify.
3. Tack runs `tack list` through the link on an empty board made for the test, for up to 30 seconds, and
   says whether the command works. The link stays when this check fails.
   When the listing matches the empty board and the link points to the command, Tack says
   "tack is ready" and shows two commands to try.

Updating Tack in the same place keeps the link working. After moving Tack, remove the link and install
the command again. If you use a link that Homebrew made, keep that one.

In a new Terminal window, `command -v tack` prints the link's path when your shell finds it, and
`type -a tack` lists every `tack` the shell knows. When it finds none, or another one first, put the
folder first in your `PATH`:

```sh
export PATH="$HOME/.local/bin:$PATH"
```

That lasts for the session. To keep it, add the line to `~/.zshrc` for zsh, or to `~/.bashrc` for bash.
A login bash reads the first it finds of `~/.bash_profile`, `~/.bash_login` and `~/.profile`, so add it
there when that file does not read `~/.bashrc`. Copy Instructions, beside most results, copies these
steps with your own paths.

When the panel is on its own, the Window menu lists it and a click on Tack's Dock icon brings it forward.

To remove the link, and only when it leads to the Tack in `/Applications`:

```sh
[ "$(readlink "$HOME/.local/bin/tack")" = "/Applications/Tack.app/Contents/Helpers/tack" ] && unlink "$HOME/.local/bin/tack"
```

For a link to a Tack that was in `~/Applications`, compare with
`"$HOME/Applications/Tack.app/Contents/Helpers/tack"` instead. `readlink ~/.local/bin/tack` prints where the
link leads.

## Make a release

`scripts/release` makes the signed and notarized disk image of a version and the feed that offers it to
Sparkle, one step per run. Each step puts its result in `$TACK_RELEASE_DIR/<version>/<step>`, prints
`made` with that folder and `next:` with the command for the next step, if there is one, and stops. A step
refuses to run when its result is already there, and `stage` when the version's folder is.

1. Add a line `<version> <build>` to `release/version`, such as `2027.1.1 2027010501`. The build number
   has ten digits, `YYYYMMDDNN`, and is higher than every one above it, because Sparkle compares build numbers
   to tell which copy is newer.
2. Commit the change. `stage` refuses uncommitted changes, untracked files and an existing tag
   `v<version>`.
3. Export `TACK_RELEASE_DIR`, an absolute path outside the package, and run
   `scripts/release stage <version>`. Then run each command it prints, one at a time.

| Step | What it does | What it needs |
|---|---|---|
| `stage` | builds Tack with `scripts/build-app release`, copies the app, checks the copy's signatures, sets its version, build number and feed address, and has Sparkle check an update's signature before it opens the image | |
| `key` | adds the public key of the Keychain account `Tack` to the copy, read with Sparkle's `generate_keys` | `TACK_SPARKLE_BIN` |
| `sign` | signs Sparkle's helpers, the framework, `Contents/Helpers/tack` and the app with Developer ID, the hardened runtime and a timestamp | `TACK_DEVELOPER_IDENTITY` |
| `notarize-app` | sends the app to Apple with `notarytool`, staples the ticket and asks Gatekeeper | `TACK_NOTARY_PROFILE` |
| `image` | makes `Tack-<version>.dmg` with the app and a link to Applications, and signs it | `TACK_DEVELOPER_IDENTITY` |
| `notarize-image` | sends the image to Apple, staples its ticket and asks Gatekeeper | `TACK_NOTARY_PROFILE` |
| `feed` | signs the image with Sparkle's `sign_update`, writes `appcast.xml` and prints the image's SHA-256 and size in bytes | `TACK_SPARKLE_BIN` |

`TACK_SPARKLE_BIN` is the absolute path of the folder that holds Sparkle's `generate_keys` and
`sign_update`. `TACK_DEVELOPER_IDENTITY` names a Developer ID Application certificate, and
`TACK_NOTARY_PROFILE` a keychain profile saved with `xcrun notarytool store-credentials`. The script shows
neither value: in what Apple's tools print, it puts `REDACTED` in their place. It never prints the public key. Export each variable before the step that needs it.

The feed is at https://hex.github.io/Tack/appcast.xml, and each image at
`https://github.com/hex/Tack/releases/download/v<version>/Tack-<version>.dmg`. Version 2026.12.1 is a private
rehearsal with addresses of its own: its `stage` needs `TACK_FEED_URL` and its `feed` needs
`TACK_ENCLOSURE_URL`, both https. For any other version the script refuses either variable when it differs
from the public address. The script publishes nothing: upload the image to the version's GitHub release and
`appcast.xml` to the feed's address yourself.

## Commands

Run `tack --help` for the command list or `tack mark --help` for a batch you can paste.
Each of the six commands accepts `--help`. Help prints plain text on stdout. Every other
success prints one JSON document on stdout. Both leave stderr empty and exit 0.

A failure prints nothing on stdout and one line of JSON on stderr, and exits 1, or 2 for a
command line that matches no command. See [Errors](#errors). Paths in JSON output are absolute.
An error can quote an image argument as you typed it.

### `new`

```sh
tack new review.tack
```

```json
{
  "board" : "/Users/me/review.tack",
  "revision" : 0
}
```

Creates an empty board, at revision 0 with no rounds and no marks. The name must end in `.tack`.
`new` refuses a path that already exists, whatever it holds, and leaves it untouched. It also
refuses a path too long for the files the board stores, as "Board folder" describes, and a folder on
a FAT32 or ExFAT volume, with `unsupported-volume`, and makes nothing. `new` checks the volume and
then makes the board by its path, so a link on the way switched after the check can put the board on
a volume `new` refuses. A folder on the way renamed while `new` runs can leave an empty
`.tack-<uuid>.creating` folder in it.

### `add`

```sh
tack add review.tack -c 3 a.png="A Today" b.png="B Softer" c.png="C Bold"
```

```json
{
  "board" : "/Users/me/review.tack",
  "panels" : [
    {
      "id" : "p-59e3013e-6010-45fb-b467-a8bb90f9baca",
      "image" : "/Users/me/review.tack/images/294fcbbbe021303785789f6cbb3ed02970680747335d372af31253508399e738.png",
      "label" : "A Today"
    },
    {
      "id" : "p-3eb87137-8606-447a-8b98-c12b523f7e99",
      "image" : "/Users/me/review.tack/images/bd2a65962a5c7a05529e2d1b18c023e896e38428ffb63341afe47940ab4ec1b7.png",
      "label" : "B Softer"
    },
    {
      "id" : "p-530135b1-3de1-4828-ba7c-86c18bc0a49b",
      "image" : "/Users/me/review.tack/images/31422ec2211578c4d2e303491c0e584641b5b8e8c2caa082537b74714bd5e6e9.png",
      "label" : "C Bold"
    }
  ],
  "revision" : 1,
  "round" : "r-39eb583d-5b89-4e08-a7c7-872608aeae4c"
}
```

Adds the images below everything already on the board, as one round, and raises the board's
revision by 1. The board's marks stay as they are. `-c` sets the panels per row; the default puts
every image of the round in one row. Given more than once, anywhere among the images, the last `-c`
counts, and each must be a whole number of at least 1. `add` fails when the board does not exist.
`add` refuses a board whose folder, or images folder, is on a FAT32 or ExFAT volume with
`unsupported-volume` and writes nothing. `list`, `open`, `export` and Save As still read such a
board, so Save As can copy it to a supported volume. `mark` does not check the volume.

An image argument is `path` or `path=Label`:

- When the whole argument names an existing file, the argument is that path, with no label. A file
  named `a=b.png` goes on the board as itself.
- Otherwise the argument splits at the first `=` whose left side names an existing file:
  `a=b.png=Label` is `a=b.png` with the label `Label`, and `x.png=L=M` is `x.png` with the label
  `L=M`.
- An empty label (`x.png=`) means no label. An argument that matches no file fails with
  `image-not-found`, unless the same search finds a folder, which fails with `not-an-image`, or a
  path `tack` cannot look up inside a folder it may not search, which fails with
  `image-unreadable`.

`add` refuses the whole call and leaves the board unchanged when any image is missing, unreadable,
not an image (a folder is not an image), not upright (EXIF orientation other than 1), more than
16384 px on a side, or cut short: a PNG that does not end with its `IEND` chunk, or a JPEG that does
not end with its end marker (`FF D9`), as a file another program is still writing does not. A PNG or
JPEG with bytes after its end marker counts as cut short too. A multi-frame image uses its first
frame. Put `--` before image paths that start with `-`.

Once the round is on the board, `add` writes the thumbnail file of every image on the board that has
no valid one (see [Board folder](#board-folder)). A thumbnail file it cannot write does not undo the
add: `add` still exits 0, and its output gains `thumbnailFailures`, one entry per thumbnail file not
written, in board order, with the path of the stored image of the first panel that names it and the
error's code and message (see [Errors](#errors)):

```json
  "thumbnailFailures" : [
    {
      "error" : "io",
      "image" : "/Users/me/review.tack/images/294fcbbbe021303785789f6cbb3ed02970680747335d372af31253508399e738.png",
      "message" : "create /Users/me/review.tack/thumbnails/v1/294fcbbbe021303785789f6cbb3ed02970680747335d372af31253508399e738.rgba: Permission denied"
    }
  ]
```

The key is absent when no file failed, also when every file was valid already. The next `add` tries
those images again.

### `list`

```sh
tack list review.tack
```

```json
{
  "board" : "/Users/me/review.tack",
  "bounds" : { "height" : 2131, "width" : 2926, "x" : 0, "y" : 0 },
  "marks" : [],
  "revision" : 1,
  "rounds" : [
    {
      "cellPitch" : { "height" : 2211, "width" : 1002 },
      "columns" : 3,
      "id" : "r-39eb583d-5b89-4e08-a7c7-872608aeae4c",
      "panels" : [
        {
          "column" : 0,
          "height" : 2054,
          "id" : "p-59e3013e-6010-45fb-b467-a8bb90f9baca",
          "image" : "/Users/me/review.tack/images/294fcbbbe021303785789f6cbb3ed02970680747335d372af31253508399e738.png",
          "imageFrame" : { "height" : 2054, "width" : 922, "x" : 0, "y" : 77 },
          "label" : "A Today",
          "labelFrame" : { "height" : 77, "width" : 922, "x" : 0, "y" : 0 },
          "row" : 0,
          "width" : 922
        }
      ]
    }
  ]
}
```

(Abridged: the output puts every key on its own line and lists every panel; the other two panels
have `column` 1 and 2 and sit 1002 px further right each.)

Frames, bounds and pitches are in scene pixels: one scene pixel is one image pixel, x grows to
the right and y grows down from the top-left corner of the board. `bounds` is the smallest
rectangle that holds every label band and image. `cellPitch` is the distance from one cell to the
next, across and down.

`list` gives exactly these five keys, all from one read of board.json. `marks` lists the board's
marks in layer order, the bottom one first, each as board.json stores it (see [`mark`](#mark)).

### `mark`

```sh
tack mark review.tack batch.json
```

With this batch.json:

```json
{
  "revision" : 1,
  "ops" : [
    {
      "op" : "create",
      "type" : "note",
      "on" : {"label":"A Today"},
      "at" : [40, 60],
      "text" : "Softer shadow"
    },
    {
      "op" : "create",
      "type" : "arrow",
      "on" : "board",
      "from" : [1200, 300],
      "to" : [1500, 120]
    }
  ]
}
```

it prints the ids Tack chose for the two marks, in op order. Yours differ:

```json
{
  "board" : "/Users/me/review.tack",
  "ids" : [
    "m-4b0d3f5e-8f0e-4c55-9a51-0d1f3c2b7a10",
    "m-9d2e6c1a-3b7f-4e8d-a0c5-6f1b2d3e4a5b"
  ],
  "revision" : 2
}
```

Changes the board's marks in one transaction: every op of the batch lands, or none does. The second
argument names the batch file, or is `-` to read the batch from standard input.

A batch is one JSON object in UTF-8 with exactly two keys:

- `revision` is the board's revision as `list` gave it when you wrote the batch. A board at any
  other revision refuses the batch with `revision-conflict` and does not change: list the board
  again and write the batch again from what it shows.
- `ops` is a nonempty array. `mark` applies the ops in order, each to the board as the ops before
  it left it. When an op fails, the batch fails and no byte of board.json changes. When every op
  succeeds, the revision rises by 1 for the whole batch.

Each key may occur only once per object in a batch, including inside `on`. Tack decodes
escape sequences before it compares keys. A repeated key gives `invalid-marks` at its containing object.
Keep one value for an allowed key and remove every occurrence of a forbidden key.

Every op has `op`. A mark id is `m-` followed by a lowercase Universally Unique Identifier (UUID),
such as one `uuidgen | tr A-F a-f` prints.

- `create` puts a mark on top of the others. Omit `id` to let Tack choose one distinct from
  every id on the board and in the batch. An explicit id also works. An id already in use at this
  step fails with `mark-exists`, even if an earlier op created the mark in this batch.
  Choose an unused id and update every later op that targets the new mark, or use `replace`
  to edit the existing mark. A null id fails with `invalid-marks`.
- `replace` and `delete` require an `id`. Copy it from the receipt or `tack list`. To refer to
  a mark later in the same batch, supply an explicit id when creating it.
- `replace` puts a whole new record in place of the mark with that id, and keeps its id and its
  place in the layer order. A style the op leaves out goes back to its default. Always supply
  `on`, even when keeping the mark in the same space.
- `delete` takes only `op` and `id`, and removes the mark.
- A `replace` or `delete` of an id absent at that step fails with `mark-not-found`. Copy only
  the intended mark's id from `tack list`. If that mark is missing or an earlier op deleted it,
  drop the op. If no ops remain, send no batch.
  An empty `ops` array fails even when the board has no marks.

Every `create` and `replace` needs a target. Run `tack list review.tack` to see the panel ids,
labels and image dimensions. Choose one form of `on` per op.

- `"on":"p-59e3013e-6010-45fb-b467-a8bb90f9baca"` selects a panel by its id.
- `"on":{"label":"A Today"}` selects the one panel with that whole label across all rounds.
  Matching is case-sensitive and treats canonically equivalent Unicode text as equal. For
  example, the Kelvin sign `K` matches `K`, but lowercase `k` does not.
  Blank labels fail. Unlabelled panels never match. Two or more panels with the label
  fail too: use the panel id. Both panel forms take points in the original image's pixels, and `list`
  gives the resolved panel id in `on`. Use a panel id if no label selects a single panel.
- `"on":"board"` takes board pixels within `bounds` (see [Layout](#layout)). A board with no
  panels has no board space and fails with `empty-board`. Board marks omit `on` in `list` and
  [board.json](#board-folder). Add `"on":"board"` when copying one into a replacement op.

For a panel target on an empty board, add an image with `tack add`, then use the revision
and panel id from `tack list`.

Supply the shape fields of the stored record. Omitted styles take their defaults. A point
outside its space fails with `mark-out-of-bounds`.

The receipt gives the board's revision and each op's id in order, including generated and deleted ids.
`list` then gives the marks with every style written:

```json
  "marks" : [
    {
      "at" : [ 40, 60 ],
      "color" : "#1a1a1a",
      "fill" : "#ffe27a",
      "id" : "m-4b0d3f5e-8f0e-4c55-9a51-0d1f3c2b7a10",
      "on" : "p-59e3013e-6010-45fb-b467-a8bb90f9baca",
      "size" : 40,
      "text" : "Softer shadow",
      "type" : "note",
      "width" : 392
    },
    {
      "color" : "#ff3b30",
      "from" : [ 1200, 300 ],
      "id" : "m-9d2e6c1a-3b7f-4e8d-a0c5-6f1b2d3e4a5b",
      "to" : [ 1500, 120 ],
      "type" : "arrow",
      "width" : 10
    }
  ],
```

(Abridged: the output puts each number of a point on its own line.)

To delete the note, copy its id from the first entry in your receipt's `ids` array into the
batch below. With the example receipt, this gives revision 3 and the note's id. The arrow remains.

```sh
printf '%s\n' '{"revision":2,"ops":[{"op":"delete","id":"m-4b0d3f5e-8f0e-4c55-9a51-0d1f3c2b7a10"}]}' | tack mark review.tack -
```

`mark` takes the same lock as `add` and replaces board.json the same way (see
[Board folder](#board-folder)), so two batches made against one revision cannot both land: the
second fails with `revision-conflict`.

When `mark` gives no reply, as when something kills the process or its output goes missing, the
batch may have landed or not. Run `tack list` before you send it again, and compare the revision
and marks with the list you started from. For creates without explicit ids, check the added records in
layer order, including their targets, shapes and styles. Repeating a create with a refreshed
revision can duplicate it. A batch matches a board by revision number alone. A different board
folder at the same path and revision accepts a batch made for the original board.

### `open`

```sh
tack open review.tack
```

```json
{
  "app" : "/Users/me/tack/.build/out/Products/Release/Tack.app",
  "board" : "/Users/me/review.tack"
}
```

Shows the board in Tack.app, in the background: it runs
`/usr/bin/open -g -a <app> <board>`, so the app in front stays in front and keeps the keyboard.
The app is the `.app` folder whose `Contents/Helpers` folder holds the command, after resolving
links to the command; `tack` does not ask Launch Services to find it by name, and looks nowhere else.

[Bench mode](#bench-mode) needs both `TACK_BENCH` and `TACK_BENCH_LOG`, the second an absolute
path. `open` passes each one that is set on to the app with `/usr/bin/open --env NAME=VALUE`, and
no other variable. An app already running keeps the environment it started with.

`open` fails with `board-not-found` when the board does not exist, and with `io` when `tack` cannot
look the path up, as inside a folder it may not search. Next it fails with `board-name` when the
real name of the board folder, links resolved, does not end in `.tack`. Then it fails with
`app-not-found` when no app holds the command, and with `app-launch-failed` when `/usr/bin/open`
fails. It checks nothing inside the folder: a board with a missing or bad board.json still opens,
and its window says why.

### `export`

```sh
tack export review.tack --width 2000 review.png
tack export review.tack --panel p-59e3013e-6010-45fb-b467-a8bb90f9baca a-today.png
tack export review.tack --width 2000 --no-marks review-clean.png
```

```json
{
  "board" : "/Users/me/review.tack",
  "height" : 1457,
  "output" : "/Users/me/review.png",
  "revision" : 1,
  "width" : 2000
}
```

Writes a PNG of the board and its marks without opening the app, so an agent can look at a board it
built or marked. `--width N` draws the whole board N px wide. The height keeps the board's shape: N
times the height of `bounds` divided by its width, rounded to the nearest pixel, a half rounded up,
and at least 1. Over the canvas colour, it draws each panel's image and then its label where the
[layout](#layout) places them, scaled, and then the board's marks. It cuts a label short with an
ellipsis where the app does, at any width. `--panel ID` draws one panel's image at its own size,
without its label band, and then the marks that lie over it; `add` and `list` give the ids.
`--no-marks` leaves the marks out of either form, for a clean copy of the same size. The receipt
gives the PNG's size and the board's revision.

`export` reads each image from its stored file at full size, converts it from its colour profile to
sRGB and draws it over the canvas colour, as the app does.
Without marks, a panel export's pixels are the image's own, flattened
onto the canvas colour as a thumbnail is. `export` neither reads nor writes thumbnail files. The PNG
is 8-bit RGBA, every pixel opaque, and carries the sRGB profile.

`--width` takes a whole number from 1 to 65536. A command takes exactly one of `--width` and
`--panel`, and `--no-marks` when you want it, anywhere among its arguments; `--` ends options.
A second `--width` or `--panel` fails with `usage` before `export` reads its value, and the
message gives both as written, each with the argument after it, then the fix:
`export takes one of --width N and --panel ID, got "--width 100" and "--panel p-…". Keep only one selector.`
For a missing or malformed `--panel` value, the error gives the `tack list` command for the
board when supplied, even if the board follows the selector. If the list shows no panels,
add an image with `tack add` and run `tack list` again to get the panel id.
The output's name must end in `.png`,
in any case. A link of any name can stand for the board: only the board folder it leads to must
have a name ending in `.tack`. A whole-board PNG may be at most 65536 px on a side and 67,108,864 px
in all, a 256 MiB bitmap; a larger one fails with `export-too-large` before `export` draws anything. A
panel export is its image's size, up to 16384 x 16384 px.

`export` takes no lock and draws from one read of board.json: the PNG shows the board's images and
marks at one revision, the one the receipt gives, and an `add` or a `mark` that lands while `export`
draws does not change it.

`export` draws the marks in layer order, the bottom one first, after every image and label. A later
mark covers an earlier one wherever they cross, whatever space each is in, so a mark can cover a
label. `export` clips a mark on a panel to that panel's image. A mark on the board can cross gaps and
label bands. Marks never change the output's size: `export` cuts a mark at the output's edges. A
whole-board export scales every point, width and text size with the board, and wraps a note's text
at the same words at every width. A panel export is a crop of the marked board at one image pixel
per output pixel: it draws the panel's own marks and the board's marks that cross its image, cut at
its edges, and leaves out the marks on every other panel.

How `export` draws each mark, by its `type`:

- Every stroke spreads half its width to each side of its line, with round ends and round corners,
  in its `color` as opaque sRGB.
- A `circle` strokes the ellipse that fills the box its two corners make, and a `rect` strokes
  that box.
- A `dashed` line paints 4 widths and leaves 2, over and over, starting at `from`. Each painted
  dash gets round ends, which reach half a width past it.
- An `arrow` has a filled head at `to`, h = min(4 x width, length / 2) long and h / 2 across its
  base. Its shaft starts with a round end at `from` and stops at the head's base.
- A `pen` joins its points in order with straight segments and does not close the path.
- A `note` fills a box with `fill`, without a border, from `at` as its top-left corner and
  `width` wide. Its padding is p = min(size / 2, width / 4) on each side, and each line of text
  takes 1.4 x size. The text is in the system font at `size`, in `color`, aligned left. `export`
  splits it at each LF and wraps it at words to width - 2p, or between characters for a word wider
  than that. A blank line counts as a line. The box is 2p plus its lines tall, and the box cuts
  off any text that does not fit.

Each mark has a box: the box around its points grown by its width on every side, or a note's box.
`export` leaves out a mark whose box misses the output, at any distance from it. A mark whose box
reaches the output fails with `export-render` before `export` draws anything when it has a point
more than 4,194,304 px (2^22) from the output's top-left corner along either axis, or a width or
size of more than that at the export's scale, also when its ink stops short of the output. A panel
export leaves out
the marks on other panels, so they never refuse it. The message names the mark and the value, such
as `mark m-... is too large to draw at this size: its width 1e+308 comes to more than 4194304 px`.
Core Graphics can leave out such a mark without an error. `--no-marks` skips the marks and this
check.

`export` writes only outside the board folder, and never replaces anything:

- An output in the board folder or in any folder inside it, also when the path goes through a link,
  fails with `output-in-board`. `export` compares folders by device and inode, not by path.
- Anything already at the output's path, a folder or a link that leads nowhere included, fails with
  `output-exists`.
- The PNG goes to a temporary file, `.tack-export-<uuid>.tmp` in the output's folder, and `export`
  renames it to the output's name only while that name is free. A reader finds the whole PNG or
  nothing, and of two exports to one path, one fails with `output-exists`. A failed export removes
  its temporary file; when it cannot, the error's message ends with
  `could not remove <temporary file>: <reason>`.
- Just before the rename, `export` checks again that the output's folder is outside the board, and
  that the board's path still leads to the folder it read. A link to the board switched to another
  folder meanwhile fails with `board-not-found`. These checks narrow the time in which such a
  change goes unseen; they do not close it.

`export` stops at the first failure, in this order:

1. `board-not-found`, `board-name`, `not-a-board`, `unsupported-format` or `malformed-board`, as
   `list` gives them, or `io` for an images folder it cannot open.
2. `empty-board` for `--width` on a board with no panels, or `panel-not-found` for a panel the
   board does not have, then `export-too-large`, then `export-render` for the first mark, in layer
   order, whose box reaches the output and that is too large to draw.
3. `io` for an output folder it cannot open, then `output-in-board` and `output-exists`.
4. `export-render` when Core Graphics makes no bitmap, then a stored image's error, in board order:
   `image-not-found`, `image-unreadable`, `not-an-image`, `image-too-large`, `image-truncated` or
   `image-size-changed`, naming the stored image, then `export-render` again when the drawn bitmap
   gives no image. `--panel` reads only its panel's image.
5. `output-in-board` when the output's folder has moved into the board while `export` drew, `io`
   for the temporary file, `export-encode`, `output-in-board` again, `board-not-found` when the
   board's path leads to another folder, `io` naming the temporary file when `export` cannot look
   it up or another entry has its name, then `output-exists`, or `io` when the rename fails
   otherwise.

Besides these, a system call that fails gives `io`; the message names the operation and the path.

## The app

Tack.app shows each board in its own window. The board fills the whole window: there is no
title bar, and the close, minimise and zoom buttons sit over the board's top-left corner. Drag the
strip along the window's top edge to move the window. The window's title, which the Window menu and
Mission Control show, is the board's name, or "Untitled · Temporary" for a board not saved yet. Opening
a board that is already open brings its window forward and reads the board again instead of opening a
second one; two paths that lead to the same folder through links count as the same board. Opening a
board never makes Tack the front app, and an update to a board never takes the keyboard. Closing the
last window leaves the app running; Cmd-Q quits it, once each temporary board is saved or in the Trash.

Tack started without a board shows a blank board in a window of a temporary board's size and title.
The blank board's window is at least 360 pt wide and 300 pt high.
On the dark canvas, the 18 tiles of Tack's icon sit above "Drop images to start a board" and
"Or drop a Tack board to open it." Open Board… lets you pick one. In a small window the tiles
shrink, then give way to the words. A blank board has no folder of its
own. File > New Board shows one beside the open windows. While one is open, New Board brings it to the
front, out of the Dock if you minimised it, so there is never more than one. A click on Tack's Dock icon
shows a blank board while no window is open, or restores a minimised one when you have minimised every
window.

The blank board closes once a board you open shows, whether from Finder, `tack open`, Open Board…, Open
Recent, recovery's Reopen or a board dropped on any window. It stays open for a board you asked for
before it showed, for a board you save and for the copy Save As… makes. It also stays when another board
opens while something you dropped on it is still on its way: that drop's board then takes its place, or
the blank board says why the drop did nothing.

File > Open Recent lists the system's recent documents; Clear Menu empties the list and changes no file.
When a recent board is no longer at its path, Locate… lets you pick it where it is now, Retry looks at
that path again, and Cancel stops.

Images dropped on the blank board start a board: one round, in one row and in the order given, with no
labels. Its window opens where the blank board was, and the blank board closes once the board shows. The
board is temporary until you save it
(see [Saving, closing and quitting](#saving-closing-and-quitting)). Drop images on a temporary board to
add them as another round. A saved board takes no dropped images; `tack add` adds to it. Drop one
`.tack` folder on any of these windows to open that board in its own window. A drop copies the images.
While you drag, the window says what the drop does, or why it does nothing, from the names dragged. The
drop then looks at the files, and adds none of them when it refuses one, such as a folder. Text, an image
dragged out of a web page, two boards, and a board together with images do nothing.

Drag images over the blank board and it says "Start Temporary Board" and gives the count,
such as "3 images, in this order". When there is room for the tiles, they form one slot per
image. For one to six images Tack uses one row. For more, it chooses the number of rows
that gives the largest slots. With Reduce Motion the slots fade in. For "Open Board" or
a refused drag, the tiles keep their icon layout. If Tack would accept the drop but the
app you drag from does not allow copying, Tack says "Drop files from Finder. Save the image
to disk first."
Over an open board a border and words show what the drop would do.

A saved board with no images says "This board has no images yet" and shows
`tack add <board> a.png b.png` below the tiles. Copy gives you that line with the board's
absolute path quoted for the shell when needed. Copy is off while Tack cannot read board.json.
The line goes away with the first round and returns if you reopen an empty board at that path.
A temporary board with no images says "Drop images to add them." and keeps its Save… button.

The window draws the board with Metal at the display's pixel density. Each image keeps its embedded
colour profile, converted to sRGB. Transparent parts of an image show the canvas colour. A panel
shows a photo symbol while its image loads. When the app cannot read or decode the image, or
the image is cut short (`image-truncated`), the panel shows a warning on the symbol and says
"Can’t read this image". The words need at least 180 pt of width. If the image on screen is
less than 72 pt wide or high, Tack leaves out both the symbol and the words.
If a panel showed a placeholder, its image fades in over it in 200 ms, or 150 ms with Reduce Motion.
An image ready at first draw appears at once. A change of level, a reload of the texture or a
change to marks alone does not repeat the fade. Each label is drawn in light grey in the band above its
image, cut short with an ellipsis when it is wider than the image. The window draws only while
something changes; at rest it uses no GPU time.

The window draws the board's marks over its images and labels by the rules `export` follows (see
[`export`](#export) and [Layout](#layout)): in layer order, a mark on a panel clipped to its image,
and a mark on the board across gaps and label bands, cut at the board's edges. The window only shows
marks; `tack mark` makes and changes them. Marks zoom with the board. The window paints them in
tiles at the least power of two at or above the zoom shown (50%, 100%, 200% and so on, up to
3200%), so a line or a note stays sharp at every zoom. When a tile has two or more marks alike in
shape, colour, text and panel, the window can draw one alone to learn which pixels it covers. It
does this for at most 32 groups of marks per tile. The tile leaves out a copy if the checked marks
above it hide every pixel it could change. Once the checked marks together cover the whole tile, it
leaves out every mark below them, repeated or not. The pixels are the same as with every mark drawn.
The tile leaves out no hidden marks if an edge of the board or of a panel image with a mark on it
cuts through pixels, which happens only below 100%. `export` leaves out no mark because later marks
hide it. While it paints the tiles for a new zoom,
each part of the view shows, scaled, a tile the window still holds of that part: one of a lower
zoom, else those of the next zoom up. A part with neither shows no marks until its tile is ready.
A window paints up to six tiles at once, off the main thread. During a glide from a wheel step,
Zoom In, Zoom Out, Actual Size or Zoom to Fit, it also paints the tiles of the destination at its
zoom and nearest its centre first. The aim is to have them ready when the camera stops; a tile
painted earlier can still hold a lane then, and a painted tile still waits for a frame to upload
it. While any of those waits to start, the window paints them on at most four of the six and the
tiles the moving view asks for on at most two; a painting under way always finishes, so a share
fills as paintings end. Once the last of them has started, the moving view's tiles take every lane
left. When a wheel step, Zoom In, Zoom Out, a pan, an arrow key or a panel step moves the glide's
end, the window skips tiles it has yet to start for the previous end unless the moving view or
the destination needs them. A pan or
its momentum during a glide moves the glide's end with it, and the tiles of that end are still
painted. A pan with no glide under way, and a pinch, which stops a glide, paint only what the
moving view asks for.

### Keys and gestures

| Input | Does |
|---|---|
| Scrolling on a trackpad or Magic Mouse | Pans |
| Pinch | Zooms in or out at the pointer |
| Mouse wheel | Glides 1.2x per wheel step at the pointer; rolling away from you zooms in, whatever the scroll direction setting |
| Left, Right | Moves to the next panel in the row; stops at the row's ends |
| Up, Down | Moves to the panel above or below, across rounds; the column is kept, or the row's last panel when the row is shorter |
| View > Previous Panel, Next Panel | Steps through panels in board order across rows and rounds, stopping at the first and last |
| Cmd-plus or Cmd-equals (View > Zoom In) | Multiplies the zoom by 1.5 about the window's centre |
| Cmd-minus (View > Zoom Out) | Divides the zoom by 1.5 about the window's centre |
| Cmd-0 (View > Actual Size) | Glides to 100%: one image pixel on one display pixel, about the window's centre |
| Cmd-9 (View > Zoom to Fit) | Glides to the whole board in the window, with a 20 pt margin |
| View > Share… | Opens the share picker with a PNG of the board and its marks |
| Cmd-E (View > Export as PNG…) | Asks where to save the PNG |
| Cmd-N (File > New Board) | Shows a blank board, or brings the open one to the front |
| Cmd-O (File > Open Board…) | Opens the board you pick |
| Cmd-S (File > Save…) | Moves a temporary board to the place you choose; off for any other window |
| Shift-Cmd-S (File > Save As…) | Copies the board to the place you choose |
| Option-Cmd-C (File > Copy Board Path) | Copies the board's path |
| Option-Cmd-R (File > Reveal in Finder) | Shows the board in Finder |
| Cmd-W, Cmd-M, Cmd-H, Cmd-Q | Close, minimise, hide, quit; close and quit ask about a temporary board first |

File > Copy Board Path and File > Reveal in Finder act on the key window's board, and File > Recover
Temporary Boards… lists the temporary boards a crash left. Save… and Save As… are off while an add, a save
or a copy runs on the key window's board, and Save As… is off for a saved board while Tack waits to quit.

The controls at the bottom of the board step through panels, zoom out and in, fit the board and
share it. They show the panel's label and position ("2 of 6"), or "Panel 2" and "of 6" without a
label, and the zoom on screen rounded to a whole percent. As the window narrows, Tack cuts
the name short, then hides both the name and the position. Scrolling over the controls moves
the board.

Moving the pointer or changing the view from the keyboard or a menu shows the controls for
2.5 seconds. They stay while the pointer or keyboard focus is on them or VoiceOver is on.
Tab skips them while hidden. On a board with no panels the controls are absent and the only
View commands available are Actual Size and Zoom to Fit. Zoom In is off at the upper zoom
limit and Zoom Out at the lower one. During a glide these limits apply to the zoom the view
is heading to.

Previous Panel and Next Panel have no shortcuts. Each press counts, even before the next
frame. A step moves at once from the panel nearest the window's centre. Tack keeps the same
horizontal and vertical distances from the top left of the panel, including its label band.
If that puts the centre outside the next panel, Tack centres the nearest point on its edge.
If the window's centre is not on the panel you step from, as is common after Zoom to Fit, Tack
centres the one you step to. During a glide, the step starts from the view the glide is heading
to and the glide carries on.

Share… and Export as PNG… draw the whole board with its marks at 2000 px wide. If that would
exceed the [export limits](#export) of 65,536 px on a side or 67,108,864 pixels in all, Tack
uses the widest size that fits. If even a width of 1 px exceeds the limits, the export fails.
Export as PNG… refuses a name already taken in the folder you choose.

Both commands are off while Tack waits to quit. On a temporary board they are also off
while Tack adds images, saves the board, copies it or moves it to the Trash. While Tack
writes a PNG for Share…, Share… is off in the window you asked from.

Share… puts the PNG in a folder of its own in the system temporary folder. If you cancel
or sharing fails, Tack removes the folder. After a successful share, Tack keeps the folder
until it quits because a service may pass on a link to the file. If the board window
is closed or minimised when the PNG is ready, Tack removes the folder without opening
the share picker. Tack reports errors writing or sharing the PNG in the board's window,
or in a separate window if you closed it or a save or a move to the Trash is closing it.

A wheel step, Zoom In, Zoom Out, Actual Size and Zoom to Fit glide over 120 ms, fast at first and
slowing to a stop, one frame per display refresh (120 a second on a ProMotion display). The glide
starts with the next frame. The wheel holds the point under the pointer still, and Zoom In,
Zoom Out and Actual Size hold the window's centre still. A wheel step or zoom button press
during a glide builds on the zoom it was heading to, so a quick spin of the wheel loses no steps.
Pinching and scrolling on a trackpad follow the fingers
with no glide, and the arrow keys jump at once. Scrolling during a glide, momentum included, moves
the board with the fingers and the glide carries on. An arrow key during a glide moves on from the
panel the glide is heading to, and the glide carries on: Cmd-0 then an arrow key ends at exactly
100%, as it does with a pause between them. A pinch stops a glide where it is.

An arrow key moves the view by the distance between the panel nearest the window's centre and its
neighbour, so the same spot of the next panel lands where the last one was. Zoom runs from half
the fit scale, or from 100% when that is lower, up to 3200%; Zoom to Fit also stops at 3200%. A
zoom never goes the wrong way: when the view is already outside that range, as after the window
grows, zooming out never enlarges the board and zooming in never shrinks it. At a whole zoom, such
as 100% or 200%, images are drawn pixel for pixel; above 100% they are filtered, below it they use
mipmaps.

### Saving, closing and quitting

A temporary board's window has the dot of an edited document in its close button. At the top right,
"Temporary board" sits beside Save…, off whenever File > Save… is off. The more button offers
Copy Board Path and Reveal in Finder and says that saving moves the board. The
board is a real one at the path Copy Board Path copies: `tack add`, `tack mark` and the other commands
work on it, and `tack open` on that path brings its window forward. It never enters the recent boards.

- Save… moves the board and puts the saved board's window in place of the temporary one, at the same
  frame. Its path changes, so give the new path to anyone adding to it. A save replaces nothing: the
  panel stays open when something has that name already.
- Save As… copies a board, temporary or saved. The original stays open, and later changes to one do not
  reach the other. Save cannot move a board to another disk, and offers Save As… instead.
- Save and Save As refuse a folder that was swapped for another after you chose it. When Tack cannot
  check the folder you chose, the window says so, the board stays open and nothing is written.
- Only one add, save or copy runs on a temporary board at a time. The window says which one is running
  when you ask for another.
- Closing a temporary board's window asks whether to save it: Save…, Cancel or Move to Trash. A save
  that fails says why, asks again and keeps the board; when the place is on another disk, the question
  offers Save As… too. Once saved from that question the board's window closes.
- Move to Trash takes the board's temporary folder. It refuses, and names the file, when that folder
  holds one that is not Tack's, such as `.DS_Store`.
- Closing a blank board asks nothing and leaves nothing behind.
- Cmd-Q asks the same about each temporary board, one at a time, and nothing about a blank board. Cancel
  keeps Tack open. Tack waits for an add, a save, a copy or a move to the Trash to end before
  it quits. It also finishes writing any PNGs for Share… or Export as PNG… before quitting.
  After half a second with no question open, "Finishing your boards" shows a progress bar and
  Cancel Quit. Escape also cancels the quit. When a copy of a saved board, a move to the Trash
  or Export as PNG… fails, Tack stays open. A failed share does not stop a quit. If Tack
  finishes writing a PNG for Share… while it waits to quit, it skips the share picker and
  keeps the PNG's folder until it quits.

If Tack stops before that, the boards stay where they are (see [Temporary boards](#temporary-boards)).
The next start without a board lists them in a window of their own, beside the blank board, with the
path, the date when there is one and what Tack found, and opens none by itself. Reopen opens one, and is
there only when the board's record names a drop; Reveal in Finder shows its folder, Later leaves it, and
Move to Trash… asks first. A board that was moved to its new place just before Tack stopped offers Open
Saved Board instead. One that another running copy of Tack holds is listed with no buttons.
The recovery window is at least 420 pt wide and 200 pt high.
Each row shows up to two images, or a photo symbol when there is no preview. Hold the pointer
over a shortened path to see it in full. Beside Reopen or Open Saved Board, More choices lists
the other actions. A row with no opening action shows its choices as buttons.

### Live updates

The window follows its board folder. When board.json changes, the window reads it again:

- A board opens fitted to the window. A newer revision replaces what is shown and keeps the view
  where it is; a board that was empty is fitted when its first round arrives.
- A revision that changes only the marks, as `tack mark` makes, keeps the images and labels on
  screen and loads none of them again. The marks shown stay until the window has painted every mark
  tile the view needs at the new revision; then they all change at once.
- A revision that adds, removes, moves or resizes panels shows its layout at once, with no marks
  until the window has painted every mark tile the view needs.
- A revision with a mark the window cannot draw at the zoom shown names the mark (see
  [Problems in the window](#problems-in-the-window)) and keeps the marks it had on screen, or shows
  none after a change of layout.
- A board.json that cannot be read, or that has gone back to an older revision, leaves the last
  board shown, marks included, and names the problem.
- Other files changing in the folder change nothing on screen.

The window reads board.json again when it is replaced (as `tack add` and `tack mark` do) or
removed. It misses an edit written into board.json in place. With the window open, its marks follow
the commands with no `tack open`:

```sh
tack list review.tack             # the revision and the panel ids
tack mark review.tack batch.json  # a batch at that revision; the window draws its marks
tack list review.tack             # the next revision, with the marks in layer order
```

A board folder renamed or deleted while its window is open leaves the last board shown with
`board-not-found`, also when a script that rebuilds the board makes a new folder at the same path.
Run `tack open` on the board again: the window then follows the folder now at the path as a new
board, shows whatever revision it holds, and fits its first round. It draws no mark of the old
folder over the new board. It stops reading from the old
folder and reads again, from the new one, every image and label it was still reading, and the images
that failed; the images and labels it already shows, or has read and not yet shown, stay.

### Problems in the window

The window you dropped on, picked from or saved from says what came of it, such as a drop it refused or
images it could not add, with Details for the path and the error when there is more to say. The
message stays until another takes its place or you close it on the board. Add Again adds the
same images, and is there only when Tack knows
that none were added; without it, look at the board before you add them again. When the request came from
no window, as with `tack open`, a window says why nothing opened. You can select the words.
The window grows to fit them up to a limit set by the screen, then scrolls.

On a board the message sits above the controls even while they are hidden. A triangle marks
a failure. You can select the text. Details opens in place and scrolls past 200 pt. When one
message replaces another, Tack closes Details, replaces the buttons and announces the message once.

A card above the controls and below any message counts the problems and lists them one per line as
`error-code: message`, with the board's problem first, then each mark the window cannot draw, then
each tile of marks that failed to upload, both only for tiles the view needs, then each image that
failed. It shows the first three,
and under them one more line that counts the rest ("and 2 more"), so the first mark's line always
shows. You can select the text or use Copy to copy every problem, including those counted
below the three lines. The card scrolls in a small window. Closing it hides it until the list
changes, even if only the fourth problem changes. The codes are those of the command, plus three
of the window's own:

| `error` | Meaning |
|---|---|
| `older-revision` | board.json has a lower revision than the board on screen |
| `image-size-changed` | a stored image is not the size board.json gives it, as when its file was replaced by hand. The message names both sizes; the window reads none of its pixels at full size |
| `upload-failed` | the GPU did not finish a frame that copied an image, a label or a tile of marks to a texture. The message names the image's path, the label, or the tile's revision, cell and zoom, and the GPU's reason. Every texture that frame copied fails. The card lists a tile of marks only while the view needs it |

The board's problem goes away once board.json reads cleanly at the revision on screen or a newer
one. An image that failed stays failed, with its line, while the window follows the same
folder: Tack never rewrites a stored image, so the window does not read one again, and a stored
file edited by hand is not reloaded. Once `tack open` finds a new folder at the board's path,
the window drops those lines and reads the failed images again from there; an image that fails
there too gets its line back.

A mark too large to draw at the zoom shown gets an `export-render` line that names it, as `export`
gives for that mark at that size. A tile of marks that fails to upload gets an `upload-failed`
line. When the tile belongs to a new set of marks, the window draws no part of that set: it keeps
the last marks it had, or none after a change of layout. When the tile belongs to the marks on
screen, as after a pan or a zoom, its part of the view shows a tile the window holds of another
zoom, or no marks. The problem stays listed while the view needs that tile, at that zoom: among the
three lines shown, or in the count under them. The card lists neither problem for a tile
painted for the view a glide ends at, or in bench mode for the camera the path starts at, until a
frame needs it. Such a tile that fails does not keep a new set of marks from showing either: the
set shows once a frame has every tile that frame needs of the set.

An image whose larger level (see Memory) fails to load gets one line after those of the images that
failed, however many of its levels fail, and no second line when its thumbnail failed too; its panel
keeps showing the best level it has: a lower level already loaded, or the thumbnail.

### Memory

A window draws each panel from its thumbnail when no larger level of its image is ready: the image
at 256 pixels on its longest side, or at its own size when smaller, read from its thumbnail file,
or decoded from the image when that file is missing or not valid (see [Board folder](#board-folder)).
Panels showing the same stored image share one thumbnail. A window keeps the thumbnails and labels
of the panels its board lays out, lets go of those the board no longer names when it changes, and
of the rest when it closes. A label's texture holds one coverage value per pixel, as wide as its
text and one column more, for the antialiased edge, up to the panel's width.

A panel that covers more device pixels than its thumbnail holds, at the zoom the view is heading
to, also gets a larger level of its image: 512 or 1024 pixels on the longest side, the smallest
that covers it, or the full image when neither does or the image is no larger. While a level loads,
the panel shows the best one it has. Panels nearest the window's centre ask first. A level no panel
needs any more before its decode starts is not decoded, and one decoded and not yet uploaded is
dropped, as is a level decoded after a higher one of its image was, which would never be drawn.

The larger levels of every window share one cap: each level's texture with its mipmaps, and its
decoded pixels until they are uploaded. The cap is as many full levels of a 922 x 2054 image, the
densest of the big board's shapes, as the window that can need the most can show at once, just
above the zoom at which those images need their full level: 27 levels, 519 MB, for a window filling
the built-in display's visible area (3600 x 2260 device pixels), and 68 levels, 1.31 GB, for one
filling a 7680 x 3240 display. It follows the windows as they open, resize, change display and
close. When it drops, the levels no window needs go, least recently needed first; when it rises,
every window draws again and asks for what it needs. When a level does not fit, the app releases the
levels no window needs now, the least recently needed first, and loads the level once the GPU has
finished every frame that may still draw them. When it fits only once decodes no window wants any
more finish, as a closed window's do, it waits for them too, and the window draws again when they
report, or when a window wants one of those decodes again. When neither would make room, the panel
gets the largest lower level that fits, or keeps what it has, and its window draws again and asks
once room comes back for the smallest level it was refused. Closing a window releases its levels.

Each frame copies decoded pixels to the GPU, which builds their mipmaps, only while the copies'
estimated GPU time fits: 1 ms while the view moves and 2 ms at rest. The first copy of a frame
always goes. Thumbnails and labels go before larger levels.

A thumbnail's read takes one of its window's 64 slots before it allocates its pixels. It gives the
slot back when a frame that uploaded the pixels completes, whether the GPU finished it or not, when
the window refuses or drops them, or when the read makes none. 64 is about 31 uploads a frame at
rest with a slot back within two frames, so each open window stages at most 64 x 262,144 =
16,777,216 bytes of thumbnail pixels waiting for the GPU, outside the cap on larger levels:
50,331,648 bytes with three windows open, 67,108,864 with four. The memory budget below does not
price them. A read without a slot waits, oldest first, without taking a decode thread. A window that
stops drawing, covered or minimized, keeps its slots until it draws again or closes; other windows
have their own. A read the window stops wanting after it started gives back its slot when it ends,
and the window uses nothing it read. Labels take no slot.

A tile of marks is 512 pixels square, 1,048,576 bytes, with no mipmaps. Each window keeps its own
tiles, outside the cap on larger levels. A window has room for twice the most tiles one frame of
its size can need, so that the marks on screen and a new set both fit: 2 x (W / 240 + 2) x
(H / 240 + 2) tiles for a window W x H device pixels, each division rounded down. That is 374
tiles, 392,167,424 bytes, for a window 3600 device pixels wide and 2260 high. When a window holds
more, it lets go of tiles that its last frame neither needs nor draws and that the view a glide ends
at does not need. Tiles painted for a glide's end the camera no longer heads to, which no frame has
needed or drawn since, go first; then the rest. Each group goes least recently needed first:
tiles it has uploaded, tiles it has painted that wait for a frame to upload them, and among both
those of a new set of marks the window cannot show yet. It never lets go of a tile it still paints,
or of one it uploaded in a frame the GPU has not finished. The window paints a tile it let go again
when the view needs that tile.
A frame copies tiles of marks to the GPU after its images and labels, in the rest of the same time:
the tiles the frame needs first, then those of the view a glide ends at, then any other painted.
Closing a window releases its tiles.

### Window position

Each window remembers its frame per board, in the app's defaults under
`NSWindow Frame <board path>`, where the path has links resolved. A temporary board's window remembers
none, and the board's window after a save starts at the frame the temporary one had. To place a board's
window before opening it, write the frame first: the window's x, y, width and height, then the x, y, width and
height of its screen's visible area, in points from the bottom-left corner of the main display.

```sh
defaults write com.hexul.tack "NSWindow Frame /Users/me/review.tack" "100 200 1200 832 0 0 1800 1130 "
```

The bundle identifier is `com.hexul.tack`. The app declares the `.tack` folder as a
document type, `com.hexul.tack.board`, which conforms to `com.apple.package`.

## Layout

The layout comes from the rounds alone; board.json stores no positions.

- Each round is a grid of cells of one size. A cell is as wide as the round's widest panel and as
  tall as the label band plus the round's tallest panel.
- The label band is `clamp(cell width / 12, 48, 200)` px high, rounded to the nearest pixel.
- A panel sits at the top left of its cell: its label band first, its image below.
- Cells are 80 px apart. Rounds stack top to bottom in board order, 80 px apart.

Marks lie in one of two spaces. In both, x grows to the right and y grows down.

- A stored mark with `on` is on that panel. Its points are pixels of the panel's image at its own size,
  from the image's top-left corner: x from 0 to the image's width, y from 0 to its height.
- A stored mark without `on` is on the board. Its points are scene pixels, as in `list`'s frames,
  anywhere in `bounds`, the gaps between cells and the label bands included. Marks never make
  `bounds` larger.

For each create or replace, `tack mark` checks the whole box of a note and the points of every
other shape against the mark's space. A stroke can reach past the edge. For a note, Tack applies
the style defaults and lays out the text as for [export](#export), including wrapping and blank
lines. All four edges of the box must fit. Its top-left corner may touch the left or top edge
but must start before the right and bottom edges. The box may end exactly on those edges.

If the box crosses an edge, `mark` refuses the batch and suggests an `at` that moves the box
only as far as needed. For example, on a 900 px wide image a 260 px wide note at `[800,80]`
gets the suggestion `[640,80]` if its height fits at 80. Submit the corrected batch to place it there.
If the box cannot fit anywhere, shorten the text or adjust its size or width.

Reading a board checks point form and shape rules without testing points or boxes against
the layout, so a change to the layout leaves every board readable. Stored notes that extend
past an edge stay readable and draw clipped.

`export` and the app clip a mark on a panel to its image, and draw a mark on the board across gaps
and label bands (see [`export`](#export) and [The app](#the-app)).

## Board folder

```
review.tack/
  board.json                    the board
  images/<sha256>.<ext>         the images, named by the SHA-256 of their bytes
  thumbnails/v1/<sha256>.rgba   the images' thumbnails, named by the image's SHA-256
```

`new`, Save and Save As take a board path of at most 939 bytes, counted in UTF-8. The board's
longest stored path, a thumbnail's, adds 84 bytes, and a path that macOS can look up has at most
1023. They refuse a longer path with `io` and "File name too long", naming the path, before they
write anything. They check the path as given and through the real path of its folder, as a short link
can lead to a folder whose path is long. They check again just before they put the board in place. A
refusal then undoes what they wrote, and anything the undo cannot remove or put back stays.

Tack only adds files to `images/` and never changes one. Do not change a stored image by hand.
Tack checks a stored file's bytes when an add brings the same image again, as described under
"Writes are safe" below, and when Save As copies it. Nothing else checks them: if you change a
stored file to another image of the same size, Tack uses that image without an error, and the app can
still show the old one from its thumbnail.

board.json, format 2:

```json
{
  "format" : 2,
  "marks" : [
    {
      "at" : [ 40, 60 ],
      "color" : "#1a1a1a",
      "fill" : "#ffe27a",
      "id" : "m-4b0d3f5e-8f0e-4c55-9a51-0d1f3c2b7a10",
      "on" : "p-59e3013e-6010-45fb-b467-a8bb90f9baca",
      "size" : 40,
      "text" : "Softer shadow",
      "type" : "note",
      "width" : 392
    }
  ],
  "revision" : 2,
  "rounds" : [
    {
      "columns" : 3,
      "id" : "r-39eb583d-5b89-4e08-a7c7-872608aeae4c",
      "panels" : [
        {
          "height" : 2054,
          "id" : "p-59e3013e-6010-45fb-b467-a8bb90f9baca",
          "image" : "images/294fcbbbe021303785789f6cbb3ed02970680747335d372af31253508399e738.png",
          "label" : "A Today",
          "width" : 922
        }
      ]
    }
  ]
}
```

(Abridged to the first mark and the first panel, with each point on one line.)

- `revision` starts at 0 and rises by exactly 1 with every `add` and every `mark`.
- Ids are `r-`, `p-` or `m-` followed by a lowercase UUID. `label` is a non-empty string or
  `null`; a panel with no `label` key reads as unlabelled. `width` and `height` are the image's
  pixel size, from 1 to 16384.
- Tack writes the keys in sorted order. It refuses any key it does not know and any value out of
  range, and it repairs nothing. `format`, `revision`, `columns` and a panel's `width` and
  `height` take whole numbers only, and Tack refuses one written with a fraction or an exponent
  (`1.0`, `1e0`).
- Tack reads format 2 only. Any other whole number of 1 or more fails with `unsupported-format`:
  format 1, and a number too large for a 64-bit integer too. A format of 0, a negative number or a
  value that is not a whole number fails with `malformed-board`. Tack does not convert a format 1
  board.

`marks` holds the board's marks in layer order, the bottom one first. Each record has an `id`,
unique on the board, a `type`, `on` only for a mark on a panel, naming that panel, and its type's
keys, every style written:

| `type` | Shape | Styles, with the defaults `mark` writes |
|---|---|---|
| `note` | `at`, the top-left corner of its box, and `text` | `size` 40, `width` W, `color` `#1a1a1a`, `fill` `#ffe27a` |
| `circle` | `from` and `to`, opposite corners of the box the ellipse fills | `width` 10, `color` `#ff3b30` |
| `rect` | `from` and `to`, opposite corners | `width` 10, `color` `#ff3b30` |
| `line` | `from` and `to` | `width` 10, `color` `#ff3b30` |
| `dashed` | `from` and `to` of a dashed line | `width` 10, `color` `#ff3b30` |
| `arrow` | `from` and `to`, its tip | `width` 10, `color` `#ff3b30` |
| `pen` | `points`, in order | `width` 10, `color` `#ff3b30` |

- A note's `size` is its text's size, `width` its box's width, `color` that of its text and
  `fill` that of its box. W is min(700, n x size x 0.6 + 2 x size), where n is the length in Unicode
  scalars of the text's longest line, lines split at LF. Another mark's `width` is its stroke's.
- A point is `[x,y]`, two finite numbers, fractions allowed. `size` and `width` are positive
  finite numbers. `color` and `fill` are JSON strings with `#` and six hex digits, such as
  `"#ff3b30"`. `mark` takes either case and writes lowercase. `text` stays exactly as given,
  and must hold more than whitespace.
- A circle's or rect's corners differ in both x and y. A line's, dashed line's or arrow's ends
  differ. A pen has at least two points, and two points in a row that differ. For example,
  `[[0,0],[0,1]]` works in a space at least one pixel high, and `[[0,0],[0,0]]` fails.
- No mark key may be `null`. Reading a board checks each record's keys and values, its points
  and its shape by the rules above, that no two records share an id, and that each `on` names a
  panel of the board. It does not check whether a point lies in its space.

The `thumbnails` folder is optional: deleting it loses no image and changes no board.json. When the
app opens a board, it reads each image's thumbnail from its file, and decodes the whole image
instead when the file is missing or not valid. The app never writes thumbnail files; each
`tack add` writes the missing and invalid ones for the whole board. Builds that predate thumbnail
files ignore the folder.

A thumbnail file is an 88-byte header, integers little-endian, then the thumbnail's pixels:

| Bytes | Field |
|---|---|
| 0-3 | `THMB` |
| 4-5 | version, 1 |
| 6-7 | header length, 88 |
| 8-11, 12-15 | the image's width and height, a UInt32 each |
| 16-17, 18-19 | the thumbnail's width and height, a UInt16 each |
| 20-23 | the pixels' length in bytes, a UInt32: width x height x 4 |
| 24-55 | the image's SHA-256 |
| 56-87 | the SHA-256 of bytes 0-55 followed by the pixels |

- The pixels are the image's first frame as ImageIO reduces it, never enlarged, converted to sRGB
  and drawn over the canvas colour, sRGB grey 0.118 (30 of 255), so every pixel is opaque: 8-bit
  RGBA, rows packed tightly, top row first. A 256 x 256 thumbnail makes a file of 262,232 bytes.
  The grey is part of version 1: a different canvas colour needs a new version.
- The thumbnail is 256 px on the image's longest side, or the image's own size when that side is
  shorter. The other side keeps the image's shape: ImageIO rounds it its own way, so any length
  from one under the exact length rounded down to the exact length rounded up, and at least 1, is
  valid.
- The app reads a thumbnail file only when it is a regular file exactly as long as its header and
  pixels when the app opens it, its header is version 1 and names the image's SHA-256 and the width
  and height board.json gives it, its thumbnail size is valid, and its checksum matches. It ignores
  any other file there and repairs nothing. The file's inode, device and dates do not count, so a
  copy of the whole folder keeps its thumbnail files. Save As copies no thumbnail files.
- The app checks the stored image before its thumbnail file. The image must exist, open for reading
  and be a regular file. An empty file, or one holding only part of a PNG's 8-byte signature or
  only the byte `FF` that starts a JPEG, is not an image. A PNG or JPEG without its end marker is
  cut short, also one holding no more than the start of its format, such as the two bytes `FF D8`.
  An image that fails shows as one the app cannot read, whatever its thumbnail file holds. The check
  reads no more of the image than that: an image damaged in another way still shows its thumbnail.
  A larger level of it shows its error if decoding that level fails; an image no more than 256
  pixels on its longest side never gets a larger level, so it keeps showing its thumbnail.

Writes are safe to run at the same time and to interrupt:

- `add` copies each image into `images/` first: an APFS clone on the same volume, a byte copy
  from another volume or on a file system without clones, such as Mac OS Extended. `add` refuses a
  FAT32 or ExFAT volume before this step. `add` never rewrites an image already
  stored. When `images/` holds the image already, `add` drops its copy and names the stored file
  only once it has opened that file without following a link or waiting on a pipe and read the
  image's bytes from it. A link, a folder, a pipe, a file it cannot read or one with other bytes at
  the image's name fails the add with an `io` error for `store` naming the file, before the add
  writes a round, and the add leaves that entry in place. This check reads the stored files of the
  add's own images and no others. An `add` refused for a bad image, for a board.json it cannot
  read before it copies, or for a board at revision 9223372036854775807 when it starts stores
  nothing; one that cannot read board.json again under the lock leaves the images it stored
  unnamed. One that finds the board at that revision there removes the images it stored that
  board.json does not name.
- `add` then takes an exclusive `flock` on the board folder, reads board.json again, appends the round,
  and replaces board.json by writing a temporary file and renaming it over the old one. Parallel
  adds each land as their own round. A reader that opened board.json before the rename goes on
  reading the whole old board; a reader that opens it after reads the whole new one. If `tack`
  is killed during a write, board.json holds the whole old board or the whole new one, and it never
  names an image that is not stored yet.
- Before the rename, `add` fsyncs each image it copied from another volume, then flushes the
  temporary board.json with `F_FULLFSYNC`, which also persists everything fsynced before it. After
  the rename it fsyncs the board folder. A power loss leaves board.json whole, old or new. The
  folder's flush does not reach past the drive's cache, so an add that had just finished can come
  back as the old board.
- `mark` takes the same lock, reads board.json again under it, checks the batch's revision against
  that board, applies every op, and replaces board.json in the same way, with the same flushes. It
  stores no image and writes no thumbnail file. Of marks made against one revision at the same time,
  only one can land; the others fail with `revision-conflict`. Like `add`, `mark` stays with the
  board folder it opened when that folder moves or a link to it switches.
- An add interrupted after storing its images and before replacing board.json leaves those images
  unnamed. They are harmless. One interrupted later, while it writes thumbnail files, leaves its
  round on the board, and the next `add` writes the files it did not.
- After it releases the lock, `add` writes the missing and invalid thumbnail files, at most four at
  a time. It writes each to its own temporary file in `thumbnails/v1/` and renames that over its
  name, so a reader finds the file that was there before, if any, or the whole new one. Adds writing
  the same file at once each succeed, and the last rename stays. `add` creates `thumbnails/` and
  `thumbnails/v1/` when missing and follows no link in their place when it writes: it reports each
  file it had to write as a failure. Checking whether a file is valid follows links, as the app's
  reads do, so `add` keeps a valid file reached through one and the app reads it. A temporary file
  a killed add left stays, ignored.
- `add` writes no thumbnail file for a stored image that is not the size board.json gives it, as
  when its file was replaced by hand, and reports `image-size-changed`. It checks only the images
  whose thumbnail file it writes: an image replaced behind a valid thumbnail file goes unreported,
  and the app goes on showing the old thumbnail.
- `add` checks the thumbnail size ImageIO reduced an image to against the sizes a thumbnail file
  allows before it writes the file, and reports `thumbnail-size` for any other size. It does not
  read a file back after writing it. The app reads no file damaged later, whether its header or
  length is wrong or its checksum fails, and decodes the image instead, which fails when it cannot
  read the image. The next `add` tries again to write each file still missing or not valid.
- Deleting or replacing files inside the board folder does not break the lock: it is on the folder
  itself.
- Before it copies any image, `add` opens the board folder and checks its real name, and it keeps
  the folder open until it ends. Its images, its round in board.json and its thumbnail files all go
  into that folder. If the folder moves or changes name after that check, the add goes on in it at
  its new path; if a link to the board starts pointing at another folder, the add stays with the
  folder the link led to when `add` opened it.
  `add` writes nothing to the folder that is at the path by then, and its receipt names the board
  and its images by the board path on the command line. `add` reads each image argument at its own
  path when it copies the image, even when that path goes through a link to the board. `add`,
  `mark` and `export` open the board folder's `images/` without following a link: a link to a
  folder there fails them with an `io` error for `open` naming `images/`, and a link to anything
  else, or one that leads nowhere, with `not-a-board`.

## Temporary boards

The app keeps a board that has no name yet as `Untitled.tack` in a private folder of its own, named
by the board's id, beside the board's record, `draft.json`, which says whether a save is under way. Those
folders are in `~/Library/Application Support/Tack/Drafts`.

- Save and Save As take a free name that ends in `.tack`, outside the store of temporary boards and
  any folder whose name ends in `.tack`. Save moves the board, the same folder, by one rename that
  replaces nothing. A rename stays on one volume, so Save refuses another volume; Save As copies the
  board there instead. Save As refuses a FAT32 or ExFAT volume with `unsupported-volume` before it
  writes anything there, as `new` and `add` do. Save moves the board into the folder it opened, even
  if someone renames a folder on the way or switches a link on the way while it runs, and names the
  board through that folder's real path. It checks that path again just before the move and refuses
  if the path changed after Save recorded it. A rename after the move can leave the path Save gives
  out of date.
- Once the board has moved, Save flushes the folder that now holds it. If that flush fails, Save leaves
  the temporary board's folder for recovery. Otherwise it removes what the board's own stopped
  writes left there, then the record, then the folder. Those leftovers are a record temporary,
  `.draft.json.<uuid>.tmp`, that is empty, holds the start of the record, or holds a whole record of
  the same board, and a board creation folder, `.Untitled.tack.<uuid>.creating`, holding no more than
  an empty `images/` folder and the start, or all, of an empty board's board.json. Save checks every
  entry before it removes any. Anything else in the folder, a link in place of one of those included,
  keeps the folder and its record, and Save names it.
- Recovery lists every temporary board in the store with what it holds. On the way it finishes the
  cleanup of a save whose board moved, or puts the record back when the board never moved. A crash
  in a first drop before its record was in place leaves the board's folder empty, or holding only
  one record temporary, `.draft.json.<uuid>.tmp`, that is empty or holds the start, or all, of the
  record that drop writes first. Recovery lists such a folder as holding nothing added and leaves it
  unchanged.
  Opening it gives a temporary board that only goes to the Trash, and only while its folder still
  holds no more than that: anything else there, a record included, refuses the Trash, and the refusal
  names it. Recovery lists a folder without a record that holds anything else, a board included, as
  missing its record, and opening that folder fails the same way.
- Tack is the only program meant to write in a temporary board's folder. Save, recovery and the
  Trash check the folder and then act on it, and they can miss a change another program makes after
  the check. Save can then remove a file put in place of `draft.json` or of a leftover it removes,
  and the Trash can take a folder put in place of the temporary board's.

## Errors

A command that fails prints nothing on stdout and one line of JSON on stderr, and exits 1, or 2 for
a command line that matches no command:

```json
{"error":"image-not-found","message":"no such image file: gone.png"}
```

Every `tack mark` refusal and every command-line usage error ends with a sentence naming a fix,
while runtime errors from other commands, such as `tack list` on a missing folder, can name
only the problem. For example, if `revision` is missing from a batch read from stdin
for `/work/b.tack`, the message is `stdin at .revision: missing. Run tack list '/work/b.tack' and copy revision.`
When a string takes the place of the batch object, the `ops` array or an operation object,
Tack reports `found a string` regardless of length. This keeps even a short batch encoded as a
string out of the error. For other batch values reported after `found`, Tack describes strings
and integer literals longer than 40 UTF-8 bytes by kind. In a field path, Tack shows a batch key
over that limit as `.[a long string]` without quotes to distinguish it from a key named `a long string`.
For a repeated key over that limit, Tack reports `repeated key is a long string`. Errors in
`board.json` show the full decoded string or integer.

| `error` | Meaning |
|---|---|
| `board-exists` | the path given to `new` exists |
| `board-not-found` | the path given to `add`, `list`, `mark`, `open` or `export` does not exist, or, by the time `export` renames its PNG into place, no longer leads to the board folder it read |
| `not-a-board` | Tack finds no board.json file or no images folder at the path: one is missing, the path is not a folder, or you may not search the folder |
| `board-name` | a board's name does not end in `.tack`. `new` refuses a name given without it. `add`, `list`, `mark`, `open` and `export` refuse a board whose folder's real name, with links resolved, does not end in `.tack`, and the message names that folder. The app's window shows the same error |
| `unsupported-volume` | `new`, `add` or Save As would write the board on a FAT32 or ExFAT volume, as a USB stick is often formatted. As macOS mounts them, neither takes a rename that must replace nothing, and a file's identity there changes once Tack writes to the file, so Tack cannot check a board's writes. The message names the board's path and the format and asks for an APFS or Mac OS Extended volume; Tack writes nothing there |
| `unsupported-format` | board.json has a format that is a whole number of 1 or more other than 2, 1 included; the message names both. A format of 0, a negative number or a value that is not a whole number is `malformed-board` |
| `malformed-board` | board.json has a bad value; the message names its jq path, such as `.rounds[0].columns`. For text that is not JSON, it gives the parser's reason and position. A bad mark record counts, such as a second mark with one id or an `on` that names no panel of the board |
| `invalid-marks` | a mark batch is not JSON in UTF-8 or has a bad value; the message names the batch file, or `stdin`, and the value's jq path, such as `.ops[0].at`. Bytes that are not UTF-8, or a zero byte, give `not valid JSON: not UTF-8. Send UTF-8 JSON without zero bytes.` at `.` |
| `revision-conflict` | a mark batch names a revision other than the board's; the message names both |
| `revision-exhausted` | the board is at revision 9223372036854775807, the last one, so `add` and `mark` refuse to change it |
| `mark-exists` | a `create` op uses an id already in use at this step, including one created earlier in the batch |
| `mark-not-found` | a `replace` or `delete` op names a mark absent at that step, including one deleted earlier in the batch |
| `mark-out-of-bounds` | on create or replace, a note box extends past an edge or another shape has a point outside its space. Even when `at` itself lies outside, the note error gives the `at` field, origin, box and space dimensions, and a fitting origin or resizing advice. A point error gives the field, point, space and closed ranges |
| `image-not-found` | an image argument names no file, or a stored image `export` draws is missing |
| `image-unreadable` | `tack` cannot read an image, for example for lack of permission |
| `not-an-image` | a file is not an image ImageIO can read |
| `image-orientation` | an image's EXIF orientation is not 1 (up) |
| `image-too-large` | an image is more than 16384 px on a side |
| `image-truncated` | a PNG does not end with its `IEND` chunk, or a JPEG with its end marker `FF D9`: the file ends early, as when another program is still writing it. The message names the image |
| `thumbnail-size` | ImageIO reduced an image to a thumbnail size a thumbnail file does not allow; the message gives both sizes. Only in an add's `thumbnailFailures` |
| `image-size-changed` | a stored image is not the size board.json gives it, as when its file was replaced by hand; the message names both sizes. In an add's `thumbnailFailures`, and from `export` |
| `io` | a file system call failed; the message names the operation, the path and the system error. A batch `mark` cannot read gives `open` or `read` with the batch's path, or `stdin`. An `add` or `mark` that finds board.json replaced or changed after it read the file under the lock, or another file at the name of the board.json it wrote, writes nothing over it: the message names `write` and board.json and says `changed by another process since Tack checked it` in place of a system error |
| `panel-not-found` | `export --panel` or a mark's `on` names a panel id the board does not have |
| `empty-board` | `export --width` or a mark with `"on":"board"` on a board with no panels |
| `export-too-large` | a whole-board export would be more than 65536 px on a side or 67,108,864 px in all; the message gives its size |
| `output-in-board` | an export's output is in the board folder or a folder inside it |
| `output-exists` | something, a folder or a link included, already has the path of an export's output |
| `export-render` | Core Graphics made no bitmap of the export's size, or no image from the drawn bitmap; or a mark whose box reaches the output lies too far out, or is too large, to draw at the export's scale, and the message names the mark and the value |
| `export-encode` | ImageIO did not write the PNG, and no write to its file failed |
| `app-not-found` | `open` ran from a `tack` command that sits in no `.app` folder's `Contents/Helpers` folder; the message names the command, links resolved |
| `app-launch-failed` | `/usr/bin/open` exited with an error; the message gives its status and what it printed |

A jq path writes a key bare, as in `.columns`, when the key starts with `a`-`z`, `A`-`Z` or `_`
and holds only those and `0`-`9`. It writes any other key, an empty one included, as a JSON
string in brackets, such as `.rounds[0].["a.b"]`.

An argument exactly equal to `--help` anywhere on the command line takes precedence over
usage errors, even after `--`. Help exits 0 without reading or writing files. To name a file
called `--help`, use `./--help`, as in `tack mark review.tack ./--help`.

A command line that matches no command, such as `mark` without its two arguments, prints
`{"error":"usage",...}` and exits 2. Usage errors for all six commands tell you how to correct
the command line. Every other failure exits 1. An add's
`thumbnailFailures` entries use the same codes; they are part of its output on stdout, and the add
exits 0. When an export fails after making its temporary file and cannot remove it, the code is the
first failure's, and the message adds `; could not remove <temporary file>: <reason>`. An add
refused with `revision-exhausted` that cannot remove an image it stored does the same, naming the
image.

`mark` stops at the first failure, in this order:

1. `io` for a batch it cannot open or read, then `invalid-marks` for the batch's syntax, repeated keys,
   `revision` and `ops`. `mark` checks the batch before the board, so these come first even when
   no board is at the path.
2. `board-not-found`, `board-name`, `not-a-board`, `unsupported-format` or `malformed-board`, as
   `list` gives them, or `io` when it cannot open the images folder or take the lock.
3. `revision-conflict` before any target lookup. Run `tack list` on the board and rebuild the batch.
4. Each op's error, in op order. Tack checks `op`, then `id` (optional only on `create`), then
   unexpected keys. A `delete` takes only `op` and `id`. A `create` or `replace` fails here for
   any key that no record type accepts. These failures give `invalid-marks`. Next come
   `mark-exists` or `mark-not-found`. Then the
   record's fields in order are `type`, a key its type does not take, `on`, each point before the
   shape's own rule, the text and the styles. For a note, `mark` checks that `at` holds two finite
   numbers, reads the text and styles, then checks the whole box for `mark-out-of-bounds`.
   Missing or malformed targets and labels that match no panel or more than one give `invalid-marks`.
   Other target errors are `panel-not-found` and `empty-board`. Malformed points give `invalid-marks`.
   For shapes other than notes, an outside point gives `mark-out-of-bounds` at the point check.
   For example, a `create` of a `line` with `fill`, a note's key, and an id the board already has
   fails with `mark-exists`.
5. `revision-exhausted` when the board is at revision 9223372036854775807.
6. `io` naming board.json when `mark` cannot write the new board.json or rename it into place, or
   finds board.json changed since it read the file under the lock, then
   `io` with the operation `flush` and the board's path when the folder's fsync fails.

A failure before the rename changes no byte of board.json. A `flush` error that names an image's
copy comes before the rename. One that names the board's folder comes after it: the new board.json
may already be in place and read. Do not run an `add` or a `mark` again on an error alone. List the
board first and compare it with what the command was to do: an `add` run again adds a second round,
and a `mark` run again after its batch landed fails with `revision-conflict`. A batch matches a
board by its revision number alone, so a different board folder put at the board's path at the same
revision accepts a batch made for the old one.

If the board file changes under the lock or the board folder flush fails, `mark` gives the
list command for the board you named. For `/work/b.tack` the message ends with
`Run tack list '/work/b.tack' and compare records before retrying.`

## Test images

```sh
.build/release/make-fixture /tmp/fixtures
```

Writes `fixture-01.png` to `fixture-81.png` and prints their paths: 74 images at 922x2054, one at
2860x2054, two at 732x1278, and four at 1300x709, 1300x714, 1300x648 and 1300x790. This is the
shape of the largest review board. Each image has noise, a 1 px grid, 1 px stripe targets in the
top-left corner, and its number in large type, so wrong sampling and wrong panels show. A fixed
seed drives the noise, so every run writes the same bytes (about 0.17 GB).

```sh
.build/release/make-fixture --count 300 /tmp/fixtures300
```

Writes `--count` images in the same mix, numbered from 1 with as many digits as the count has (at
least 2): `fixture-001.png` to `fixture-300.png` here, about 0.6 GB. Each shape other than 922x2054
gets its count above times the count divided by 81, rounded up; the last of those shapes then give
up one each until they make up 7/81 of the images, rounded; the rest are 922x2054. 300 gives 274 at
922x2054, four at 2860x2054, eight at 732x1278, four at 1300x709 and 1300x714, and three at
1300x648 and 1300x790. Image N has the same bytes whatever the count, as long as its shape is the
same. A count that is not a whole number from 1 to 10,000 (about 20 GB of images) exits 2 with a
message naming the limit, before anything is written.

## Bench mode

Bench mode plays a fixed path on a board and logs every frame the app draws, so a trace recorded
outside the app can check its frame times. Start it with two variables, which `tack open`
passes on to the app when it starts it:

```sh
TACK_BENCH=a TACK_BENCH_LOG=/tmp/bench/a.json tack open /tmp/bench/fixtures.tack
```

`TACK_BENCH` names the path, `b+coarse` and `c+coarse` playing `b` and `c` with coarse marks
(see Marks in bench mode), and `TACK_BENCH_LOG` is the absolute path of the log to write. Without `TACK_BENCH` the app runs as usual, whatever `TACK_BENCH_LOG` holds; with it,
the app stops with an error naming the variable when either is wrong. Quit any Tack
already running first: a running app keeps the environment it started with.

| Path | What it does |
|---|---|
| `a` | Actual Size and Zoom to Fit in turn every 0.5 s, for 8 s |
| `b` | Jumps to 25% with the board's top-left corner at the window's, then pans to its bottom-right corner in 4 s at a constant speed; ends 1 s after a frame at the pan's end reaches the screen with every panel in view sharp, or at 14 s if no such frame came before. The app loads no image or label before the path starts |
| `c` | Actual Size with the top-right corner of the board's last image at the window's centre; once a frame there reaches the screen sharp, 20 wheel notches in (to 32x) 100 ms apart, 1 s still, a pan of 400 device pixels a second for 2 s, 1 s still, 20 notches out. Not sharp by 10 s, the path ends there |
| `d` | Actual Size and Zoom to Fit in turn every 100 ms, each glide taking over the last, for 8 s; run `tack add` on the board while it plays |
| `e` | Window 1 comes to the front and plays `b`'s pan. Open more boards before the path starts. The path does not wait for images: send `SIGUSR1` once every window has written its `ready-N` file for it to start with them loaded |
| `f` | The window's frame moves from the screen's visible area to 1200 x 800 points and back, twice, 2 s each way; each frame draws the board fitted to the window's size. A frame with fewer panels in view than the board has is reported `INCOMPLETE`. The window resizes throughout, so there is no count on screen: frame timing is judged on the app's own deadlines alone |
| `selftest` | `a`, with the first display-link update due 3.25 s in or later skipped on purpose: the app presents no frame for it |
| `b+coarse`, `c+coarse` | `b` and `c`, window 1 asking for its marks one scale coarser while its camera moves |

In bench mode the app shows no blank board, starts, reopens and recovers no temporary board, and
takes no drops; New Board, Open Board…, Open Recent and Recover Temporary Boards… are off. The path of a
temporary board gets the window that says why nothing opened. Each window fills the built-in display's
visible area, and the app saves no window frame; with no built-in display attached, the app stops with a
message saying so.
Bench mode leaves out the board controls, the empty board prompt and image fades. Share…
and Export as PNG… are off. Loading and failed images show no symbol or words. Problems
appear in a strip at the bottom of the window instead of a card.
Windows take numbers from 1 in the order they open, never reusing a closed window's; window 1
plays the path. The app writes `<log>.shown-N` when window N first draws and `<log>.ready-N` when
it first draws every panel and every label; each file holds the app's process ID. When the app
receives `SIGUSR1` (`kill -USR1 <pid>`), window 1 comes to the front and the path starts at its next
frame that shows the board's panels with the window reading visible, once every board window open
has drawn a frame and laid out its board; its display link draws every frame until the path ends.
A path that starts anyway on a frame with no panels is reported `INCOMPLETE`. A path not started
5 s after `SIGUSR1`, or window 1 closed before it, ends the run: the app writes the log without a
path and `<log>.failed`, which holds its process ID and the reason on a second line (that window 1
had closed, or what the path last waited for and whether window 1 reads visible), and quits. In
`b` and `c`, `<log>.failed` can also come after the path started (see Marks in bench mode): the path
plays on and the app writes the log as usual.
Inputs reach the camera as a trackpad pan, a wheel notch or a menu key would. The path keeps to the
wall clock: each frame steps it to the display link's `targetPresentationTimestamp` for that frame,
which a frame that never reaches the screen moves on too. Except in `b` and `c` with marks (see
Marks in bench mode), the app writes the log once every frame of the path has its `presentedTime` and GPU times, or at its first check, made every 0.1 s on the main
thread, after 2 s have passed since the path ended, leaving empty any times still missing; ten
seconds after the path ends it quits. bench-report
names each path frame with no `presentedTime` and stops, as frames cannot be counted without them,
and gives the GPU maximum over the frames whose command buffer completed, with their count.

The log is JSON. For each frame of each window it holds the display link's target and presentation
times, when the update reached the app, the CPU's encoding time, the time read as the drawable's
`present()` returned, the drawable's `presentedTime`
(0 when it never reached the screen), the command buffer's `gpuStartTime` and `gpuEndTime`, the
camera, the panels whose image is in view and the labels in view, how many it drew and how many
it drew sharp (at the level its size on screen needs, or above; a panel with only its label band in
view counts in the labels alone), the textures uploaded and their bytes, and
`MTLDevice.currentAllocatedSize`. It also holds the wall-clock and
media-clock times read together at launch, the path's first and last presentation times, the
self-test's skipped update, the windows open when the path started, when the main thread was busy
outside the display-link callbacks, when each thumbnail's and label's pixels were ready to upload,
and what macOS reported about the windows and the app: a window
covered or visible again, a window closed, the screen a window is on (name, display ID, maximum
refresh rate, size and scale), a window resized (its new size in points), the displays changing,
and the app becoming active or inactive. The
measured window's state, covered or visible, is also logged at the path's start. Times are seconds
on the media clock, the one `CACurrentMediaTime()` reads.

The app emits signposts in the Points of Interest category of subsystem `com.hexul.tack`,
in bench mode and out of it: an interval for each frame's encoding (`encode`), each frame's batch
of uploads (`upload`), each thumbnail loaded (`thumbnail`, its end message `file` when read from its
thumbnail file, `decoded` when decoded from the image, or `failed`), each larger level decoded
(`decode`) and each label drawn (`label`), and events
when the display link pauses and resumes and, in bench mode, when `SIGUSR1` arms the path and
when the path starts, skips an update and ends. Each of those events' message is its media-clock
time. Bench mode also emits each window or app event (`window or app`), its message the event's
kind, window number and detail. A frame the GPU did not finish emits `GPU error`, its message the
number of textures the frame uploaded and the GPU's reason; only a frame that uploaded something
fails textures.

```sh
.build/release/bench-report --opened 1765958400.25 /tmp/bench/a.json
```

prints, for window 1 within the path: the updates late against the app's own deadlines, each with
the deadline it missed and by how much, and whether frame timing passes (not judged in a run that
prints `VOID` or `INCOMPLETE`, which does not count); then, as readings of the
Mac that nothing judges, frames shown, dropped and long; the longest; the median, how often the app's
frames changed on screen, which is not the display's refresh rate: a display at 120 Hz that shows
the app every other refresh gives the median a 60 Hz one does, and the trace's display intervals
give the rate; each long frame, named by the
update shown after it, with that update's encoding time, GPU time, uploads and panels in view (the
long frame's own update and the work between the two are in the trace); when the self-test's skip
fell and whether it shows on screen as a long frame; the longest encoding and GPU times, with the
frames the GPU maximum leaves out for each reason; the worst time to sharp after the camera stops;
the memory Metal allocated (`MTLDevice.currentAllocatedSize`) at the path's start and its peak; the
memory budget for the windows open at the path's start, with each window's size and the budget's
parts; and each window and app event, timed from the path's start, a window's resizes in one line
with their count and first and last size. In a path in which window 1 resized, bench-report prints
none of the readings on screen, nor the stops: it says why instead (see below). The budget is the bar for the
whole process's peak footprint, which `footprint` reads from outside the app; Metal's allocations are only part of it.
It adds a measured 36.6 MB for the process beside its drawables (three empty boards in 3600 x 2260
windows at rest: a 136.3 MB footprint less the 3 drawable surfaces the windows held); 369.1 MB of
Metal driver working memory, which the footprint charges and Metal's allocated size leaves out
(192 MiB while render passes run and 160 MiB while blit passes run, each given back once that work
stops; seen in three runs of scenario e and in probes without the app, and not shown to be the same
in every process); 64,881 B of the process's own memory per panel (900 panels open
held 58,392,864 B beyond the base in one run, divided by 900 and rounded up; how it grows with the
number of panels is not measured); a 256-pixel
thumbnail and a label per panel, counting the panels each window's board lays out at the path's
start; five drawables per window, each the size of its window (three windows on the built-in
display held 15 drawable surfaces in scenario e); the larger levels the window that can
need the most can need at once (see Memory); and one decoded full image per decode thread.
`--opened` takes the wall-clock times (seconds since 1970) at which `tack open` ran for windows
1, 2 and so on, comma-separated, and adds each window's cold open: the time to its first frame with
every panel drawn, from its thumbnail at least, and every label drawn, and on the way the time to
its first frame, to its last thumbnail's pixels made and to its last label's. Only pixels made by
the time that first complete frame began encoding count, and every one when no frame drew
everything; an image that failed to load was not made.
An empty field, `nan` or an infinity in `--opened` exits 2 with a message, before the log is read.
For each window open when the path started or when bench mode wrote the log, and each that made a
thumbnail or a label, bench-report also prints how many times it made a thumbnail and for how many
images, how many of those images it read from their thumbnail files and how many it decoded, how
many of its thumbnail reads waited for a slot, and how many slots it held when bench mode wrote the
log (see Memory). An image made more than once, its pixels dropped and made again, counts once. A
window holds slots only for thumbnails: while a read runs and while its pixels wait for a frame to
upload them and complete. A window at rest holds none, and so does one that is drawing while only
larger levels load, which take no slot. For a log from a build that did not record these, it says so
in their place, and without images it counts each time.

The bar for frame timing is the app's own deadlines. An update of window 1 in the path is late when
the app presented nothing for it (the self-test's skip, or an update the log has no frame for:
updates are numbered without gaps), when its `present()` returned after the display link's
`targetTimestamp`, or when its command buffer's `gpuEndTime` came after its
`targetPresentationTimestamp`. The log holds the time read as `present()` returned, the latest the
call can have been made, so a call made just before the deadline that returned after it counts as
late. An update is late too when its `targetTimestamp` comes more than 1.5 refreshes at 120 Hz
(12.5 ms) after the previous update's, and the main thread was busy for 1 ms or more over the
deadline of a refresh the display link never offered in between: one refresh after the previous
target, and each refresh after that up to half a refresh before this one. Bench mode logs when the
main thread is busy, from the main run loop waking to its next sleep, without the display-link
callbacks, whose own time the `present()` deadline judges. Such a gap with no busy span of 1 ms or
more over a skipped deadline, or one after the app paused the link, is reported, not judged: the run
loop also wakes for tens of microseconds at a refresh the link skips for its own reasons. Frame timing passes with no update late; the
self-test passes when its skip is the only late update, which shows the check catches a miss.
Whether a drawable presented in time then reached the screen is up to macOS: the frames shown,
dropped and long are reported, not judged. While a window resizes, Metal gives the frames it draws
a `presentedTime` of 0, which its documentation reads as not presented or dropped, though the board
keeps redrawing on screen (seen by eye in scenario `f`, on the built-in display). So in a path in
which window 1 resized, as `f`'s does, there is no count on screen: frame timing there is judged on
the app's own deadlines alone.

On screen, a frame is long when it stays there more than 12.5 ms, 1.5 refreshes at 120 Hz: from its
`presentedTime` to the next frame's. Only frames that reached the screen count; a drawable dropped
between two frames on time hides nothing, and one that does shows as a long frame. The time across
a pause of the display link is not a frame. Each long frame names its causes: a drawable dropped
before it, the frame after it shown half a refresh or more after the moment it was drawn for,
refreshes the display link never offered (no update for more than 1.5 refreshes), or the
self-test's skip. The self-test's skip shows when the next frame that reached the screen is long.
A run is void, and bench-report prints `VOID` with the reason, when the measured window is covered
when the path starts (its last change before the path's first frame was a cover) or at any time in
the path, or the displays change during it. A run does not count either when bench-report prints
`INCOMPLETE` with what the scenario did not do: a path that started on a frame with no panels, one
in which fewer than two frames reached the screen (no frame time to count) unless window 1 resized
in it, frames whose GPU
deadline cannot be checked (named apart: those whose command buffer never completed before the log
was written, and those that completed with zero GPU timestamps), `c` with no 32x frame that reached
the screen, `d` whose window drew fewer than 50 more panels in the path than on its first frame
(the add is 50 images), `e` with fewer than three windows open when its path started (counted at
the update that starts it, before its first presentation), or with one of them closed at or before
its end,
`f` naming each frame in the path that shows fewer panels than its board has.

The camera stops when two or more frames in a row draw the same camera after a frame that drew
another; its time to sharp runs from the
first of those frames to the first with every panel in view sharp and every label drawn.

### Marks in bench mode

`b` and `c` measure window 1's marks too. On a board with marks, `b` and `c` play them full: every
frame asks for its marks at the scale its camera needs, the power of two at or above the camera's
scale, at most 32x: 4x for a camera at 2.01x. `b+coarse` and `c+coarse` play them coarse: a frame
drawn while the camera moves (a gesture, its momentum or a glide) asks for them one power of two
below that, 2x at 2.01x, over a set of marks already shown with no newer set waiting; at rest, while
a newer set waits, and before any set shows, a coarse run asks for the scale its camera needs. The
scale a frame asks for is not always the scale it draws: until the tile a cell asks for is ready,
either run draws the cell from a coarser tile it has ready, such as a 1x tile at 2.01x, or from the
finer tiles inside it. In either run a glide also paints the tiles of the view it ends at, at the
scale that view needs, which no frame asks for until one needs them (see [The app](#the-app)); among
the painted tiles a frame uploads, those of the camera the path starts at go after the frame's own
and ahead of the glide's, until the path starts: the app follows that camera's tiles only till
then. Plain `b` or `c` on a board without marks is the
control, which has no marks to measure; `b+coarse` or `c+coarse` on one ends the run as a path that
did not start does, `<log>.failed` saying the board has none. A suffix other than `+coarse`, or
`+coarse` after another path, stops the app with an error listing the values `TACK_BENCH` takes.

With marks, window 1 makes the tiles its path's first camera needs before the path starts: `b`'s
jump to 25% with the board's top-left corner at the window's, or `c`'s Actual Size with the top-right
corner of the board's last image at the window's centre. The app writes `<log>.overlay-ready-1`,
once, when the set of marks it read last is the set the window displays, and the GPU has finished
the upload of every tile that camera needs of it, a tile with no ink in it included. The file holds
the app's process ID and, on a second line, the revision of those marks, each line ending in a
newline. It says nothing of images and labels, which `ready-N` covers, and it stands for the tiles as
they were before the path. Send `SIGUSR1` after it appears. The path starts only on the marks, view
and first camera the file stands for, every tile still ready; otherwise, or when the app cannot make
a tile, the run ends as a path that did not start does, `<log>.failed` saying why.

Once the path has started, the run does not count when window 1 takes another revision of its board
(in the control too). With marks, the app also checks what each frame of window 1 hands the GPU,
from the path's first frame until it writes the log. The run does not count when:

- the path's first frame draws another camera than the one the file stands for, or any cell from a
  tile other than its own;
- the window's view changes;
- a frame displays or draws marks of another set or revision;
- a tile's bitmap is not where its cell and scale place it, or its cell does not hold the square
  drawn;
- a frame draws a square that no cell it needs asks for;
- a frame draws a tile from a texture other than the one ready for it;
- a tile's scissor is not the pixels its square on the board in view projects to.

The first frame can pass the tile check when the plan includes every tile but a smaller drawable
clips a whole edge tile out of the draw. The check can accept a tile from the certified set even
when the frame names no displayed set. The check can miss a finer tile drawn wholly outside the
board when the frame needs its parent cell.

The app writes `<log>.failed` once, with the first reason, the path plays on and the app writes the
log as usual.

After the path ends, a run with marks keeps drawing window 1's final camera without moving it until
a frame on screen at least 250 ms after the first frame of the final hold has reached the screen,
and every frame the log needs has its `presentedTime`. The final hold is the frames on screen at rest with
one camera that the window's frames end with. The log needs every frame of window 1 from the path's
start through that frame, or through the path's last frame when that one is later. The app writes
the log once each of them has its `presentedTime`, its GPU end time and the GPU's verdict on its
marks, and every frame of the path its GPU times: `markRecovery` is then `complete`. Otherwise it
writes the log at its first check, made every 0.1 s, at or after the deadline, 2 s after the path's
logged end: `markRecovery` is then `timeout`, and the log can have no final hold of 250 ms. Either
way the log holds the run as it stood at the deadline, without a time or a verdict that a frame's
handler brought later. The app quits ten seconds after the path ends either way. For a complete log,
bench-report scores marks and recovery through the last required update. It checks the structure of
later frames too. If it rejects the log, it can still report failures those frames prove in motion.

The log of a `b` or `c` run adds `markPolicy` (`full`, `coarse` or `controlFull`, the control) and, on
each frame, `moving`, whether its camera moved: a gesture, its momentum or a glide. A run whose path
ended adds `markRecovery`, how the tail ended (`{"complete":{"lastUpdate":N}}` with the last update
the log needs, `{"timeout":{}}`, or `{"unmarked":{}}` for the control). A run with marks whose path
started adds `markedBoard`: the revision of the marks the path plays, the board's bounds as edges in
scene pixels and window 1's view in device pixels. On each frame of window 1 from the path's start it
adds `overlay`: `displayedRevision`, the revision of the set of marks the window displayed in the
frame, or `"none"` when it displayed none; `completion`, `pending` when the GPU had not finished the
frame by the time the log stands for, `succeeded` or `failed`; and `regions`, one for each tile it
drew through a scissor that holds a pixel of the board, in the order drawn: the part of the board in
view the tile's square covers, as edges in scene pixels (`rect`), and the scale the app painted the
tile at (`sourceScale`). A frame can name a revision and have no region, as when its view shows none
of the board.

For a `b` or `c` log whose path started, bench-report prints lines starting `marks` before it stops
for frames with no `presentedTime`: the scenario and policy; for a run with marks, the board; each
update in motion whose marks fail, with why; for a control or a log that does not show a run with
marks, the first fact it lacks, if any (`mark evidence incomplete`); for a coarse run, how many
updates in motion drew a coarse tile; and a verdict. An update in motion passes when its frame
displayed the revision measured, the GPU finished it, and its regions cover the device pixels of the
board in view exactly once: none outside it, none over another and no pixel left out. bench-report
puts the board in view and each region through the rounding the app cuts a tile to, so a strip that
covers no pixel's centre counts for nothing. Each region must also lie within one cell of its tile's
scale, a power of two up to 32x. A fact the log lacks does not hide a failure it shows: bench-report
prints the failure and rejects the log. A coarse run counts an update as coarse only when a tile one
scale below the one its camera needs covers part of the view; a coarser tile standing in does not
count, and a coarse run with none is not judged. `marks FAIL` comes with any update that fails. `marks
not judged` comes with a fact missing from a control or a log that does not show a run with marks,
when no update in motion showed the board, and, with the reason after a colon, when the run cannot
pass whatever its frames drew, for the reasons after the recovery verdict. `marks pass` comes
otherwise. A control prints `marks: unmarked control`, and a log from a build that did not record
marks, with none of these fields, `marks: mark evidence not logged`; a log with some of them and not
others is incomplete, and bench-report rejects one that shows a run with marks.

Then, for a run with marks, lines starting `recovery`: each hold, with how long after its first frame
at rest a frame first drew full marks, the worst of them, and a verdict. A hold starts at the first
frame on screen at rest after a frame logged in motion, and lasts while the frames on screen draw its
camera at rest; one shorter than 250 ms is no hold. A frame draws full marks when it displayed the
revision measured, the GPU finished it, its regions cover the board in view exactly once and the app
painted every tile at the scale its camera needs or finer. A hold recovers in time within 250 ms, 250
included, by the `presentedTime` values as logged; the report prints them in whole microseconds. A
frame that never reached the screen does not count. A hold misses once a frame reached the screen
after its 250 ms with no full marks before it. The hold then fails, and its line ends `first full time
unknown` when a frame after the miss may have drawn full marks on screen first: one with no
`presentedTime`, or one that lacks a fact. A late recovery also has no known time if an earlier frame
with no presentation time could have started the hold with less than full marks. A hold's time is not
known when the log cannot tell whether an earlier frame drew full marks on screen: a frame with no
`presentedTime`, or one within the 250 ms that lacks a fact, as a frame the GPU had not finished does.
Nor is it known when a frame with no `presentedTime` may have started or ended the hold, or when a
frame of the hold displayed another revision or names none. A hold that seems to miss is not known to
when a frame at rest just before it, with no `presentedTime`, drew full marks: on screen, it started
the hold with full marks. The worst time is `never` when a hold never drew full marks, and `not known`
when any hold's time, or a missed hold's first full time, is not known. bench-report prints `recovery
FAIL` when a hold missed, `recovery not judged` when there was no hold, when a hold's time is not
known or when the run cannot pass, and `recovery pass` otherwise.

Neither verdict is a pass when the run is `VOID` or `INCOMPLETE`, when `markRecovery` is `timeout`, or
when the board's marks are not revision 2, the fixture's. What the frames prove failed still prints
`FAIL`. When bench-report accepts a log whose tail timed out, it also prints `mark tail timeout`.

bench-report rejects the log of a run with marks that a run cannot have written: one that lacks a
fact such a run always writes, or whose facts cannot all be true. It checks, in this order:

- The measured window is window 1.
- `markPolicy` is `full` or `coarse`, `markedBoard` is there with each side of its view above 0 and
  at most 16,384 device pixels, and `markRecovery` is `complete` or `timeout`.
- No two frames of window 1 from the path's start on have the same update.
- Each frame of window 1 from the path's start on has `moving`, `overlay`, and the overlay's
  `displayedRevision`, `completion`, `regions` and each region's `sourceScale`. Its GPU times agree
  with `completion`: a `pending` frame has neither `gpuStart` nor `gpuEnd`, and a `succeeded` or
  `failed` frame has both.
- A complete tail's `lastUpdate` is an update of the run, at or after the path's last update, and
  every frame through it has a `presentedTime` and is not `pending`.

For the first check that fails, bench-report writes one line to stderr: `bench-report: invalid marked
log: window W update U FIELD: REASON`. U is the frame's update, the path's last update for a tail that
stops before it, and the path's first update for a fact about the whole run; it reads `update
unavailable` when the log has no frame from the path's start on. The reason for a missing field is
`mark evidence incomplete`. The report then prints no verdict on the marks but `FAIL`: each update in
motion whose own frame proves its marks fail, with `marks FAIL`, and each hold that the frames before
update U prove missed, with `recovery FAIL`. A hold those frames stop short of, with no full marks
among them, ends `first full time unknown`. The rest of the report follows, and bench-report exits
with status 1. A control, a log from a build that did not record marks, and a log that records only
`moving` are not rejected. When a missing fact about the whole run puts the fault at the first update,
bench-report can omit a recovery failure that later intact frames prove.

When `<log>.failed` lies beside a log whose path started, bench-report names the file and its reason
and exits with status 1 for any scenario. For a run with marks it prints `not judged, the run wrote
<log>.failed` for both verdicts if the log passes the structural checks. If it rejects the log, it
prints that line only for a verdict whose failures it reports. A control keeps its line `marks:
unmarked control`. A log without a path stops bench-report before any of these lines: it says the path
never started and exits 1. A `+coarse` run on a board without marks ends that way. bench-report reads
any `<log>.failed` there as this run's: give each run a log path no earlier run used.

### Traced bench matrix

`scripts/bench-marks` runs the bench paths of Marks in bench mode under `xctrace record`, one launch
after another, and keeps each launch's evidence: the bench log, four tables exported from the trace,
the app's peak footprint, bench-report's report and `bench-marks-report`'s judgment. It never asks
for input between launches. It cannot run on a Mac without a built-in 120 Hz display, and the tests
never run it.

The script refuses every live collection. Once it has checked its arguments and resolved the `FIXTURES`
and `OUTPUT` paths with `realpath`, and before it creates or opens `OUTPUT`, runs any other tool or starts
the app, the script exits 2 with `ERROR PREFLIGHT: live collection is blocked until these gates are met:` and one
line for each gate it cannot meet. No flag skips a gate:

- **Placement.** No approved, bounded probe shows that the recorder writes its raw trace to
  `RUN/tmp/`, the `TMPDIR` the script gives it, and nowhere else.
- **Supervision.** No supervisor holds the recorder and its helpers from their start through their
  signals and reaping.
- **Start.** Tack offers no start handshake bound to the launch. The script sends no signal to a
  process by its ID alone, so it cannot start a path.
- **Geometry.** Tack logs no measured tile dimensions or render scales for window 1.

The rest of this section describes the collection the script runs once it meets every gate.

#### Before a run

- A release build of this checkout: `swift build -c release` and `scripts/build-app release`. The
  script uses `.build/release/Tack.app`, its helper `Contents/Helpers/tack`, `bench-report` and
  `bench-marks-report`, and refuses to start without them.
- The built-in display attached and running at 120 Hz, the window area uncovered, no Tack running,
  and no `xctrace` or Instruments running. The script quits nothing: it stops with a preflight error
  instead.
- `xctrace record` allowed to record without a prompt, with the Metal System Trace template and the
  Points of Interest and Activity Monitor instruments listed by `xctrace list`.
- Free space for every launch's recording, read before each launch: the script keeps every trace
  bundle and raw trace, about 8.3 GB a launch at the allowances below, so smoke needs about 33 GB in
  `OUTPUT` and the matrix about 300 GB (see Space and the raw trace).
- A fixture folder, made once as below.

#### Fixtures

Run this block from the checkout root as a shell script, with a new absolute folder as its only
argument. It builds the release products, makes 300 images in one 20-column round on a control
board at revision 1, writes two batches of 2,000 marks (`dense` spread over every panel, `corner`
on the last panel), and clones the control board twice per batch with `cp -cR`: one clone stays at
revision 1, the other takes the batch and lists at revision 2. `cp -c` clones only within one
volume, so the clones share their images' storage; one fixture folder took about 3.83 GB and 40 s,
22 s of it the release build.
At size 8, each 700 px wide note is 601.6 px tall and fits every panel with a 10 px inset.

```sh
set -eu
[ "$#" -eq 1 ] || exit 2
run=$1
case "$run" in /*) ;; *) exit 2 ;; esac
mkdir -m 700 "$run"
swift build -c release
scripts/build-app release
tackbin="$PWD/.build/release/Tack.app/Contents/Helpers/tack"
.build/release/make-fixture --count 300 "$run/images"
"$tackbin" new "$run/control.tack"
"$tackbin" add "$run/control.tack" -c 20 "$run"/images/fixture-*.png
"$tackbin" list "$run/control.tack" > "$run/before.json"
mise exec python@3.14 -- python -I - "$run" <<'PY'
import json, pathlib, sys, uuid
root = pathlib.Path(sys.argv[1])
b = json.loads((root/'before.json').read_text())
assert b['revision'] == 1 and not b['marks'] and len(b['rounds']) == 1
panels = b['rounds'][0]['panels']
assert len(panels) == 300 and b['rounds'][0]['columns'] == 20
for name in ('dense','corner'):
    ops = []
    for n in range(2000):
        p = panels[n % 300] if name == 'dense' else panels[-1]
        f = p['imageFrame']
        x = 0 if name == 'dense' else f['width'] - 120
        y = 0
        op = dict(op='create', id='m-'+str(uuid.uuid4()))
        if (n // 300) % 2:
            op['on'] = 'board'
            x += f['x']
            y += f['y']
        else:
            op['on'] = p['id']
        if n < 128:
            left = 10 if name == 'dense' else f['width'] - 710
            op.update(type='note', at=[left,10], size=8, width=700,
                      text=('word '*1639)[:8192])
        elif n < 256:
            op.update(type='pen', width=10,
                      points=[[x+10+i%100,y+10+80*(i%2)] for i in range(512)])
        else:
            op.update(type=['rect','circle','line','dashed','arrow'][(n-256)%5],
                      width=10, to=[x+110,y+110])
            op['from'] = [x+10,y+10]
        ops.append(op)
    assert len({o['id'] for o in ops}) == 2000
    (root/(name+'.json')).write_text(json.dumps(dict(revision=1,ops=ops)))
PY
for name in dense corner; do
  cp -cR "$run/control.tack" "$run/$name-control.tack"
  cp -cR "$run/$name-control.tack" "$run/$name.tack"
  "$tackbin" mark "$run/$name.tack" "$run/$name.json"
  "$tackbin" list "$run/$name.tack" > "$run/$name-list.json"
done
```

Before every collection the script checks the folder: `before.json` and both `-control.tack` boards
at revision 1 without marks, and each `WORKLOAD.tack` listing as `WORKLOAD-list.json` at revision 2,
with the marks of `WORKLOAD.json` in order. Before and after every launch, outside the recording, it
checks again that those files, each board's `board.json` and every image a `board.json` names hash
as they did when the collection started, and that the copies in `OUTPUT/fixture`, which the analyzer
reads, still match them. A board or `images` folder that is a link, an image named outside
`images/`, or an image that is missing or is not a regular file stops the collection. Reading every
image before a launch leaves it in the file cache, so the launch does not load its images cold.

#### Running it

```sh
scripts/bench-marks --smoke FIXTURES OUTPUT    # four launches
scripts/bench-marks FIXTURES OUTPUT            # the matrix: 36 launches
```

Both paths are absolute. `OUTPUT` is a new path outside `FIXTURES`; the script makes it with mode 700
and holds `OUTPUT/.lock` while it runs. The matrix visits `corner` on `c`, `corner` on `b`, `dense` on
`c` and `dense` on `b`, and plays three trials in each: coarse, control, full; then control, full,
coarse; then full, coarse, control. Each run's name is `WORKLOAD-BASE-POLICY-TRIAL`, as `corner-c-coarse-1`.
Control plays `WORKLOAD-control.tack` with plain `b` or `c`; full plays `WORKLOAD.tack` with plain
`b` or `c`; coarse plays `WORKLOAD.tack` with `b+coarse` or `c+coarse`. Smoke plays trial 1's coarse
launch of each block. Before the matrix's first launch the script prints
`WATCH ONCE corner-c-coarse-1`: watch that one launch on the screen.

Each launch starts `xctrace record` with `--all-processes`, waits for it to report that tracing
started, opens the board with the helper, waits for the app's markers and checks the process they name,
starts the path over the start handshake the Start gate names, and refuses the launch while the app
offers none, never with a signal to that process's ID; waits for the log, reads `footprint` once for the
same process, then stops the recording with one `SIGINT` and exports `toc.xml`, `refresh.xml`,
`time-info.xml`, `signposts.xml` and `footprint.xml` from run 1 of the trace. It then runs
bench-report and `bench-marks-report` on the launch's folder. Each wait has its own limit: 30 s for
the recorder to start tracing, 90 s for the markers, 30 s for the log, 600 s for the recorder to save,
45 s for each export and each report, and 30 s for the app to quit itself. A wait that ends past
its limit is a timeout, `timeout PHASE after Ns`, even when the process it waited for then finished.
Each phase sets how a timeout ends the launch, whether the limit passes during a wait or a completion
comes after it: `INVALID` for the markers, the log and the app's quit, `ERROR` for the rest, and
`phases.jsonl` records the phase's outcome as `timeout`. The log's 30 s count from just before the
start of the path. Each tool the script waits on, such as `jq`, `df`, `ps` or `xmllint`, gets 45 s:
a timer its own process sets then ends it, the script signals nothing for it, and the step that ran
it fails as if the tool had failed. A launch whose `analysis.json` `jq` cannot read in time ends
`ERROR`. The `realpath` reads of the script's two arguments, its `perl` steps (clock reads, renames,
marker checks and the start of each timed tool) and its short sleeps have no such limit. The reads
of `toc.xml` stop where the export's 45 s end, and one stopped there is the export's timeout. The
`ps` that checks a child during a wait stops where the wait's limit ends, and the wait then ends as
its timeout. The script signals only the
processes it started: a child past its limit gets one `SIGTERM`, and the script reports one still
running 5 s later and records it in the manifest's `leftRunning` with its `PID` and start time. When a signal
does not go out, the report names the step that stopped it: `ps` shows the process is not the script's child,
`ps` cannot tell, or `kill` could not deliver it. It never signals Tack to quit; Tack quits itself after its
path. When a launch ends before it identifies the Tack it opened, the run records `tack.identity` as
unresolved, and when `pgrep` finds a Tack process, or cannot look, it reports that Tack may still run and
records `tack.possiblyLeftRunning`. The next launch refuses to start while any Tack process runs.

Every launch, control included, must measure window 1 at the collection's geometry: the last screen
and the last size `frames.json` records for window 1 at or before its path start, and the tile size
and render scales `bench-marks-report` read, all equal to the collection's first judged launch's. A
launch that lacks any of them is `INVALID`. Every launch with marks must also have the same drawable
size. Between launches the script also checks the built-in display, the app's executable and
`default.metallib`, the helper, both reports and the script itself against the collection's.

`OUTPUT` then holds `manifest.json` (the schedule, settings, tools, limits, space readings, every
attempt and every recording kept), `fixture/` (copies of the five JSON files), `summary.tsv` and one
`attempt-NNN` folder per invocation, with one folder per launch: `capture.trace`, `tmp/` with the raw
trace, `frames.json` and its markers, the five exports, `footprint-peak.txt`, `context.json`,
`open.json`, `report.txt`, `report.err`, `analysis.json`, `analysis.err`, `record.log`,
`stderr.log` and `result.json`, which gathers the launch's facts, timed phases, events and analysis.

The script prints the table, also saved as `summary.tsv`, with one row per scheduled launch and these
columns, `-` for a value not known:
`run attempt pid policy late lost holes peakBytes budgetBytes worstRecoveryMs coarseUsed status cause`. Status is `PASS`, `MISS`, `INVALID`, `ERROR` or `NOT_RUN`; a preflight failure adds a
`PREFLIGHT` row. A refusal before the attempt starts, such as a tool missing from `PATH` or a collection
in `OUTPUT` that cannot restart, writes nothing in `OUTPUT` and prints the header and that `PREFLIGHT`
row alone, with no usage line. When the script cannot write `summary.tsv` or the manifest at the end, it
still prints the table from `manifest.json`, and an exit of 0 or 3 becomes 1. Each row in `manifest.json` also records `published`: `false` when the
script could not write the launch's `result.json`. A `PASS` or `MISS` launch whose `result.json` the
script cannot write ends `ERROR`. The first launch that ends `INVALID` or `ERROR` stops the collection; a `MISS` does not.

| Exit | Meaning |
|---|---|
| 0 | Every launch ran with valid evidence and no control or coarse launch missed a threshold |
| 1 | A launch ended `INVALID` or `ERROR` |
| 2 | Bad usage, or a preflight check failed |
| 3 | Every launch ran, and a control or coarse launch missed a threshold |
| 130 | The operator interrupted the run |

A full launch's `MISS` shows in the table and does not set exit 3. No exit code approves anything on its
own, and smoke never approves activation.

#### Restarting

Once you know why a launch ended `INVALID` or `ERROR`, run the same command with the same `OUTPUT`. The script
restarts only a stopped collection in the same mode, with the same schedule, tools on `PATH`, build,
fixtures, display and system, in an `OUTPUT` this user owns with mode 700, while every `PASS` or
`MISS` row still has the `result.json` that gives it, and only once every process an earlier attempt
left running has exited: `ps` must show no process with its `PID`, or one that started at another time. A
process recorded with no start time, or one `ps` cannot read, keeps the restart refused, as does a
recorder left saving past its limit, which the manifest's `leftRunning` records too. Each attempt takes the
first number past the manifest's highest whose `attempt-NNN` folder does not exist yet; a folder that no
attempt in the manifest names stays untouched. In a new `attempt-NNN` folder it reruns the first triplet with a launch that
has no `PASS` or `MISS` (smoke: that one launch) and goes on from there; earlier triplets keep their
results. A rerun launch whose earlier result was `MISS` moves
that result to the manifest's `priorMisses` in the same write as its new row, and the exit counts it. A collection whose first attempt stopped before it read the settings takes the next attempt's. A changed build or fixture needs
a new `OUTPUT` and the whole schedule.

#### Space and the raw trace

A recording leaves a raw kernel trace of about 5.5 GB beside the trace bundle. The script takes the one
`.ktrace` file in `RUN/tmp/`, this user's, with one link, made and last changed during the recording,
as the raw trace. It counts the `.ktrace` files that appear in the user temporary folder and never
touches them, on every path, a claimed raw trace included: `result.json`'s `ktrace.outsideOutput` gives
their count and bytes, the time it read them, and how many changed in the 5 s before, which a writer may
still be growing. When it cannot read the folder, the count is `null`, unknown rather than 0. Those
files never count toward a claimed raw trace: `files.ktraceBytes`, `ktrace.claimed.bytes` and the raw
trace's high water take the claimed file's bytes alone, and other entries in `RUN/tmp/` go in
`ktrace.otherEntries`. A launch that stops before it claims a raw trace reserves what `RUN/tmp/`
holds and the outside files' bytes, each raising the raw trace's high water, since the recorder may
have written there. A launch whose raw trace is not in `RUN/tmp`, or is not alone there, ends `ERROR` and
keeps every file, as in:
`the recorder left no raw trace in RUN/tmp; N .ktrace files of B bytes appeared in the user temporary folder during the recording; all kept`.

The script removes no recording. Every launch, a `PASS` included, keeps `capture.trace` and `RUN/tmp/`
with its raw trace, so you can export and judge the trace again. `result.json`'s
`recording.retained` and an entry in the manifest's `retained` list name each with its path, identity
and bytes, beside the free space read with them kept. A launch records them once, and counts them
recorded only when the manifest holds its entry: a launch that cannot write the entry or its fact
ends `ERROR` and tries once more as it stops, and its recording stays either way. Delete them only once someone has read the
recording again from them and the recording's owner has approved the deletion.

Before each launch the script reads the free bytes of `OUTPUT`'s volume, the user temporary folder's
and the Data volume's. A launch's peak is the bundle (1,740,000,000 B), the raw trace
(5,523,620,184 B) and the exports (1 GiB), each raised to the largest this `OUTPUT` has measured, plus a
1 GiB margin; for the raw trace that is a claimed trace's bytes, or a stopped launch's reserve. `OUTPUT` and the temporary folder, counted once when they share a volume, each need that
peak plus a floor of 10 GiB or three times the largest bundle measured, whichever is larger:
20,148,522,072 B at first. The Data volume needs the peak plus the 8 GiB stop line: 18,001,038,424 B
at first. The script takes these readings last before each launch, once it has hashed the fixtures, so
they count every recording the collection already keeps. A shortfall stops the collection with exit 2
and a line such as
`ERROR PREFLIGHT: RUN-ID OUTPUT free bytes AVAILABLE below required NEEDED`. The script also stops
when the Data volume, `OUTPUT`'s volume or the user temporary folder's holds under 8 GiB, or when it
cannot read one: every 5 s of a wait, and just before the recorder and Tack start. A launch that already stops
keeps reading: it reports a low reading once, on the console and as `space.lowWhileStopping` in
`result.json`, and goes on stopping. A reading every 5 s cannot cap what a recorder writes between
two readings.

After a clean smoke `OUTPUT` holds four launch folders, each with its trace bundle, raw trace and five
XML files.

#### Judging one launch

```sh
.build/release/bench-marks-report RUN_DIR PID BASE POLICY
```

It judges one launch folder: `RUN_DIR` absolute, `PID` the app's process ID, `BASE` `b` or `c`, `POLICY`
`control`, `full` or `coarse`. It prints one JSON object and exits 0 for `PASS` or `MISS`, 1 for `INVALID` or
`ERROR`, and 2 for bad usage. The runner accepts only one object naming that launch's run, `PID`, base and
policy, with a status its exit allows.

- **App evidence.** The bench log's verdicts by bench-report's own rules: deadlines (`late`), marks
  (`holes`, `coarseUsed`) and recovery after each hold (`worstRecoveryMs`), and `report.txt` must
  show every verdict line bench-report prints for that log and no other, and, once those match,
  every line of the groups they close: the board, each failed update, the coarse tally, each hold, the
  worst hold and each late update. A log with a value outside
  the range a launch can write, such as an update number past 1,000,000 or a time past 10^9 s, is
  `INVALID` before any check reads it.
- **Tiles.** `frames.json` must hold `tileGeometry`: `window` and `path` equal to the log's measured
  window and path, `tileWidth` and `tileHeight` in device pixels above 0, and `renderScales`, each
  finite and above 0. Without it, or with any field missing, out of range or another launch's, the
  launch is `INVALID`, the field named last so a launch that failed otherwise keeps its cause. The
  analysis prints it as `tileGeometry` with its source. Tack does not log it yet, which the Geometry
  gate names.
- **Refreshes.** Window 1's motion on the built-in display's VSync requests, matched at the decimals
  `frames.json` writes through the trace's clock (`time-info` and the one `bench armed` signpost,
  within 10,000 ns), each request within 1,000 ns of a presentation, both inclusive. Motion takes
  window 1's frames whose presentation target lies in the path, both ends included, at those decimals:
  a target such as 11.00000000000000001 s, which reads as the 11 s end in binary, adds no span and no
  refresh. The app evidence reads the path in binary. A gap off 120 Hz by more than 1,000 ns leaves
  `lost` unknown. The clock, the motion and the requests are each read on their own, and the
  analysis names every one that fails; with any of them unread, `lost` and the gap readings
  `refresh.gaps`, `gapMinNs`, `gapMedianNs` and `gapMaxNs` are null, and a gap count measured as 0
  stays 0.
- **Memory.** `phys_footprint_peak` from `footprint` against the log's budget, with Activity Monitor's
  samples of the `PID` from the launch through the last frame as a cross-check. With the clock
  verified, a launch the clock cannot place before the last frame, or samples that end before it, give
  `INVALID`. A proven overrun stays a miss when the samples cannot cross-check it. `samplesRead`
  counts the `PID`'s samples in `footprint.xml` wherever the clock puts them, null when the file was
  not read. `sampleCount` counts those in the window, and `sampleGaps` lists each stretch of the
  window between two of them that no sample covers, as `startNs`, `endNs` and `durationNs` in trace
  nanoseconds; samples that meet or overlap leave none. Both are null when the clock cannot place the
  window.
- **Cold open.** `coldOpenNs`, wall-clock nanoseconds as `N` or `N/D`, exact: from
  `launch.helperDispatchedUtc` in `context.json`, the time the runner dispatched the launch, to
  window 1's first frame on screen with every panel drawn from its image and every label drawn, the
  frame `--opened` counts to, placed on the wall clock through the log's clock reading. Without that
  time or such a frame the reading is null, and no gate reads it.
- **Evidence.** Each export must be one of run 1's tables of its schema, named in `toc.xml`, with its
  schema and every row inside one of its nodes. The runner checks only that each export is a complete
  XML document; the analyzer reads its structure, so a schema written with single quotes or attributes
  on lines of their own reads as the same table.
  `context.json` must name the run that names its folder, `WORKLOAD-BASE-POLICY-TRIAL` with workload
  `corner` or `dense`, this base and policy, and trial 1, 2 or 3, and an absolute `before.json` or
  `WORKLOAD-list.json`. A launch folder copied to another name, such as `run2`, is `INVALID`:
  judge it in a folder named after its run. The analyzer reads the fixture's marks only from
  that list, the collection's own copy in `OUTPUT/fixture`.

Missing or contradictory evidence gives `INVALID` or `ERROR` with every limitation, the first as the
cause, and keeps any miss the evidence proves. Its `unavailable` list names two readings it cannot
give: mark rebuild duration, for which the app logs no signpost, and mark upload counts, which the
bench log counts with every other texture's. It also names each interval whose signposts do not pair:
a begin while one with its identifier is open, an end with none open, or another kind. That
interval's `totalNs` and `longestNs` are null, and the launch's status does not change.

#### What it shows and what it does not

A `PASS` concerns one launch. The matrix measures one release build on one Mac with one display and two
fixtures; its thresholds stay unmeasured until someone reads its 36 launches together, and that person, not
the script, decides on activation. An old recording that bench-report rejects stays `INVALID` with its
proven misses.

#### Privacy

`--all-processes` records every process on the Mac. The trace bundle and raw trace that each launch
keeps hold every process's activity, `footprint.xml` and `signposts.xml` hold other processes' rows, and
`stderr.log` and `record.log` the tools' messages. Keep `OUTPUT` on this Mac and share the table or
`analysis.json`, which hold no other process's details.

#### Troubleshooting

| Message | What to do |
|---|---|
| `OUTPUT is in use by another bench-marks run, or by one that stopped without removing OUTPUT/.lock` | Check no run is going, then remove the empty `.lock` folder |
| `OUTPUT/.lock is not the empty folder bench-marks made, so it was kept` | Check its contents before removing it |
| `a Tack process is already running; bench-marks leaves it alone` | Quit Tack, then run again |
| `xctrace is running, so another recording may be too` | Let that recording finish |
| `the built-in display does not run at 120 Hz` | Set the built-in display to 120 Hz |
| `the release products or this script changed since the collection started` | Start a new `OUTPUT` |
| `NAME (PID), which an earlier attempt left running, still runs` | Wait for it to exit, then restart |
| `NAME (PID), which an earlier attempt left running, has no recorded start` | Check that it has exited, then restart in a new `OUTPUT` |
| `ps could not read NAME (PID), which an earlier attempt left running` | Restart once `ps` works and shows it has exited |
| `the recorder left no raw trace in RUN/tmp` | See Space and the raw trace |
| `the fixtures changed since the collection started` | Restore `FIXTURES`, or start a new `OUTPUT` |
| `timeout PHASE after Ns` | The launch folder's `phases.jsonl` gives each phase's start, end and limit |
