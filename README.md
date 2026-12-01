# AI Space Desktop

A desktop app for [AI Space](https://github.com/tawfiknasser/cli-manager). macOS only for now.

It is a native window (Swift + WebKit) around the AI Space web page.
Opening it starts the AI Space server if it is not running yet.

## Install

You need:

- macOS 13 or newer
- Xcode Command Line Tools (`xcode-select --install`)
- An AI Space checkout with its packages installed (`npm install` in it). By default the app uses `~/cli-manager`.

```bash
git clone https://github.com/tawfiknasser/ai-space-desktop.git
cd ai-space-desktop
npm run install-app            # builds and copies "AI Space.app" to ~/Applications
```

If AI Space lives somewhere else:

```bash
bash macos/build.sh --repo /path/to/cli-manager --install
# or: AI_SPACE_REPO=/path/to/cli-manager npm run install-app
```

Open **AI Space** from Spotlight, Launchpad or `~/Applications`. Drag it to the Dock to keep it there.

## What it does

- Checks whether the server answers on `http://127.0.0.1:3001`.
- If not, it runs `npm run dev` in your AI Space checkout (in a login shell, so it gets the same PATH as Terminal). Output goes to `~/.cli-manager/logs/desktop-server.log`.
- Loads the UI from `http://localhost:5173` (falls back to `http://127.0.0.1:3001`).
- Quitting the app does **not** stop the server, so your sessions keep running.
- Links to other sites open in your default browser. ⇧⌘O opens AI Space itself in the browser.
- View menu: Reload (⌘R), zoom (⌘+ / ⌘- / ⌘0), Show Server Log.

If the server can't start, the window shows the last lines of the log and a **Try again** button.

## First launch

- The app is signed locally (not by Apple), so it opens normally when you build it yourself. If macOS still blocks it, right-click it → **Open**.
- When the app starts the server, macOS asks once whether **AI Space may control Terminal**. Click **Allow** — AI Space uses Terminal to open and watch your Copilot sessions. Because the app is signed locally, macOS may ask again after each rebuild.

## Change the settings

The settings are in `AI Space.app/Contents/Resources/config.json` (written by the build):

| Key | Meaning |
| --- | --- |
| `repo` | AI Space checkout to start |
| `nodeBin` | folder of the `node` that can run the server |
| `serverUrl` | address that answers when the server is up |
| `uiUrls` | where to load the UI from, best first |
| `startCommand` | command that starts the server, run in `repo` |
| `logFile` | where the server output goes |
| `startTimeoutSeconds` | how long to wait for the server |
| `loginShell` | start through a login shell (default `true`) |
| `env` | extra environment variables for the server |

## Test

```bash
npm test
```

Builds the app and launches it three times against a throw-away AI Space server (temp home, temp database, free port): server down → app starts it; server up → app connects; start fails → error page. It also checks the native dialogs, outside links and takes a screenshot. It needs a built AI Space client (`npm run build` in the AI Space checkout).
