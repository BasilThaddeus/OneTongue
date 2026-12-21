# OneTongue

**Type in English. Send it in any language.**

OneTongue is a keyboard input method for macOS that translates as you type. Switch it on with a shortcut, write in English in any app, and the translation appears inline. As you add words it re-translates the whole sentence, so it corrects itself when later words change the meaning.

> Status: early development (v0.1). Expect rough edges. Contributions are very welcome.

## How it works

1. Pick **OneTongue** as your input source. With translation off it types normally.
2. Press **⌃⌥T** (Control-Option-T) to turn translation on.
3. Type. The translation shows underlined in the text field, and what you typed appears in a small panel under the cursor.
4. Press **Return** or **Tab** to insert the translation, or **Esc** to insert what you typed instead.

| Shortcut | What it does |
|---|---|
| ⌃⌥T | Turn translation on or off |
| ⌃⌥S | Swap the two languages (e.g. reply in the other direction) |
| ⌃⌥Z | Switch the text you just inserted between translation and original |

You can change these shortcuts in Settings.

**Per-app settings:** give an app its own languages and style (say, Armenian in WhatsApp and English in Mail), or turn translation off there. Use **Separate Settings for…** in the menu bar icon while you're in that app, or **Settings → Apps**.

Choose the languages, engine and style from OneTongue's icon in the menu bar, or open **Settings…** there. You can type in any language, not just English; OneTongue switches to a matching keyboard layout (for example Armenian) automatically.

**Styles:** Natural, Casual and Formal, plus fun ones (Pirate, Shakespearean, Gen Z, Cowboy) or your own description. Fun and custom styles need an AI engine (Claude, OpenAI or a local model); DeepL supports Casual and Formal. Set both languages to the same one to rewrite your own text in a style.

To save requests, finished sentences are translated once and remembered; only the sentence you're typing is sent again. You can also make OneTongue wait longer before translating.

## Translation engines

| Engine | What you need | Where your text goes |
|---|---|---|
| **Apple (on-device)**, the default | Languages downloaded in System Settings → General → Language & Region → Translation Languages | Stays on your Mac |
| **OpenAI** | Your own [API key](https://platform.openai.com/api-keys) | OpenAI |
| **Claude (Anthropic)** | Your own [API key](https://console.anthropic.com/settings/keys) | Anthropic |
| **DeepL** | Your own [API key](https://www.deepl.com/your-account/keys) (the free plan works) | DeepL |
| **Custom / local server** | Any OpenAI-compatible server: Ollama, LM Studio, llama.cpp, OpenRouter, Groq… | Wherever that server runs |

API keys are stored in the macOS Keychain, never in files. Use **Test** in Settings to check an engine before typing with it.

To use a local model with [Ollama](https://ollama.com): install it, run `ollama pull <model>`, then choose **Custom / local server** with the URL `http://localhost:11434/v1` and that model name.

## Requirements

- macOS 26 or later
- Xcode 26 or later (to build)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`

## Build and install

```sh
git clone https://github.com/BasilThaddeus/OneTongue.git
cd OneTongue
make install
```

The first time OneTongue starts, a setup guide walks you through turning it on, choosing languages and an engine, and trying it. You can reopen it from the menu bar icon (**Setup Guide…**).

Opening `OneTongue.app` from anywhere other than `~/Library/Input Methods` (for example from a disk image) shows an installer that copies it there and turns it on. `make dmg` builds an unsigned disk image for testing this on your own Mac. Signed downloads will come later.

Other commands:

| Command | What it does |
|---|---|
| `make test` | Runs the unit tests for the shared translation logic |
| `make project` | Generates `macOS/OneTongue.xcodeproj` to open in Xcode |
| `make build` | Debug build |
| `make dmg` | Unsigned disk image for local testing (`build/OneTongue.dmg`) |
| `make release TEAM_ID=…` | Signed, notarized disk image (maintainer only, see [docs/RELEASING.md](docs/RELEASING.md)) |

To try the UI without downloading languages, use the mock engine:

```sh
defaults write com.onetongue.inputmethod.OneTongue provider mock
pkill -x OneTongue   # macOS restarts it on the next keystroke
```

## Project layout

```
Packages/TranslationCore/   Shared Swift package: engines, live translation, cache, tests
macOS/                      The macOS input method (InputMethodKit), built from project.yml
scripts/                    Build and install helpers
docs/                       Architecture and contributor guides
```

Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how the parts fit together.

## Roadmap

- [x] Shared translation core with debouncing, stale-result dropping and caching
- [x] macOS input method with inline live translation (Apple on-device)
- [x] Bring-your-own-key engines: OpenAI, Claude, DeepL, any OpenAI-compatible server (incl. Ollama)
- [x] Menu bar item and settings window
- [x] Any source language, styles, sentence caching, undo, per-app settings, custom shortcuts
- [x] Installer and first-launch setup guide
- [ ] Signed and notarized downloads
- [ ] Bundled on-device model (llama.cpp), downloaded on first launch
- [ ] Signed and notarized releases, Homebrew cask
- [ ] Windows (TSF), Linux (IBus/Fcitx), iOS keyboard

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md). Contributors are asked to agree to the [Contributor License Agreement](CLA.md) once, in their first pull request.

## License

OneTongue is free software under the [GNU General Public License v3.0](LICENSE). You can use, study, change and share it. If you distribute a modified version, it must stay under the GPL with its source available.
