# Signing local builds

macOS remembers permissions (Accessibility, Keychain access) for an app's **signature**. Builds made without a certificate are "ad-hoc" signed, and every rebuild gets a different signature, so macOS treats each one as a new app: you have to grant Accessibility again, and the Keychain asks again for your API key.

A free **Apple Development** certificate fixes this. Its signature stays the same across rebuilds.

## Setting it up (free, about two minutes)

1. Open **Xcode → Settings → Accounts** and add your Apple ID with **+** (a free account is fine).
2. Select your account, click **Manage Certificates…**, then **+ → Apple Development**.
3. Run `make install` again. It finds the certificate and signs with it automatically.

Signing is optional: without a certificate, or if signing fails for any reason, `make install` builds ad-hoc signed as before. To always skip signing, run `ONETONGUE_ADHOC=1 make install`.

After the first signed install, grant Accessibility once more (remove the old OneTongue entry with **−** first). From then on, it stays granted across updates.

## If permissions are stuck

If OneTongue is switched on in **Privacy & Security → Accessibility** but still asks:

```sh
tccutil reset Accessibility com.onetongue.inputmethod.OneTongue
pkill -x OneTongue
```

Then press ⌃⌥R, allow OneTongue when macOS asks, and press ⌃⌥R again.

This is only for local builds. Downloaded releases are signed with a Developer ID (see [RELEASING.md](RELEASING.md)).
