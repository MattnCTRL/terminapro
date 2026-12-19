```
 _  _ _   _ ___ _    ___   _   ___
| \| | | | | _ ) |  | __| /_\ | _ \
| .' | |_| | _ \ |__| _| / _ \|   /
|_|\_|\___/|___/____|___/_/ \_\_|_\
```

# TerminaPro

A sidebar for Terminal. Built by [Nublear](https://nublear.com).

It lists every open Terminal session, shows what each one is doing and how long it has
been running, and jumps to any of them with one click or one shortcut. It flags sessions
that have run long enough to be closed out.

It drives the Terminal app you already use. Nothing about your sessions changes, and
sessions that were open before TerminaPro started are picked up as they are.

## Install

Requires macOS 14 or later and the Xcode command line tools.

    git clone https://github.com/MattnCTRL/terminapro.git
    cd terminapro
    ./scripts/install.sh

Builds, signs, copies to /Applications and opens it. The first time, macOS asks whether
TerminaPro may control Terminal. Click Allow.

    ./scripts/pin-to-dock.sh
    /Applications/TerminaPro.app/Contents/MacOS/TerminaPro --login-item on

keep it in the Dock and open it at login. Clicking the Dock icon brings Terminal and the
sidebar to the front.

## What you see

Each row is one Terminal tab.

- **Number badge.** The session's number. It keeps that number until the tab closes.
  Green: Claude is working. Blue: Claude is waiting for you. Grey: a plain shell.
  An orange or red dot means it has run long enough to close out.
- **Project and task.** The folder name, and Claude's name for the task.
- **Time.** How long the session has been running. "Your turn · 2h" is how long Claude
  has been waiting.
- **Palette.** Click it to give the project's windows a style; see "Window styles" below.
  A project that has one shows it in miniature.
- **Lock.** Click the padlock to keep that window open when you pick another session.
- **Shut down.** On every Claude session that has had something asked in it. One click
  puts the session away and then closes it; see "Shutting down" below. The button turns
  orange after 12 hours running (red at 24), or after 3 hours waiting on you. A session
  with nothing in it, or a plain shell, gets a Close button once it is that old.
- **Pin.** Click the pin on any row to keep that project in the sidebar for good. It turns
  solid violet. The pin belongs to the project's folder, not to one conversation.
- **Pinned.** Where your pinned projects wait while they are closed. One click picks the last
  conversation back up; the plus starts a fresh one. While a pinned project is open it has
  its ordinary row instead.
- **Recently closed.** Under the open sessions. One click reopens a closed session where
  it left off.

If another app keeps a bar under the menu bar, such as a clock strip, the sidebar and the
session windows sit below it.

The sidebar shows whenever Terminal is in front. The menu bar item shows the session
count, and turns orange with a second number when sessions are overdue.

If the sidebar ever goes missing while Terminal is in front, which can happen when a
second screen is connected, TerminaPro notices within a few seconds and puts it back: it
shows the window again, then makes a new one, and as a last resort restarts itself. What
it did is written to `~/Library/Logs/TerminaPro/app.log`.

## One session at a time

Picking a session brings its window to one shared spot beside the sidebar, on top, and
minimizes the others. Nothing is closed.

Sessions that are still working stay up and fan out to the right of it, so you can watch
them. Pick one and it trades places with the window on the spot. With more than fit side by
side, the columns split into rows; with no room at all, they wait behind the spot. One that
finishes stays where it is until you next pick a session.

If the Dock moves to this display, or leaves it, the sidebar and the session windows resize
to suit within a few seconds. Windows you have moved yourself are left alone.

A locked session is never minimized or moved out of the way: it stays where you put it. All
of this can be turned off in Settings.

A window on the shared spot is 750 points wide, about 105 columns at the usual font size.
Settings can let it fill the rest of the screen instead.

## Window styles

Give each project its own look and you can tell its windows apart at a glance. Click the
palette beside the project's name. Every session open in that folder changes at once, and
later ones open with it. The choice follows the folder if it is moved or renamed.

| Nublear | Artwork |
| --- | --- |
| TerminaPro: violet and pink, with the mark | Midnight: a star field, and one constellation |
| Nublear: the N, in orbit | Blueprint: a drafting sheet |
| Nublear Gaming: an arcade in pixels | Circuit: board traces around a chip |
| NubSec: the shield, on a radar over a hex dump | Contour: a survey map of nowhere |
| Stratum: layers, pulled apart | Pulsar: stacked radio pulses |
| Tensor Garden: a plant grown from a rule | Synthwave: a low sun over a neon grid |
| | Phosphor: an old green tube |
| | Julia: a Julia set in embers |
| | Ink: plain black, no artwork |

There are no image files behind these: TerminaPro draws them on your Mac. Nothing in the
artwork is bright enough to get in the way of text, and a test checks that on every pixel.
Every style is made for light text on dark, so set Claude Code to a dark theme (`/theme`).

Your own Terminal profiles are in the same menu. "Terminal default" goes back to what the
window had before.

A style becomes a profile in Terminal's settings the first time you use it, with your own
font. Terminal opens a window for a moment when it takes a profile in.

    TerminaPro --style 3 "Nublear Gaming"     set the style of session 3's project
    TerminaPro --style 3 default              clear it
    TerminaPro --draw-styles <folder>         write the artwork out as images

## Shutting down

**Shut down** on a row does the whole end of a session in one click:

1. Types the close-out phrase ("let's put things away") into the session.
2. Waits while Claude works through it. The row reads "Shutting down…" and its button
   becomes Cancel.
3. Once Claude has finished and its closing message contains "Everything is put away",
   sends `/exit`, so Claude's own end-of-session work runs, and closes the window.

The window is only closed when TerminaPro is sure. If Claude finishes without that
confirmation, stops to ask you something, or the phrase never arrives, the session is
left open, the row turns to "Left open, needs you", and the tooltip says why. From there,
Close now ends it anyway and Keep Open (right-click) drops the matter. Both the phrase
and the confirmation text are in Settings; with the confirmation empty, any finished
reply closes the window.

**A locked session is never closed.** Its button stays Put away: the phrase is sent and
the window stays. Locking a session while it is shutting down has the same effect.

The **power button** in the footer shuts down every unlocked session at once (a plain
shell in the middle of a command is skipped). It takes a second click because it reaches
everything, and it can cancel the shutdowns still in progress.

What Claude said as it put a session away is kept. The page icon on a closed row opens
that close-out report, so nothing in it is lost when the window goes.

## Reopening sessions

TerminaPro remembers every Claude session it has seen with something said in it. Once a
session closes, by Shut down, by hand, or because Terminal quit, it is listed under
**Recently closed** in the sidebar, under **Reopen** in the menu beside New Session, and
in the menu bar item. One click opens a new window in the session's folder and resumes
the same conversation (`claude --resume`). A tick marks sessions that were put away
before they closed.

When several sessions go down at the same moment, as they do when the Mac restarts or
Terminal quits, a **Reopen all** button brings the lot back.

**Folders are followed when they move.** Each remembered folder is tracked by the folder
itself, not its path, so a repository that is moved or renamed on the same disk is still
found: the Reopen entries and the recent-folder list change to the new path within half
a minute. A folder that was deleted, or is on a disk that is not attached, is shown as
"Folder not found" until it comes back. Claude Code asks once whether it trusts the new
location.

## Starting sessions

- **New Session** asks for a folder and runs `claude --dangerously-skip-permissions`
  there in a new window. The default command can be changed in Settings.
- The **arrow beside it** lists recent folders for a one-click start, and opens
  **Custom Session**: pick the model, effort, permission mode, whether to continue the
  last conversation, a session name, a first message and any extra flags. The exact
  command is shown before you start. Your choices are remembered for next time.

## Shortcuts

| Keys | Does |
|---|---|
| ⌃⌥1 … ⌃⌥0 | Jump to session 1 to 10 |
| ⌃⌥↓ / ⌃⌥↑ | Next / previous session |
| ⌃⌥Return | The session that has waited on you longest |
| ⌃⌥Space | Show or hide the sidebar |

Sessions 11 to 15 are reached by clicking, or with ⌃⌥↓.

## From a shell

    TerminaPro=/Applications/TerminaPro.app/Contents/MacOS/TerminaPro
    $TerminaPro --dump                 # every session, as JSON
    $TerminaPro --jump 3               # same as clicking session 3
    $TerminaPro --lock 3               # and --unlock 3
    $TerminaPro --new ~/project        # New Session in that folder
    $TerminaPro --new ~/project "claude --model opus"
    $TerminaPro --shutdown 3           # same as clicking Shut down on session 3
    $TerminaPro --cancel-shutdown 3
    $TerminaPro --shutdown-all         # every unlocked session
    $TerminaPro --history              # remembered sessions and folders, as JSON
    $TerminaPro --reopen 1a2b3c        # reopen a closed session by the start of its id
    $TerminaPro --launcher             # open or close the Custom Session window
    $TerminaPro --rebuild-sidebar      # make the sidebar window afresh, if it has gone missing

## Updates

`main` is production. Merge to `main` and every Mac running TerminaPro picks it up on its
own, usually within ten minutes.

How it travels:

1. **The builder** (the Mac with the Developer ID certificate) checks `main` every
   five minutes. When it has moved, the builder runs the tests, builds, signs, and
   publishes the signed app to the `dist` branch. If the tests or the build fail, nothing
   is published and the Macs keep what they have.
2. **Every Mac**, the builder included, checks `dist` every five minutes. If it holds a
   different build from the one installed, the Mac checks the download against its
   checksum, checks it is signed by the right team, installs it, and reopens TerminaPro
   if it was open.

`dist` is a single commit that is replaced each time, so the repository does not fill up
with old builds. Only the builder signs, so every Mac runs the same signature and macOS
does not ask for the Terminal permission again after an update.

The builder has to be awake for a merge to become a release. Until it is, the other Macs
stay on the last release.

Set up once per Mac:

    ./scripts/setup-updates.sh builder     # the Mac that signs
    ./scripts/setup-updates.sh consumer    # any other Mac

Settings shows the installed version and commit, and has a Check Now button. The log is
at `~/Library/Logs/TerminaPro/update.log`. A build installed by hand from uncommitted
work (`./scripts/install.sh`) is left alone until a newer release is published.

## How it knows

- Terminal is asked for its windows and tabs over AppleScript, every two seconds.
- `ps` says which process sits on each tab.
- Claude Code writes `~/.claude/sessions/<pid>.json` for each session, with its folder,
  start time and whether it is busy. The transcript's modified time gives the last
  real activity. The `.key` files in that folder are never read.
- During a shutdown, the part of the transcript written since the phrase was sent is
  read to see whether the turn has ended and what Claude's closing message was.
- Remembered sessions and folders are kept in
  `~/Library/Application Support/TerminaPro/history.json`.

## Develop

    swift test
    ./scripts/build-app.sh

`Sources/TerminaCore` holds the scanning and the Terminal commands, with tests.
`Sources/TerminaPro` is the app: sidebar, menu bar item, shortcuts, settings.

If you fork this and want the automatic updates, set `TERMINAPRO_REPO` to your own
repository and change `TEAM` in `scripts/update.sh` to your Developer ID team, so your
Macs only install builds you signed.

## Licence

MIT. Copyright (c) 2026 Nublear.
