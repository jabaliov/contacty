# Changelog

This project follows [Semantic Versioning](https://semver.org).

## 1.1.0

- **Fixed: phone numbers could disappear.** When Contacty read your contacts in the background while it was saving many cards, macOS could take numbers off some of them and still report success. Reading and saving now take turns
- Every save is read back. Anything that didn't arrive is saved again, and you're told if it still doesn't
- Undo and redo, for edits, merges, deletions, groups, and posters: ⌘Z in the app, `contacty undo` in Terminal, and `undo` for AI assistants. The last 50 changes are kept, even after you quit
- A new issue finds cards whose number is only in a social profile, where WhatsApp and the call screen don't look, and puts it in the phone field
- Changing or renaming a company now keeps a backup first, as every other edit does

If you used an earlier version, check **No Phone Number** in the sidebar for people whose number should be there.

## 1.0.3

- The update card in the sidebar is shown in full. In 1.0.2 it could end up below the window, along with Settings and Help

## 1.0.2

- Searching with a country code now finds numbers saved without it, so +966 55 000 0002 finds 055 000 0002
- A new version is now impossible to miss: Contacty asks once, and a solid card stays in the sidebar until you update
- A waiting update is remembered after you quit, and an update that fails says why in the sidebar

## 1.0.1

- A long sidebar no longer shows through the Settings and Help buttons at the bottom
- The country code in “Replace With” is no longer shown backwards in Arabic

## 1.0.0

First public release.

- Info posters: job title, company, department, groups, city, birthday, and more on the iPhone's call screen, with a color for each company. They're drawn again when a card changes
- Your own posters and photos, with cropping and zoom
- Issues: duplicates, wrong numbers, mistyped emails, names saved as companies, and more, with one-click fixes
- Merging that checks everything has arrived before deleting a card
- Edit many cards at once, unify values, change how numbers begin, and fill in companies from email domains
- Groups and companies in the sidebar, with drag and drop
- Search by name, number, email, company, or city, with Arabic spelling variants
- Complete English and Arabic interfaces
- MCP server for AI assistants and the `contacty` command, both off by default
- Backups before every edit, merge, and deletion
- Built-in updates, checked by checksum and signature
