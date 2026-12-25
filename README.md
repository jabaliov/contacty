<div align="center">

<img src="docs/images/icon.png" width="128" alt="Contacty icon">

# Contacty

### Know who's calling. Fix the rest in minutes.

A free Mac app that turns years of messy contacts into a list you can trust,<br>
and puts the details that matter on your iPhone's call screen.

[![Build](https://github.com/jabaliov/contacty/actions/workflows/ci.yml/badge.svg)](https://github.com/jabaliov/contacty/actions/workflows/ci.yml)
[![CodeQL](https://github.com/jabaliov/contacty/actions/workflows/codeql.yml/badge.svg)](https://github.com/jabaliov/contacty/actions/workflows/codeql.yml)
[![Release](https://img.shields.io/github/v/release/jabaliov/contacty)](https://github.com/jabaliov/contacty/releases/latest)
![macOS 26 or later](https://img.shields.io/badge/macOS-26%20or%20later-black?logo=apple)
[![MIT license](https://img.shields.io/badge/license-MIT-green)](LICENSE)

[**Download**](https://github.com/jabaliov/contacty/releases/latest/download/Contacty.zip) · [Info posters](#info-posters) · [Features](#features) · [AI and Terminal](#ask-an-ai-or-use-terminal) · [Install](#install) · [Privacy](PRIVACY.md) · [العربية](README.ar.md)

<img src="docs/images/hero.png" width="860" alt="The Contacty window with a sample card, next to an illustration of an iPhone call that shows the person's job title, company, department, group, city, birthday, and email">

</div>

## Info posters

Your phone rings. You know the name, but not where you know them from.

An **info poster** answers that before you do. Contacty draws the job title, company, department, groups, city, birthday, and more on the contact's poster, so they fill the iPhone screen during the call.

<div align="center">
<img src="docs/images/posters.png" width="860" alt="Illustration. A normal call shows only a name. With info posters, three calls also show a job title, company, department, and more, each in its company's color">
</div>

- **One click for one person, or for hundreds.** Select the cards and choose **Contact Info Poster**.
- **It stays right.** Change the job or the company, and Contacty draws the poster again.
- **A color for each company**, so you can recognize a client or a colleague at a glance.
- **You stay in control.** Notes are left out unless you turn them on, and the earlier poster can be brought back.

Prefer a photo? Set your own poster and choose how it's cropped, or make one from the contact's photo.

## Features

**Find what's wrong.** Contacty lists duplicate cards, numbers that can't be right, mistyped emails such as `gmial.com`, names saved as companies, and cards with no way to reach anyone. Most take one click to fix.

<div align="center">
<img src="docs/images/issues.png" width="860" alt="The Issues list with two sample cards for the same person, ready to merge">
</div>

**Merge without losing anything.** Numbers, emails, addresses, notes, and groups all move to the card that stays. Contacty checks that everything arrived before it deletes the other card.

**Edit hundreds of cards at once.** Set a company, a city, or a job title for everyone you select. Turn "Eng.", "engineer", and "Engineer" into one spelling. Change the beginning of every number from `05` to `+966`, or fill in the company from an email's domain.

**Groups that work for you.** Drag cards into groups, turn everyone at a company into a group, or turn a group into a value on each card.

**Search that understands.** Find people by name, number, email, company, or city, with or without the country code. Arabic spelling variants match each other.

**Every field Apple has.** Phonetic names, related people, social profiles, Hijri birthdays, notes, photos, and posters. It works on the same contacts as Apple's app, so changes reach your iPhone through iCloud.

**English and Arabic.** Both are complete, and the Arabic window is laid out from right to left. Choose the language in Settings.

**A way back.** Cards are backed up on your Mac before each edit, merge, and deletion.

## Ask an AI, or use Terminal

Contacty has a built-in [MCP](https://modelcontextprotocol.io) server and a command, `contacty`. Both are **off until you turn them on** in **Settings > AI and Command Line**, and they work while the app is open.

### Connect an assistant

In that same settings tab, click **Copy** next to your assistant. For Claude Code, it copies this:

```bash
claude mcp add --scope user contacty -- /Applications/Contacty.app/Contents/Helpers/contacty mcp
```

For Claude Desktop, Cursor, and other apps that use MCP, add this to their settings file:

```json
{
  "mcpServers": {
    "contacty": {
      "command": "/Applications/Contacty.app/Contents/Helpers/contacty",
      "args": ["mcp"]
    }
  }
}
```

Then ask in your own words, in any language your assistant speaks:

> **You:** Here's the attendee list from Tuesday. Add anyone I don't have, with their company and job title, and put them all in a group called "Riyadh Summit".

> **You:** Find people who are saved twice and show me what you'd merge.

> **You:** Everyone with an @example.edu email works at Example University. Fill that in, but don't replace a company that's already there.

> **You:** Make info posters for everyone in my Work group.

The assistant gets 23 tools for searching, editing, merging, groups, and posters. Deleting, merging, and other wide changes return **a preview first**. Assistants are told to show it to you and wait for your yes.

> [!NOTE]
> An assistant sends the contacts it reads to its own service. Turn this on only if you're comfortable with that.

### Use Terminal

Copy the command from the same settings tab once to add `contacty` to Terminal. Then:

```bash
# Who do I know at Palm Studio in Boston?
contacty search --company "Palm Studio" --city Boston

# One job title instead of three
contacty rename-value job "Eng." "Engineer"

# Set the company from the email's domain. Shows a preview until you add --yes
contacty company-by-email @example.edu --company "Example University"

# Put everyone from one company in a group
contacty value-to-group company "Palm Studio" --group "Palm Studio"

# Info posters for everyone in a group
contacty search --group Work --limit 200 --json | jq -r '.contacts[].id' | xargs contacty poster --info

# See what looks wrong, then fix extra spaces everywhere
contacty issues
contacty fix spaces
```

Add `--json` to any command for scripts. `contacty help` lists everything, and `contacty tools` describes each MCP tool.

## Install

You need a Mac with **macOS 26 or later**. For changes and posters to reach your iPhone, keep your contacts in iCloud with the same Apple Account on both.

### Quick way

Paste this into Terminal. It downloads the latest release, checks it, and puts it in Applications.

```bash
curl -fsSL https://raw.githubusercontent.com/jabaliov/contacty/main/scripts/install.sh | bash
```

You can [read the script](scripts/install.sh) first. It's short.

### By hand

1. [Download Contacty.zip](https://github.com/jabaliov/contacty/releases/latest/download/Contacty.zip) and open it.
2. Move **Contacty** to your **Applications** folder and open it.
3. macOS says it can't check the app, because it isn't notarized by Apple. Click **Done**.
4. Open **System Settings > Privacy & Security**, scroll down, and click **Open Anyway**.

### Permissions

| Permission | Why |
|---|---|
| **Contacts** (required) | To show and edit your cards |
| **Automation: Contacts** (when needed) | macOS lets only Apple's Contacts app open notes, so Contacty asks it to read them and put them back |

Updates install from inside the app, only when you click. Each one is checked first.

## Good to know

- Posters use parts of macOS that Apple doesn't document. A future macOS could change how they work.
- iCloud can take a few minutes to bring a poster to your iPhone. Removing a poster on the Mac doesn't remove it from the iPhone until you set another one.
- Changes sync like any other change to your contacts. Contacts kept only on your Mac don't reach your iPhone.
- **Unify Numbers** is made for Saudi mobile numbers. Changing how numbers begin works for any country.
- The app has to be open for MCP and the command to work.

## Questions

<details>
<summary><b>Is it safe for my contacts?</b></summary>

Cards are backed up before edits, merges, and deletions, and merging deletes a card only after its information has arrived. The backups stay on your Mac. To bring a card back, choose **File > Import Cards** and pick its file.
</details>

<details>
<summary><b>Where do my contacts go?</b></summary>

Nowhere. The app is in Apple's sandbox without permission to connect to the internet. A small separate helper asks GitHub for updates, and it has no access to your contacts. See [PRIVACY.md](PRIVACY.md).
</details>

<details>
<summary><b>Why does macOS warn me?</b></summary>

Notarization needs a paid Apple developer account, which this free project doesn't have. Every release has a checksum and the same signature, so you can [check it yourself](SECURITY.md#check-a-download).
</details>

<details>
<summary><b>Can I try it without touching my contacts?</b></summary>

Yes. This opens it with made-up people. Nothing you do there is saved:

```bash
open -n /Applications/Contacty.app --args --demo
```
</details>

<details>
<summary><b>How do I remove it?</b></summary>

Quit the app and move it to the Trash. Your contacts stay as they are. This also deletes its settings **and the card backups**:

```bash
rm -rf ~/Library/Containers/io.github.jabaliov.contacty ~/.contacty
```
</details>

## Build it yourself

You need Xcode 26 or later. There is nothing else to install.

```bash
git clone https://github.com/jabaliov/contacty.git
cd contacty
./scripts/test.sh
./scripts/build.sh --install
```

See [CONTRIBUTING.md](CONTRIBUTING.md). Using an AI assistant? Point it at [AGENTS.md](AGENTS.md).

## Made by

**Mohammed Jabali** ([@jabaliov](https://github.com/jabaliov)) makes small, useful tools and some interesting games.

- [Call Cleaner](https://github.com/jabaliov/call-cleaner): clears the calls you're done with from your Mac and iPhone call list
- [Hazzer Al Kalima](https://github.com/jabaliov/hazzer-al-kalima): an accessible Arabic word puzzle
- [Rejje Al Laqta](https://github.com/jabaliov/rejje-al-laqta): a daily Arabic puzzle game
- [Sharaeh](https://github.com/jabaliov/sharaeh): splits long images into slices, right in your browser

If Contacty helps you, a star helps other people find it.

## License

[MIT](LICENSE). Use it, change it, share it, or sell it.

<sub>All names, numbers, and emails in the pictures are made up, and the iPhone screens are illustrations. Contacty is an independent project. It isn't made or endorsed by Apple. iPhone, iCloud, Mac, and macOS are trademarks of Apple Inc.</sub>
