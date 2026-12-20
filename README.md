# OneTongue

**Type in English. Send it in any language.**

OneTongue is a keyboard input method for macOS that translates as you type. Switch it on with a shortcut, write in English in any app, and the translation appears inline. As you add words it re-translates the whole sentence, so it corrects itself when later words change the meaning.

> Status: early development (v0.1). Expect rough edges. Contributions are very welcome.

## How it works

1. Pick **OneTongue** as your input source. With translation off it types normal English.
2. Press **⌃⌥T** (Control-Option-T) to turn translation on.
3. Type in English. The translation shows underlined in the text field, and your English appears in a small panel under the cursor.
4. Press **Return** or **Tab** to insert the translation, or **Esc** to insert your English instead.

Pick the target language from the input menu in the menu bar.

By default, translation runs **on your Mac** with Apple's Translation framework. It's free, works offline, and your text never leaves the computer. Cloud and LLM engines are planned (see the roadmap).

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

Then add OneTongue in **System Settings → Keyboard → Text Input → Input Sources → Edit… → + → English → OneTongue**, and download your languages in **System Settings → General → Language & Region → Translation Languages**.

Other commands:

| Command | What it does |
|---|---|
| `make test` | Runs the unit tests for the shared translation logic |
| `make project` | Generates `macOS/OneTongue.xcodeproj` to open in Xcode |
| `make build` | Debug build |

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
- [ ] Settings app: custom shortcut, source language, engine choice
- [ ] More engines: DeepL, Google, LLMs (Claude, OpenAI), local models (Ollama)
- [ ] Signed and notarized releases, Homebrew cask
- [ ] Windows (TSF), Linux (IBus/Fcitx), iOS keyboard

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md). Contributors are asked to agree to the [Contributor License Agreement](CLA.md) once, in their first pull request.

## License

OneTongue is free software under the [GNU General Public License v3.0](LICENSE). You can use, study, change and share it. If you distribute a modified version, it must stay under the GPL with its source available.
