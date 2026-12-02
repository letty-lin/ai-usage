# AI Usage

**macOS only.** A small menu-bar app that shows your **ChatGPT (Codex)** and **Claude** usage at a glance, so you don't have to open a settings page to check.

[中文说明](README.zh-CN.md)

![Window with water-level gauges](docs/window.webp)

| Hover card | Gear menu | Settings (in the window) |
| --- | --- | --- |
| ![Hover card](docs/hover-card.png) | ![Gear menu](docs/menu.png) | ![Settings](docs/settings.png) |

**Dock icon**: shows one number you choose. ChatGPT on the left, Claude on the right.

![Dock icons](docs/dock-icons.png)

- **Hover** the gauge icon in the menu bar for a quick card. **Click** it for a window with water-level gauges.
- Optional **Dock icon** showing one number of your choice (for example ChatGPT 5-hour remaining).
- Menu-bar text can be icon only, compact (`48% $15`) or full.
- Read-only: it never sends a chat message, so checking usage doesn't use up your usage.

## Why I built this

**Tired of two clicks and a slow page just to check your AI usage?**

When I code with ChatGPT or Claude, I kept worrying I was burning through my limit — but every check meant opening settings, waiting for a page to load, then closing it again. AI Usage puts both numbers in your menu bar, one hover away.

> Unofficial. Not affiliated with OpenAI or Anthropic. ChatGPT and Claude are trademarks of their owners.
> Screenshots are examples; your numbers will differ.

---

## Before you start (what you need)

| You need | Why | How to check / get it |
| --- | --- | --- |
| A Mac with **macOS 13 or newer** | The app is built with SwiftUI | Apple menu → About This Mac |
| **Apple's Command Line Tools** (a small developer toolkit — *not* the full Xcode app) | To compile the app. Free, no Apple account needed | Open **Terminal** and run `xcode-select --install` (if you already have it, it just says so) |
| **ChatGPT desktop app**, signed in | Source of the ChatGPT/Codex numbers (it bundles the Codex tool) | Install from OpenAI, then sign in |
| **Claude Code**, signed in | Source of the Claude numbers | See step 3 below |

You don't need both. If you only use one service, the other half simply shows a message.

> **What is Terminal?** An app already on your Mac: press `Cmd + Space`, type `Terminal`, press Return. You'll paste a few commands into it.

---

## Install, step by step

### 1. Get the code

If you have `git`:

```bash
git clone https://github.com/letty-lin/ai-usage.git
cd ai-usage
```

Or on GitHub click **Code → Download ZIP**, unzip it, then in Terminal type `cd ` (with a space) and drag the unzipped folder onto the Terminal window, then press Return.

### 2. Build the app

```bash
./build.sh
```

This takes under a minute and creates `build/AI Usage.app`. If macOS says "command not found: swiftc", run `xcode-select --install` first and wait for it to finish.

> Building it yourself means macOS will not show the "unidentified developer" warning. If someone gives you a prebuilt copy instead, right-click the app → **Open** → **Open**.

### 3. Sign in to Claude Code (for Claude numbers)

In Terminal:

```bash
claude
```

Inside it type `/login`, pick your Claude account (not an API key), finish signing in in the browser, then type `/exit`.
Don't have `claude`? Install Claude Code from Anthropic's site first. Skip this step if you only want ChatGPT numbers.

### 4. Open it

```bash
open "build/AI Usage.app"
```

