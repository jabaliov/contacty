# Contributing

Bug reports, ideas, and pull requests are welcome, in English or Arabic.

## Never share real contacts

Don't put real names, phone numbers, emails, or screenshots of your contacts in issues, tests, or commits. Use the sample data (`--demo`), numbers reserved for fiction such as `+1 202 555 01xx`, the Saudi samples `055 000 00xx`, and `example.com` addresses.

## Layout

| Folder | Contents |
|---|---|
| `App/Core/` | Reading and saving contacts, issues, merging, language, updates, sample data |
| `App/Posters/` | Reading, drawing, and writing posters |
| `App/Tools/` | The tools behind MCP and the command, running inside the app |
| `App/Views/` | The interface |
| `CLI/` | The `contacty` command and the MCP server. Both pass requests to the app |
| `Updater/`, `Shared/` | The helper that downloads, checks, and installs updates |
| `Resources/` | Texts, icon, permissions |
| `Tests/` | Tests, all on sample data |

The icon is drawn in `docs/icon/contacty-icon.vectorcraft`. After changing it, export the SVG and run `./scripts/make-icon.py`.

## Before a pull request

```bash
./scripts/test.sh                       # unit tests, and that every text has English and Arabic
./scripts/check-privacy.sh              # looks for personal data and secrets
```

Open the built app with sample people:

```bash
open -n build/dd/Build/Products/Debug/Contacty.app --args --demo
# add any of: --open Sarah   --edit   --issues   --settings general|posters|tools|privacy   --help-topic posters
#             --update 9.0.0   -AppleLanguages "(ar)"
CONTACTY_DEMO=1 build/dd/Build/Products/Debug/Contacty.app/Contents/Helpers/contacty search Sarah
```

## Rules that keep contacts safe

1. Merging never loses information. The other cards are deleted only after the kept card is read again and checked.
2. Back up a card before changing or deleting it.
3. Tools that delete or make wide changes preview first.
4. Reading and saving contacts take turns: everything that touches `CNContactStore` goes through `SystemBackend` and its lock. Reading during a save takes numbers off cards, and macOS reports success.
5. Every change goes through `Book.commit`, which reads the cards back and records the change for Undo.
6. The app gets no internet permission, and no third-party packages are added without a discussion first.
7. Every text has English and Arabic, in simple words. Check both directions.
8. The interface follows Apple's Human Interface Guidelines.

## Permissions while developing

macOS ties access to Contacts to the app's signature. Run `./scripts/setup-signing.sh` once, and your permission survives rebuilds.
