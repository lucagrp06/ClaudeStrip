<p align="center"><img src="assets/logo-256.png" width="128" alt="ClaudeStrip logo"></p>

<h1 align="center">ClaudeStrip</h1>

<p align="center">Your Claude session and weekly limit, live in the Touch Bar.</p>

<p align="center"><img src="assets/control-strip.png" alt="ClaudeStrip in the Touch Bar Control Strip" width="610"></p>

ClaudeStrip adds a small button to the Touch Bar Control Strip, right next to brightness, volume and screenshot. The top row shows how much of your **5-hour session limit** is used, the bottom row your **weekly limit**. The colors go green → orange → red as you get closer to the limit.

Tap the button to see the exact numbers and when each limit resets:

![Detail view](assets/touchbar-details.png)

## Install

1. Download **ClaudeStrip.dmg** from the [latest release](https://github.com/lucagrp06/ClaudeStrip/releases/latest).
2. Open it and drag **ClaudeStrip** into **Applications**.
3. Start ClaudeStrip once. That's it.

The app is not signed with an Apple Developer ID, so macOS blocks it on the first start. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. Or run this once in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/ClaudeStrip.app
```

## How it works

- **No settings, no window, no Dock icon.** It only lives in the Touch Bar.
- **Starts at login** on its own (you'll see it under System Settings → General → Login Items).
- **Only visible while Claude is running** (the Claude desktop app or Claude Code in the terminal) and the limits can be fetched. Otherwise the button disappears.
- **Updates about once a minute** and after wake from sleep. If Anthropic's server asks it to slow down, it waits as long as requested and keeps showing the last numbers in the meantime.
- **Follows your system language** (English and German).

ClaudeStrip reads the login that Claude Code stores in your macOS keychain and asks `api.anthropic.com` for your current usage, the same numbers you see under *Settings → Usage* on claude.ai. The token never leaves your Mac except in that request. Only the last two percentages are remembered, so the button can show them right after a restart.

Claude Code renews its login only while it is being used. When the login has expired, ClaudeStrip asks Claude Code to renew it by running `claude -p /usage`. That's a local command that doesn't send anything to the model and doesn't count against your limits. It runs at most every 10 minutes.

## Requirements

- A Mac with a Touch Bar
- macOS 13 Ventura or newer (Apple Silicon or Intel)
- Claude Code signed in with a Claude Pro or Max account (standalone install or the one inside the Claude app, found automatically)
- *Show Control Strip* turned on in System Settings → Keyboard → Touch Bar Settings

## Uninstall

Drag **ClaudeStrip** from Applications to the Trash and log out once.

## Build it yourself

```bash
./scripts/build.sh
```

This creates `build/ClaudeStrip.app` (Universal) and `build/ClaudeStrip.dmg`. Only the Xcode command line tools are needed.

## Notes

The Control Strip has no public API. ClaudeStrip uses the same private Touch Bar calls as tools like MTMR or Pock, so a future macOS update could break it. The usage endpoint isn't documented by Anthropic either.

ClaudeStrip is an independent project and not affiliated with or endorsed by Anthropic. Claude is a trademark of Anthropic.

---

### Deutsch

ClaudeStrip zeigt dein Claude-Session-Limit (oben) und Wochenlimit (unten) als kleinen Button im Control Strip der Touch Bar. Antippen zeigt die genauen Werte und wann sie zurückgesetzt werden.

**Installation:** `ClaudeStrip.dmg` aus dem [neuesten Release](https://github.com/lucagrp06/ClaudeStrip/releases/latest) laden, ClaudeStrip in den Programme-Ordner ziehen, einmal starten. Beim ersten Start blockiert macOS die App, weil sie nicht von Apple signiert ist: unter *Systemeinstellungen → Datenschutz & Sicherheit* auf *Trotzdem öffnen* klicken.

Danach startet die App bei jeder Anmeldung von selbst, passt sich der Systemsprache an und erscheint nur, wenn Claude läuft. Einstellungen gibt es keine.

## License

MIT
