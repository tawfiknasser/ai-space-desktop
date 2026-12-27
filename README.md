# AI Space Desktop

A desktop app for [AI Space](https://github.com/tawfiknasser/AISpace). macOS only for now.

It is a native window (Swift + WebKit) around the AI Space web page.
Opening it starts the AI Space server if it is not running yet.

## Install

You need:

- macOS 13 or newer
- Xcode Command Line Tools (`xcode-select --install`)
- Node.js 20 or newer
- AI Space, in one of two ways:
  - **the `aispace` command** (see [Install as a command](https://github.com/tawfiknasser/AISpace#install-as-a-command)), or
  - **a source checkout** with its packages installed (see [Quick start](https://github.com/tawfiknasser/AISpace#quick-start)). By default the app looks in `~/AISpace`.

```bash
git clone https://github.com/tawfiknasser/ai-space-desktop.git
cd ai-space-desktop
npm run install-app            # builds and copies "AI Space.app" to ~/Applications
```

The build uses, in this order: `--repo`, `$AI_SPACE_REPO`, a checkout in `~/AISpace`, then `aispace` on your `PATH`.
To pick one yourself:

```bash
bash macos/build.sh --install --repo /path/to/AISpace          # a source checkout
bash macos/build.sh --install --command "$(command -v aispace)" # the installed command
```

Open **AI Space** from Spotlight, Launchpad or `~/Applications`. Drag it to the Dock to keep it there.

## What it does

- Checks whether the server answers on `http://127.0.0.1:3001`.
- If not, it starts the server in a login shell, so it gets the same `PATH` as Terminal:
  - from a checkout: `npm run dev` in the checkout. The UI loads from `http://localhost:5173` (falls back to `http://127.0.0.1:3001`).
  - from the command: `aispace --no-open`. The UI loads from `http://127.0.0.1:3001`. Data is kept in `~/.aispace`, like when you run `aispace` yourself.
- Server output goes to `~/Library/Logs/AI Space/server.log`.
- Quitting the app does **not** stop the server, so your sessions keep running.
- Links to other sites open in your default browser. ⇧⌘O opens AI Space itself in the browser.
- View menu: Reload (⌘R), zoom (⌘+ / ⌘- / ⌘0), Show Server Log.

If the server can't start, the window shows the last lines of the log and a **Try again** button.

## First launch

- The app is signed locally (not by Apple), so it opens normally when you build it yourself. If macOS still blocks it, right-click it → **Open**.
- When the app starts the server, macOS asks once whether **AI Space may control Terminal**. Click **Allow**: AI Space uses Terminal to open and watch your AI sessions. Because the app is signed locally, macOS may ask again after each rebuild.

## Change the settings

The settings are in `AI Space.app/Contents/Resources/config.json` (written by the build):

| Key | Meaning |
| --- | --- |
| `repo` | AI Space checkout to start the command in (not set for the `aispace` command) |
| `nodeBin` | folder of the `node` that can run the server |
| `serverUrl` | address that answers when the server is up |
| `uiUrls` | where to load the UI from, best first |
| `startCommand` | command that starts the server |
| `logFile` | where the server output goes |
| `startTimeoutSeconds` | how long to wait for the server |
| `loginShell` | start through a login shell (default `true`) |
| `env` | extra environment variables for the server |

To run the `aispace` command on another port, add `--port <n>` to `startCommand` and change the port in `serverUrl` and `uiUrls`.

## Test

```bash
npm test
```

Builds the app and launches it against a throw-away AI Space server (temp home, temp database, free port):
server down → app starts it; server up → app connects; start fails → error page; the `aispace` command → app starts it.
It also checks the native dialogs and outside links, and takes a screenshot.
It needs a built AI Space checkout (`npm run build` in it), found through `$AI_SPACE_REPO` or `~/AISpace`.

## License

[Apache License 2.0](LICENSE)
