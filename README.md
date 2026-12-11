<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Merlix icon">
</p>

<h1 align="center">Merlix</h1>

<p align="center">
  Your Claude Code sessions in one native macOS window, grouped by project,<br>
  each with a live status: working, needs you, done, or stopped on an error.
</p>

<p align="center">
  <img src="docs/images/screenshot.png" alt="Merlix with ten projects in three groups">
</p>

Merlix is a small, native macOS app (Swift, SwiftUI and AppKit) for people who keep
several Claude Code sessions going at once. Projects sit in a sidebar, each with its
icon and its session's state, so you can see at a glance which one is working, which
one finished, and which one is waiting for you.

Terminals are rendered by [libghostty](https://github.com/ghostty-org/ghostty), so they
are fast, GPU-drawn and use your Ghostty config as is: font, theme, keybindings,
opacity and blur.

It is named after Merlí, a black cat.

## Features

- **Live status per session.** Claude Code reports through hooks: a prompt or a tool
  call means *working*, a permission request or a question means *needs you*, the end
  of a turn means *done*, and a turn cut short by an API error (rate limit, sign-in,
  overloaded) means *error*. A session that needs you or failed says why under its name
  in the sidebar: the kind of request and what it is about. The Dock badge counts the
  sessions that need you. While Claude runs subagents, the row and the card header say
  how many ("3 agents").
- **Context at a glance.** A thin bar and a percentage in the card header show how full
  Claude's context window was at its last reply, read from the end of the session's
  transcript (no extra requests, so no plan usage). The tooltip has the token counts and
  the model.
- **Alerts with context.** When a session you are not looking at needs you, the
  notification says what for: the question and its options, the command to run, the
  file to edit. While Merlix is in front it comes as a small banner inside the window
  instead, which takes you to the session. Settings › Alerts chooses, for each state,
  the sidebar indicator, the notification, the Dock badge and a sound (with its own
  volume), and can make rows that need you bounce or scroll their message.
- **Sessions that pick up where they left off.** Each Claude session keeps its
  conversation id, so reopening Merlix resumes every conversation. Restart All Sessions
  (Session menu) does the same without quitting, say after a Claude Code update. Restart
  Merlix When Idle waits until no session is working, then restarts Merlix (to pick up a
  new build, for instance) and starts again the sessions that were running.
- **In the menu bar.** A cat in the menu bar lists the sessions of the projects you choose
  (Show in Menu Bar, in a project's menu or settings), with their state, and shows how many
  of them need you; choosing one takes you there. A global shortcut, recorded in
  Settings › Shortcuts, shows or hides Merlix from any app. The cat can be turned off.
- **Links.** `merlix://session/<id>` opens a session and `merlix://project/<id>` a
  project's first session, from any app or script. A running session opens at once; one
  that is not running asks before starting, and a link never creates a session. Copy Link
  (session menu, Session menu, palette) puts a session's link on the clipboard.
- **Getting around.** Jump to the next session that needs you (⇧⌘A), go back and forward
  through the sessions and panes you visited (⌥⌘[ and ⌥⌘]), and bring back a session or
  pane closed in the last two minutes (⇧⌘T), with Claude's conversation resumed. Go to
  Session (⌘P) can list sessions by activity, the ones waiting for you first.
- **Unread and muted.** Mark a session as unread (⌥⌘U) to come back to it later, or mute
  one: no notifications, banners or sounds, and left out of the Dock badge.
- **Projects and groups.** Groups are collapsible labels; projects and groups reorder by
  drag and drop. Icons come from the project folder (`icon.png`, favicons, an Xcode app
  icon), its GitHub owner, or an initial.
- **Layouts.** A sidebar, a sidebar of projects with each project's sessions as tabs,
  tabs across the title bar, or a single focused session. With projects and tabs, a new
  session (⌘N) becomes a tab of its project, each project's row shows whichever of its
  sessions most wants you, ⌘1–9 pick a tab and ⌥⌘1–9 a project. The
  strips at the top work like a title bar: drag the window by them, and double-click to
  zoom or minimise as set in Desktop & Dock. Swipe
  sideways with two fingers over the sidebar or the bar above the terminal to hide or show
  the sidebar. Its text size is adjustable (Settings › Interface). Each row and the card
  header show what the session runs: an asterisk for Claude Code, a prompt for a shell.
- **Screen capture.** The camera button above the terminal captures a region, or a window
  after pressing Space, and pastes it into the session, where Claude attaches the image.
  Merlix hides while you pick. Needs Screen Recording permission (Settings › Permissions).
- **Panes.** Split right (⌘D), down (⇧⌘D) or across the longer side (⌥⇧⌘D), zoom one
  pane to fill the card (⇧⌘↩, or pinch out on it), or use the faint buttons in the card header. Panes balance
  themselves as they open and close, but dividers you drag stay put. The active pane has a
  thin accent edge and the others dim (Settings › Interface). Splits, their sizes and each
  pane's folder come back when you reopen Merlix or restart a session.
- **Themes at a glance.** Settings › Terminal shows every Ghostty theme as a small card
  (background, text, cursor and colours), in a light and a dark row with a search field,
  and a preview of the terminal in the chosen font, size and colours.
- **Terminal comforts.** Find (⌘F), go to a session (⌘P), a command palette (⇧⌘P, with ⌃J/⌃K or ⌃N/⌃P to move), file drop,
  secure input at password prompts, and Look Up. Insert Path (⌃⌘I) picks one of the
  project's files, recent ones first, and types its escaped path at the cursor.
- **Menus.** Go holds the navigation (Go to Session, Session 1–9, previous and next, Back and
  Forward, the next session needing attention); View the sidebar, files, palette and panes;
  Session what acts on the selected session. Help opens this page.
- **Your own shortcuts.** Settings › Shortcuts lists Merlix's menu commands, filterable
  by name; record, clear or reset any of them, with a warning when a key is used twice.
  Keys typed in a terminal follow your Ghostty config first.
- **Files.** A panel with the project's files (⌥⌘B), kept current as Claude changes them,
  and a small editor with syntax colours from your terminal theme. Files open in the panel
  or in tabs beside the terminal, with line numbers. ⌘-click a path Claude prints to open
  it at that line.
- **Previews.** HTML, SVG, images and PDFs open rendered in a tab beside the terminal and
  reload when they change on disk; HTML and SVG show their source with one click. ⌘-click
  a `localhost` address (a dev server) to preview it there too, or turn that off in
  Settings › Terminal. A file preview reads only its own folder and never touches the network;
  a localhost preview talks only to its own server. Links you click open in your browser.
- **Plan usage.** Your Claude 5-hour and weekly usage, as a popup at the bottom of the
  sidebar or pinned to its top (click to pin), when a status-line usage cache exists at
  `~/.claude/.statusline-usage-cache`.

By default nothing in `~/.claude/settings.json` is changed: Merlix starts each Claude
session with `claude --settings <file>`, and the hooks in that file only exist inside
Merlix. To also follow a `claude` you type by hand in a shell, Settings › General can
install global hooks into `~/.claude/settings.json` (after keeping a dated backup next to
it). They run `~/.merlix/claude-hook.sh`, which does nothing outside Merlix terminals, and
Remove takes out only Merlix's entries. Global hooks installed before subagents were
counted need installing again to report them.

## Requirements

- macOS 26 or later, Apple silicon
- Xcode with the Metal Toolchain (`xcodebuild -downloadComponent MetalToolchain`)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- [Claude Code](https://code.claude.com) on your `PATH`

Zig is downloaded into `.build/tools` by the build, with its checksum verified; nothing
is installed globally.

## Build

```sh
git clone --recursive https://github.com/criscardozo/merlix.git
cd merlix
make run        # builds GhosttyKit (first time only), generates the project, builds and opens the app
```

`project.yml` signs with the author's team so macOS keeps the app's permissions between
builds. To build it yourself, set `DEVELOPMENT_TEAM` there to your own team, or remove
`DEVELOPMENT_TEAM`, `CODE_SIGN_IDENTITY` and `CODE_SIGN_STYLE` for an ad hoc signature.

| Target | What it does |
|---|---|
| `make build` | Debug build in `.build/xcode` |
| `make run` | Debug build, then open it |
| `make release` | Optimised build in `.build/release/Merlix.app` |
| `make install` | Release build copied to `/Applications` (quit Merlix first) |
| `make project` | Generate `Merlix.xcodeproj` to work in Xcode |
| `make clean` | Remove builds and the generated project |

The first build compiles Ghostty from source and takes a few minutes; later builds reuse
it until the submodule changes.

## Customising

- **Settings (⌘,):** General (Claude Code hooks, starting sessions, the menu bar cat,
  screen capture), Interface (layout, sidebar text size, panes, trackpad gestures), Terminal
  (font, size, light and dark themes, localhost previews, ghostty.conf), Alerts (per state:
  indicator, notification, Dock badge, sound; in-app banners, motion), Shortcuts (the global
  show/hide shortcut and every menu command) and Permissions (notifications, Screen Recording).
- **Start at launch:** sessions start the first time you open them. Settings › General can
  start them all when Merlix opens, or a single project can from its menu in the sidebar.
- **`~/Library/Application Support/Merlix/ghostty.conf`:** any Ghostty setting, applied to
  Merlix only, on top of your Ghostty config. Reload with ⇧⌘, (also in the Merlix
  menu, Settings › Terminal and the command palette).

## Layout

| Path | What |
|---|---|
| `apps/macos/App/` | App entry point, menus and their shortcuts, menu bar icon, global shortcut, restart, notifications |
| `apps/macos/Ghostty/` | The only code that touches the libghostty C API: runtime, surface view, clipboard, secure input |
| `apps/macos/Model/` | Projects, sessions, status rules, the Claude hooks listener and installer, transcripts, project files, syntax colours, icons, usage, persistence |
| `apps/macos/Views/` | Sidebar, terminal card, panes, tabs, files panel and editor, find bar, command palette, settings |
| `apps/macos/Resources/` | The app icon (Icon Composer) |
| `scripts/` | Zig bootstrap, GhosttyKit build, window screenshot |
| `ThirdParty/ghostty` | Ghostty, pinned to a commit on `main` |

Input handling in `TerminalSurfaceView.swift` is a condensed port of Ghostty's own macOS
surface view.

## Licence

MIT, see [LICENSE](LICENSE). Ghostty is also MIT.
