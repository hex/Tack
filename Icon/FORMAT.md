# App icon

Checked on 2026-12-20. The tool results below come from a second run on 2026-12-20,
with actool 27.3 (`xcrun actool --version`) on macOS 27.2.1 (`sw_vers`).

The icon's source is `AppIcon.icon`, which holds `icon.json` and `Assets/glyph.svg`. `glyph.svg`
draws white rounded rectangles on a transparent 1024 by 1024 canvas.

In `icon.json`, `supported-platforms.squares` lists macOS, and `fill.solid` is opaque black in
extended sRGB. `groups` holds one group with one layer. The layer's `name` is `glyph`, its
`image-name` is `glyph.svg`, and `glass` is false. The group's `shadow` has `kind` `neutral` and
`opacity` 0.5. Its `translucency` has `enabled` false.

`scripts/build-app` compiles the document into the staged bundle, outside any Xcode project.
The following line summarizes the flags that `scripts/build-app` passes to `actool` and is not a
command to run. `<products>` stands for the build products folder and `XXXXXX` for the suffix
`mktemp` picks for the build's staging folder:
`xcrun actool "$PWD/Icon/AppIcon.icon" --compile <products>/.Tack.app.XXXXXX/Tack.app/Contents/Resources --platform macosx --minimum-deployment-target 27.0 --app-icon AppIcon --output-partial-info-plist <products>/AppIcon.partial.plist --notices --warnings --errors --output-format human-readable-text`.
actool writes `Assets.car` and `AppIcon.icns`. `AppIcon.icns` holds four images, 16 and 128 points
at 1x and 2x.

With the input `AppIcon.icon` and `--app-icon AppIcon`, actool wrote both files. With
`--app-icon Other` and the same input, it exited 0 and wrote neither, so `build-app` exits 1 when
either is missing. With `Assets/glyph.svg` missing, actool exited 1 without writing either file,
and `build-app` stopped with that status. `build-app` also exits 1 when either file is empty, a
symbolic link or not a regular file, or when `iconutil` cannot convert `AppIcon.icns` to an iconset
or `assetutil --info` fails on `Assets.car`.
Neither check shows that the files hold this document's artwork.

actool resolves a relative input path against the working folder of the running `ibtoold` helper,
which need not be the caller's, so `build-app` passes an absolute path.

`Sources/TackApp/Info.plist` names the icon with `CFBundleIconFile` = AppIcon and
`CFBundleIconName` = AppIcon, and `build-app` stops unless both hold exactly that string in the copy
it puts in the bundle. The partial Info.plist actool wrote held the same two keys and values.
`build-app` leaves it in the build products folder and does not merge it.

`build-app` passes only `AppIcon.icon` to actool.

Not verified:

- How Finder and the Dock draw the icon in light, dark and tinted appearances. Check the built app
  in Finder and the Dock for each appearance.
- Which of `Assets.car` and `AppIcon.icns` macOS 27 draws the icon from. Looking at the app does
  not show which one it chose.
- Whether the four image sizes in `AppIcon.icns` matter on macOS 27.
