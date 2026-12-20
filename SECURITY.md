# Security Policy

OneTongue is an input method: it sees everything typed while it's active. Security and privacy issues matter a lot here.

## Reporting a vulnerability

Please **don't open a public issue**. Use GitHub's private reporting instead: go to the repository's **Security** tab and choose **Report a vulnerability**. You'll get a reply within a few days.

## Our commitments

- With the default Apple engine, typed text never leaves the Mac.
- Typed text is never logged or written to disk.
- Cloud engines are opt-in, show which service receives text, and store API keys only in the macOS Keychain.
- While a password field is focused, macOS switches to a secure input mode and input methods don't receive the keystrokes.
