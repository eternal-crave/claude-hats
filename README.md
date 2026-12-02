# Claude Hats

Run several Claude Desktop accounts side by side on one Windows PC, for example **Personal** and
**Work**, and switch hats without signing out. Each one gets its own window, its own coloured icon,
and its own Start menu entry and taskbar button.

> **Unofficial.** Claude Hats is a community tool. It is not made, endorsed or supported by
> Anthropic. It relies on how Claude Desktop stores its data today, which a Claude update could
> change. It is designed to fail safe: it never deletes sessions and repairs its links on each
> start.

Your local sessions follow your **account**, not the window. Code tab sessions, Cowork tasks and
Spaces are stored in one shared place. Whichever Claude an account signs in to shows that account's
sessions. Swap accounts between windows, or add a third one later, and everything is still there.

## What you need

- Windows 11, or Windows 10 22H2.
- Claude Desktop from <https://claude.ai/download>. That is the Microsoft Store (MSIX) version.
- Open your normal Claude at least once before installing.

## Install

1. Download this repository (**Code > Download ZIP**), unzip it, and double-click
   **`Install.cmd`**. It installs itself into `%USERPROFILE%\ClaudeAccounts`, so you can delete
   the download afterwards.
2. Answer three questions:
   - what to call your normal Claude (e.g. *Personal*)
   - the name of the new account (e.g. *Work*)
   - its colour
3. Open **Claude (Work)** from the Start menu or the desktop, and sign in with the other account.
   Google and SSO sign-in work too.
4. **One-time step:** a Settings page opens. Choose **Claude Account Router** for **CLAUDE** links.
   Browser sign-in sends you back through a `claude://` link, and this step makes sure that link
   reaches the Claude you are signing in to.
5. Optional: to pin it, open the Start menu, right-click **Claude (Work)** and choose **Pin to
   taskbar**.

Run `Install.cmd` again with another name to add a third account. Run it with the same name to
repair that account: this redoes its shortcuts, icon and shared folders.

From a terminal:

```powershell
.\install.ps1 -Name Work -Color purple -MainName Personal
```

Colours: `purple`, `blue`, `teal`, `green`, `pink`, `red`, `gold`, or a hue number from 0 to 359.

## How it works

- **Separate windows.** Each extra account runs Claude with its own data folder (Claude's
  `--user-data-dir` option). The folders live in `%USERPROFILE%\ClaudeAccounts\profiles`. They hold
  the account's sign-in and settings.
- **Shared sessions.** Inside each of those data folders, the session folders are links to your
  normal Claude's session folders: `claude-code-sessions`, `local-agent-mode-sessions`,
  `spaces-present` and `side-session-notes`. Claude files sessions by account ID, so each window
  only lists the sessions of the account signed in to it. The conversation history itself was
  already shared (`%USERPROFILE%\.claude`), and your normal chats are online anyway.
- **Own taskbar button.** A small background helper runs while an extra account is open. It tags
  that window so Windows groups it under its own coloured button instead of the normal Claude's.
- **Sign-in links.** "Claude Account Router" receives `claude://` links:
  - If only one Claude is open, the link goes there.
  - If none is open, it goes to your normal Claude.
  - If several are open, a small window asks which one (press 1, 2, 3… or click).
- **Self-repair.** Every time you open an extra account from its shortcut, the session links are
  checked and repaired. This covers a Claude update replacing them.
- **Claude updates.** Windows closes every Claude window to install a Claude update, then reopens
  only your normal Claude. The background helper notices when an update closed an extra account
  and opens that account again once the update is installed. Closing it yourself still closes it.

## Good to know

- **Don't sign the same account in to two Claude windows at once.** Both would edit the same
  session files.
- If you swap accounts between windows, sign out of one first, then sign in to the other.
- An extra account's data folder must stay outside `AppData`. Claude is a Store app, and Windows
  redirects its `AppData` writes in a way that breaks the shared links. The installer handles this.
- You already run a second Claude with `--user-data-dir` by hand? Move it in with
  `.\install.ps1 -Name Work -ImportFrom "C:\path\to\that\folder"`. Close that Claude first. Its
  sign-in and settings are copied, its sessions join the shared store, and the old folder is left
  untouched.
- You can run the installer from inside Claude (for example by asking Claude Code to do it). It
  notices Claude's sandbox and re-runs itself outside it.

## Security and privacy

- **No network access.** The scripts make no web requests. They do not download anything, send
  telemetry or read your sign-in.
- **No admin rights.** Everything runs as your own Windows user and writes only to your user
  profile and your own (HKCU) registry.
- **Links from websites are treated as untrusted.** The router accepts nothing but the link itself,
  and it refuses links with characters a real `claude://` link can't contain. It passes the link to
  Claude after `--`, so a crafted link can't switch on Claude or Chromium options. Only one "which
  Claude?" window can be open at a time, so a page can't pile them up.
- **Logs** keep only the start of a link, such as `login/callback`, never the rest of it or the
  part after `?`, where sign-in codes are.
- **Nothing is deleted without a copy.** When two copies of a session file meet, the older one is
  kept in `backups\`. Uninstalling with "delete data" first moves any sessions still in that
  account's own folder into the shared one, and it never follows a folder link while deleting.
- **All accounts' local sessions sit in one folder on this PC.** Claude already works this way
  when you switch accounts in one window. Anyone who can sign in to your Windows user could read
  them, as before.
- **Scripts run with `-ExecutionPolicy Bypass`** because they are not code-signed. They live in
  your own user folder: read them before you install. Together they are about 1,400 lines.

## Uninstall

Double-click **`Uninstall.cmd`** in `%USERPROFILE%\ClaudeAccounts` and pick the account. It removes:

- the account's shortcuts
- its links to the shared session folders
- optionally, its data folder (sign-in and settings)

**Sessions are never deleted.** They stay in your normal Claude's folders and show up again
wherever that account signs in. When the last account is removed, the link router is unregistered
too. Unpin taskbar buttons yourself: right-click > Unpin from taskbar.

```powershell
.\uninstall.ps1 -Account work            # keep its data folder
.\uninstall.ps1 -All -DeleteData         # remove everything
```

## Troubleshooting

- **Log:** `%USERPROFILE%\ClaudeAccounts\logs\claude-accounts.log` records linking, repairs and
  where each link was sent. It never records sign-in codes.
- **Sign-in says "started in another browser":** the router isn't the default for CLAUDE links yet.
  Open Settings > Apps > Default apps, search for *Claude Account Router*, and set it for CLAUDE.
- **An extra account's window groups under the normal Claude:** open it from its own shortcut. The
  shortcut starts the taskbar helper.
- **Claude's own logs:** each extra account writes them to the `logs` folder in its data folder,
  for example `%USERPROFILE%\ClaudeAccounts\profiles\Claude-work\logs`.

## Files

| File | What it does |
| --- | --- |
| `Install.cmd`, `install.ps1` | Adds or repairs an account |
| `Uninstall.cmd`, `uninstall.ps1` | Removes an account, or all of them |
| `launch.ps1` | What the shortcuts run: checks the links, opens Claude, groups its windows |
| `router.ps1` | Handles `claude://` links |
| `lib\` | Shared code, the "which Claude?" window, the taskbar helper, icon and shortcut tools |
| `tools\preview-chooser.ps1` | For contributors: draws the "which Claude?" window to a PNG |
| `accounts.json` | Your accounts, created by the installer |

## License

MIT. See [LICENSE](LICENSE). Claude and Claude Desktop are products of Anthropic. This project
contains none of their code or artwork. Account icons are made on your PC from your installed
Claude's own logo.
