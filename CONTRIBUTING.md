# Contributing to OneTongue

Thanks for helping. Bug reports, ideas, translations-quality reports and code are all welcome.

## Before you start

- **Bugs and ideas:** open an issue using one of the templates.
- **Bigger changes** (a new engine, a new platform, UI changes): open an issue first so we can agree on the approach before you put in the work.
- **Small fixes:** go straight to a pull request.

## Development setup

```sh
brew install xcodegen
git clone https://github.com/BasilThaddeus/OneTongue.git
cd OneTongue
make test      # shared logic, runs anywhere Swift runs
make project   # then open macOS/OneTongue.xcodeproj
make install   # build and install the input method
```

Debugging an input method: it runs as its own process, launched by macOS. After `make install`, attach Xcode with **Debug → Attach to Process → OneTongue**. Logs show in Console.app (filter by "OneTongue").

## Where code goes

- Logic that doesn't depend on a platform belongs in `Packages/TranslationCore` and must keep building on Linux (CI checks this). That's what lets the future Windows and Linux versions reuse it.
- Anything that uses AppKit or InputMethodKit belongs in `macOS/`.
- New translation engines: see [docs/adding-a-provider.md](docs/adding-a-provider.md).

## Pull requests

- Keep each PR focused on one change.
- Add or update tests for logic in `TranslationCore`.
- Run `make test` and make sure CI passes.
- Describe what you changed and how you tested it. For UI changes, include a screenshot or short recording.
- Never commit API keys or other secrets.

## Contributor License Agreement

Your first pull request asks you to confirm that you agree to the [CLA](CLA.md), by ticking the box in the pull request template. You keep the copyright in your work. The CLA lets the project keep OneTongue under the GPL while also being able to offer it under other terms, for example in the Mac App Store, which the GPL alone doesn't allow.

## Code of conduct

Everyone taking part is expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).
