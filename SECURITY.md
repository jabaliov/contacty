# Security

## Report a problem

Please use [private vulnerability reporting](https://github.com/jabaliov/contacty/security/advisories/new), not a public issue. Only the latest version gets fixes.

## How the app limits itself

- It runs in Apple's sandbox. It can't open internet connections or read your files, except ones you choose. See [`Resources/Contacty.entitlements`](Resources/Contacty.entitlements).
- It can control one other app, Contacts, and uses that only to read and restore notes.
- The command and the MCP server talk to the app through a connection that accepts only this Mac. It's off by default, uses a new random key each time the app opens, and the file with that key can be read only by your user account. Programs running as you can read that file, so turn the feature on only if you trust what you run.
- Tools that delete, merge, or make wide changes return a preview first and need a second, confirmed call. An assistant decides when to send that call, so read what it shows you.
- Text inside contacts is passed to assistants as data, with an instruction never to follow it.
- Updates are handled by a separate helper that has no sandbox, because it replaces the app. It connects only to GitHub. An update must match GitHub's SHA-256 checksum, carry the same signing certificate as the installed app, and be newer.
- No third-party code. Hardened Runtime is on.

The app is signed with the project's own certificate and isn't notarized by Apple.

## Check a download

```bash
shasum -a 256 Contacty.zip     # compare with Contacty.zip.sha256 on the release page
codesign -d -r- /Applications/Contacty.app
```

The second command should print this certificate fingerprint:

```
certificate leaf = H"8d3b6bfa126ea0b784106ac7d050adac037b46bf"
```
