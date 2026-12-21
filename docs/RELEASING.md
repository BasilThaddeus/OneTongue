# Releasing OneTongue

Releases are signed with a Developer ID and notarized by Apple, so macOS opens them without warnings. Only the maintainer can do this, because it needs the project's Apple Developer account.

## One-time setup

1. **Apple Developer Program.** Enroll at <https://developer.apple.com/programs/enroll>.
2. **Developer ID certificate.** In Xcode: Settings → Accounts → (team) → Manage Certificates… → + → **Developer ID Application**. Only the account holder can create it.
3. **Notarization credentials.** Create an app-specific password at <https://account.apple.com> (Sign-In and Security → App-Specific Passwords), then save it in your Keychain:

   ```sh
   xcrun notarytool store-credentials OneTongue --apple-id <your Apple ID email> --team-id <TEAMID>
   ```

   The password is stored in the Keychain; it never goes in the repository or in scripts.

Your Team ID is shown at <https://developer.apple.com/account> under Membership.

## Making a release

1. Update `MARKETING_VERSION` (and `CURRENT_PROJECT_VERSION`) in `macOS/project.yml`.
2. Build, sign and notarize:

   ```sh
   make release TEAM_ID=<TEAMID>
   ```

   This produces `build/OneTongue-<version>.dmg`, signed, notarized and stapled. It uploads nothing.
3. Try the disk image on a Mac (ideally one that has never built OneTongue): open it, double-click OneTongue, and check the installer and setup guide.
4. Publish it as a GitHub Release when you're ready.

## Notes

- Release builds use the **hardened runtime**, which notarization requires. Local builds (`make install`) stay ad-hoc signed so contributors don't need an Apple account.
- A stable Developer ID signature also stops the repeated Keychain prompts after each update.