The first time, macOS asks whether **AI Usage** may use the Keychain item **"Claude Code-credentials"**. Choose **Allow** (or **Always Allow** so it doesn't ask again). That is the app reading your Claude login to ask Anthropic for your usage.

A gauge icon appears in the menu bar. Done.

### Optional: keep it
- Move `build/AI Usage.app` to your **Applications** folder.
- To start it at login: **System Settings → General → Login Items → +** and choose the app.

---

## Using it

- **Hover** the menu-bar icon → quick card with progress bars.
- **Click** it → window with the gauges.
- **Refresh arrow** → reload now.
- **Gear** (bottom-right of the window) → settings:
  - *Menu bar text*: icon only / compact / full
  - *Show in Dock*: on / off
  - *Dock number*: ChatGPT 5 hours / ChatGPT weekly / Claude monthly
  - *Auto-renew Claude login*: on by default (see [How the Claude part works](#how-the-claude-part-works))
  - *Copy diagnostics*: copies the field names your ChatGPT and Claude plans return (no values, no token)

The app refreshes itself every couple of minutes.

---

## FAQ

**Does refreshing use up my usage?** No. ChatGPT numbers come from a local tool that just reports your limits. Claude numbers come from a usage page, not a chat request. The one exception is *Auto-renew Claude login* (below), which can send one tiny `hi` message when your Claude login has expired. You can turn it off.

**Is it safe?** The Claude login token is read from your Keychain, used for one request to `api.anthropic.com`, and not saved or sent anywhere else. The source is one file, [src/main.swift](src/main.swift), so you can read it.

**What do the gauges mean?** "Remaining" = 100% minus what you've used in that window. ChatGPT has a 5-hour and a weekly window. For Claude it shows a monthly dollar credit if your plan has one.

## How the Claude part works

The app has no Claude password of its own. It borrows the login that **Claude Code** already keeps in your Mac's Keychain.

1. It reads that login token from the Keychain (item **"Claude Code-credentials"**).
2. It uses the token for one request to Anthropic's usage endpoint, and shows the result. This is an undocumented endpoint and may change.
3. That token only lives **a few hours**, and only Claude Code refreshes it. So if you haven't used Claude Code for a while, the token has expired.
4. When that happens the app runs `claude -p "hi" --model haiku` once in the background. Claude Code refreshes the token as part of that, and the app reads the Keychain again. The app never refreshes or rewrites the token itself.

What this costs and when it runs:
- It only runs when the token has expired, and at most once every 10 minutes. Each run sends one very short message on the cheapest model, which uses a negligible amount of your Claude usage.
- It needs the `claude` command (installed with Claude Code). If it can't be found or fails, the app tells you to run `claude -p hi` in Terminal yourself, then press refresh.
- Don't want this? Turn off **Gear → Auto-renew Claude login**. The app then never starts Claude Code, and you refresh the login by running `claude -p hi` yourself when the app says it expired.
- To check the renew step from the command line: `build/AI Usage.app/Contents/MacOS/AIUsage --renew-test` (prints no secrets).

## Troubleshooting

| You see | Meaning | Fix |
| --- | --- | --- |
| `Claude: HTTP 429 – Rate limited` | Anthropic's usage page limits how often it can be asked | Wait a few minutes. The app already throttles itself. |
| `Claude's login expired … couldn't be renewed automatically` | The Claude login token only lasts a few hours. The app normally renews it by running one tiny `claude -p hi` (turn off in the gear menu → *Auto-renew Claude login*). It failed, e.g. `claude` isn't installed or you're signed out | In Terminal run `claude -p hi` (or `claude` then `/login` if signed out), then press refresh |
| `Allow Keychain access, or sign in to Claude Code` | No login found, or Keychain access was denied | Do step 3 and choose **Allow** at the prompt |
| `Codex not found` / `Check your Codex sign-in` | No ChatGPT desktop app, or not signed in | Install the ChatGPT app and sign in |
| Claude shows nothing useful | Your plan reports different fields (see below) | Adapt it with AI, below |
| No logos | Logos are read from `/Applications/ChatGPT.app` and `/Applications/Claude.app` | Install those apps (no logo files are bundled) |

---

## Adapting it to your plan

ChatGPT and Claude plans differ (monthly dollar credit, 5-hour/weekly limits, API-only, …) and this app was only tested on **one** account of each: a ChatGPT Edu plan and a Claude plan with a monthly dollar limit. Some plans may also report **daily or weekly** spend limits: the Claude usage response contains `extra_usage.daily` and `extra_usage.weekly` fields (empty on the account I tested), which this app doesn't read yet. Rather than guess, let an AI coding assistant adapt the code. It's a single file (`src/main.swift`, ~450 lines), so it's cheap to hand over.

1. Run the app, open the window, click the gear, then **Copy diagnostics**. It copies only *field names and types* from the ChatGPT (Codex) and Claude usage endpoints for your account — no values, no login token.
2. Give your assistant `src/main.swift`, the diagnostics text, and a prompt like:

   > This is a single-file macOS menu-bar app that shows ChatGPT and Claude usage. It was written for a Claude plan with a monthly dollar limit. Here is the field shape my ChatGPT and Claude usage endpoints return: `<paste diagnostics>`. Update `fetchCodex`, `fetchClaude`, the gauge tiles, the menu-bar text and the Dock number options so they work for my plan. Keep everything else the same.

3. Run `./build.sh` again and open the app.

**Never paste your login token or Keychain contents into an AI chat.** The diagnostics button exists so you don't have to.

How it works under the hood: the Claude half calls an **undocumented** Anthropic endpoint that Claude Code itself uses, so it may change or stop working without notice. Pull requests adding support for other plan types are welcome.

## License

MIT, see [LICENSE](LICENSE).
