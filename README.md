<div align="center">

# OneTongue

**Type in your language. Send it in theirs.**

A Mac keyboard that translates as you type, in any app.

[![CI](https://github.com/BasilThaddeus/OneTongue/actions/workflows/ci.yml/badge.svg)](https://github.com/BasilThaddeus/OneTongue/actions/workflows/ci.yml)
[![License: GPL v3](https://img.shields.io/badge/license-GPLv3-blue.svg)](LICENSE)
![macOS 26+](https://img.shields.io/badge/macOS-26%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-orange?logo=swift)

<img src="docs/demo.gif" alt="Typing 'The bank of the river is beautiful.' in TextEdit with OneTongue: the Spanish translation appears underlined as you type, changes from 'El banco' to 'La orilla del río' once the meaning is clear, and Return inserts it" width="720">

</div>

OneTongue is a keyboard (an input method) for macOS. Turn it on with a shortcut, type in your own language in any app, and the translation appears right where you're typing. It re-translates the whole sentence as you go, so it **corrects itself** when later words change the meaning: "The bank" starts as *El banco*, then becomes *La orilla del río* once you type "of the river".

> **Status:** early development (v0.1). Expect rough edges. Contributions are very welcome.

## Features

- **Works everywhere you type:** Messages, Mail, Slack, browsers, documents. No copying and pasting.
- **Any language to any language,** with a shortcut to swap direction when you reply.
- **See what it means:** the panel translates each translation back into your language, so you can check it before you send.
- **Read replies too:** select text in any app and press ⌃⌥R to translate it into your language.
- **Glossary:** names and terms to keep as they are, or to always translate a fixed way.
- **Other ways to say it:** press ↓ while typing to pick from a few alternative translations.
- **Knows which way to translate:** write in either of your two languages and OneTongue notices which one (for languages that share an alphabet, like English and Spanish).
- **Choose your engine:** Apple's free on-device translation, or your own key for DeepL, Claude, OpenAI, or a local model through Ollama.
- **Styles:** Natural, Casual, Formal, or something fun like Pirate or Shakespearean (AI engines).
- **Per-app settings:** Armenian in WhatsApp, English in Mail, and never translate in Terminal.
- **Undo a translation** right after inserting it, and get your original text back.
- **Light on usage:** finished sentences are remembered, so only the sentence you're typing is sent again.
- **Private by design:** API keys live in the macOS Keychain, password fields are never touched, and with Apple's engine nothing leaves your Mac.

## How to use it

1. Switch to **OneTongue** in the input menu in the menu bar. With translation off, it types normally.
2. Press **⌃⌥T** to turn translation on.
3. Type. The translation appears underlined, and what you typed shows in a small panel under the cursor.
4. Press **Return** or **Tab** to insert the translation, or **Esc** to keep what you typed.

| Shortcut | What it does |
|---|---|
| ⌃⌥T | Turn translation on or off |
| ⌃⌥S | Swap the two languages |
| ⌃⌥Z | Switch the text you just inserted between translation and original |
| ⌃⌥R | Translate the selected text in any app into your language |
| ↓ / ↑ (while typing) | Show other ways to say it and choose one; Return inserts it, Esc goes back |

⌃⌥R needs Accessibility access (System Settings → Privacy & Security → Accessibility) to read the selection. Without it, right-click selected text and choose **Services → Translate with OneTongue**.

You can change the shortcuts, languages, engine and style from OneTongue's icon in the menu bar or in **Settings**. To give an app its own languages, open the menu bar icon while you're in that app and choose **Separate Settings for** that app.

## Translation engines

| Engine | What you need | Where your text goes |
|---|---|---|
| **Apple (on-device)**, the default | The languages downloaded in System Settings → General → Language & Region → Translation Languages | Stays on your Mac |
| **DeepL** | Your own [API key](https://www.deepl.com/your-account/keys). The free plan works, and Settings shows how much you've used this month. | DeepL |
| **Claude (Anthropic)** | Your own [API key](https://console.anthropic.com/settings/keys) | Anthropic |
| **OpenAI** | Your own [API key](https://platform.openai.com/api-keys) | OpenAI |
| **Custom / local server** | Any OpenAI-compatible server: Ollama, LM Studio, llama.cpp, OpenRouter, Groq | Wherever that server runs |

Press **Test** in Settings to check an engine before typing with it. To use a local model with [Ollama](https://ollama.com), run `ollama pull <model>`, then choose **Custom / local server** with the URL `http://localhost:11434/v1` and the model's name.

## Install

Signed downloads are coming. For now, build it yourself (it takes a couple of minutes):

**You need:** macOS 26 or later, Xcode 26 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
git clone https://github.com/BasilThaddeus/OneTongue.git
cd OneTongue
make install
```

A setup guide opens the first time OneTongue starts. It turns the keyboard on, helps you choose languages and an engine, and lets you try it. You can reopen it any time from the menu bar icon.

<details>
<summary>More commands for developers</summary>

| Command | What it does |
|---|---|
| `make test` | Runs the unit tests for the shared translation logic |
| `make project` | Generates `macOS/OneTongue.xcodeproj` to open in Xcode |
| `make build` | Debug build |
| `make dmg` | Unsigned disk image for testing the installer on your own Mac |
| `make release TEAM_ID=YOURTEAMID` | Signed, notarized disk image (maintainer only, see [docs/RELEASING.md](docs/RELEASING.md)) |

To try the interface without any translation engine, use the built-in mock engine:

```sh
defaults write com.onetongue.inputmethod.OneTongue provider mock
pkill -x OneTongue   # macOS restarts it on the next keystroke
```

</details>

## Project layout

```
Packages/TranslationCore/   Shared Swift package: engines, live translation, cache, tests
macOS/                      The macOS input method (InputMethodKit), built from project.yml
scripts/                    Build, install and release helpers
docs/                       Architecture, contributor and release guides
```

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains how the parts fit together, and [docs/adding-a-provider.md](docs/adding-a-provider.md) shows how to add a translation engine.

## Roadmap

- [x] Live translation in any app, with self-correction
- [x] Apple on-device, DeepL, Claude, OpenAI and local-model engines
- [x] Any language pair, styles, per-app settings, undo, custom shortcuts
- [x] Menu bar controls, settings window, installer and setup guide
- [x] Back-translation check, translating selected text, glossary
- [x] Automatic language detection, alternative translations
- [ ] Signed and notarized downloads, Homebrew cask
- [ ] Bundled on-device model, downloaded on first launch
- [ ] Windows (TSF), Linux (IBus/Fcitx) and iOS keyboards

## Contributing

Bug reports, ideas and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) to get started. Contributors are asked to agree to the [Contributor License Agreement](CLA.md) once, in their first pull request.

## License

OneTongue is free software under the [GNU General Public License v3.0](LICENSE). You can use, study, change and share it. If you distribute a modified version, it must stay under the GPL with its source available.
