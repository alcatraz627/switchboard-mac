# Switchboard agent guide

Reader: an agent about to change this repo.

Switchboard is the menu bar app for the owner's everyday switches: keep-awake,
background jobs, lights, Claude and Codex quota, notes, and what agents may do.
It is also the template other Claude-made Mac apps copy their design kit and
packaging from, so a convention changed here travels.

## Layout

| Part | Code | Job |
|---|---|---|
| App | `Sources/App.swift`, `Sources/main.swift` | The menu bar item, the panel, headless flags |
| Tabs | `Sources/*View.swift`, `Sources/QuickPages.swift` | One file per tab or page |
| Design kit | `Sources/DesignKit.swift`, `Sources/Palette.swift` | Every colour and size; rules in `docs/dev/design-kit.md` |
| App menu | `Sources/AppMenu.swift` | The shared menu bar and Dock presence |
| Helpers | `Resources/lib/*.py` | Small scripts the panel runs for machine state |
| Tests | `tests/run-tests.sh`, `tests/fixtures/` | The whole suite, and the probes it runs |
| Icon | `assets/icon.svg`, `assets/make-icon.sh` | The app icon source and the `.icns` builder |

## Build, run, test

```bash
scripts/build.sh              # build into build/ and launch (replaces a running copy)
scripts/build.sh --install    # build, copy to ~/Applications, start at login
scripts/build.sh --status     # what is running, what is installed, is the build stale
bash tests/run-tests.sh       # every check; must end with 0 failed
build/Switchboard.app/Contents/MacOS/Switchboard --snapshot out.png --tab <tab> [--light]
```

`main.swift` lists every headless flag. Each probe in `tests/fixtures/` compiles
its own list of source files: a new file a probed file depends on must be added
to that list.

## Before calling a change done

1. `bash tests/run-tests.sh` ends with 0 failed.
2. For a UI change, read `--snapshot` images in dark and light for each tab you
   touched, then look at the real panel.
3. Check `git status` before committing. Other sessions work in this repo, so
   commit only the files your change touched.

## Release

`docs/dev/releasing.md`: bump `VERSION`, move the Unreleased changelog entries
under the new version, `scripts/build.sh --package`, then the GitHub release.

## Constraints

- A click can put a protection back but never take one away. The one exception
  asks first.
- No server, no account, no cloud.
- The app follows the shared Mac app standard:
  `~/.claude/features/macos-menubar-widget.md` §15.
