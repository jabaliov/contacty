<div align="center">

<img src="docs/images/icon.png" width="128" alt="Contacty icon">

# Contacty

### The best way to manage your contacts on a Mac.

Find what's wrong, fix it in a click, edit hundreds of cards at once,<br>
and keep everything organized. It's free, and your contacts stay yours.

[![Build](https://github.com/jabaliov/contacty/actions/workflows/ci.yml/badge.svg)](https://github.com/jabaliov/contacty/actions/workflows/ci.yml)
[![CodeQL](https://github.com/jabaliov/contacty/actions/workflows/codeql.yml/badge.svg)](https://github.com/jabaliov/contacty/actions/workflows/codeql.yml)
[![Release](https://img.shields.io/github/v/release/jabaliov/contacty)](https://github.com/jabaliov/contacty/releases/latest)
![macOS 26 or later](https://img.shields.io/badge/macOS-26%20or%20later-black?logo=apple)
[![MIT license](https://img.shields.io/badge/license-MIT-green)](LICENSE)

[**Download**](https://github.com/jabaliov/contacty/releases/latest/download/Contacty.zip) · [Features](#features) · [Info posters](#info-posters) · [AI and Terminal](#ask-an-ai-or-use-terminal) · [Install](#install) · [Privacy](PRIVACY.md) · [العربية](README.ar.md)

<img src="docs/images/en/hero.jpg" width="860" alt="The Contacty window listing problems in sample contacts, with two cards for the same person ready to merge. Labels show an email typo fixed, two cards merged into one, and seven cards edited at once">

</div>

Contacty works on the contacts already on your Mac, the same ones as in Apple's app. Whatever you fix here reaches your iPhone through iCloud.

| | |
|---|---|
| 🩺 **[Find problems](#find-whats-wrong)** | Duplicates, wrong numbers, mistyped emails, missing names, and more |
| 🔗 **[Merge safely](#merge-without-losing-anything)** | Everything moves to one card before the other is deleted |
| ✏️ **[Edit in bulk](#edit-hundreds-at-once)** | One change on as many cards as you like |
| 🧹 **[Clean up values](#one-spelling-everywhere)** | One spelling for each title and company, one format for numbers |
| 🗂️ **[Organize](#groups-and-companies)** | Groups, companies, departments, and filters |
| ↩️ **[Undo](#private-with-a-way-back)** | Take back any change, even after you quit |
| 🔎 **[Search](#search-that-understands)** | By name, number, email, company, or city |
| 📱 **[Info posters](#info-posters)** | See who's calling, and where you know them from |
| 🤖 **[AI and Terminal](#ask-an-ai-or-use-terminal)** | An MCP server and a command, both off by default |

## Features

### Find what's wrong

Open **Issues** and Contacty shows every card that needs attention, grouped by problem, with an explanation and a fix. Repeated numbers and extra spaces can be fixed on all cards together. If something isn't a problem, tell Contacty to ignore it.

<div align="center">
<img src="docs/images/en/issues.jpg" width="860" alt="Eight kinds of problems with sample contacts: saved twice, mistyped email, number that looks wrong, repeated number, no clear name, extra spaces, name in the company field, and no way to get in touch">
</div>

### Merge without losing anything

Choose which card stays and what the name should be. Numbers, emails, addresses, notes, and groups all move to it. Contacty checks that everything arrived before it deletes the other card.

<div align="center">
<img src="docs/images/en/merge.jpg" width="860" alt="Two sample cards for Daniel Brooks become one card that has the number, both emails, the group, the birthday, and the note">
</div>

### Edit hundreds at once

Select the cards and set a company, department, job title, city, or group for all of them. For a single card, you can edit every field Apple has: phonetic names, related people, social profiles, Hijri birthdays, notes, photos, and posters.

<div align="center">
<img src="docs/images/en/bulk.jpg" width="860" alt="A list of selected sample contacts next to a panel that sets the company, city, and group for all 148 of them">
</div>

### One spelling, everywhere

Turn "Eng.", "engineer", and "Enginer" into one job title. Change how numbers begin, such as `07` to `+44` or `05` to `+966`. Fill in the company for everyone whose email ends in the same domain.

<div align="center">
<img src="docs/images/en/unify.jpg" width="860" alt="Different spellings of a job title, number beginnings, an email domain, and name prefixes, each changed to one value">
</div>

### Groups and companies

Drag people into groups. Browse your contacts by company, department, and job title without setting anything up. Turn a company into a group, or a group into a value on each card, and combine filters to find exactly who you need.

<div align="center">
<img src="docs/images/en/organize.jpg" width="860" alt="The Contacty sidebar with groups and companies, next to its ready-made lists and filters">
</div>

### Search that understands

Find people by name, email, company, city, or any part of a number, with or without the country code. Arabic spelling variants match each other.

<div align="center">
<img src="docs/images/en/search.jpg" width="860" alt="Four different searches, by name, number, city, and company, all find the same sample contact">
</div>

### Info posters

Your phone rings. You know the name, but not where you know them from. An **info poster** fills the iPhone's call screen with the job title, company, department, groups, city, birthday, and more.

<div align="center">
<img src="docs/images/en/posters.jpg" width="860" alt="Illustration. A normal call shows only a name. With Contacty, the call screen also shows the job title, company, department, group, city, birthday, and email">
</div>

- **For one person, or for hundreds.** Select the cards and choose **Contact Info Poster**.
- **It stays right.** Change the job or the company, and Contacty draws the poster again.
- **A color for each company**, so you can recognize a client or a colleague at a glance.
- **You stay in control.** Notes are left out unless you turn them on, and the earlier poster can be brought back.

Prefer a photo? Set your own poster and choose how it's cropped, or make one from the contact's photo.

### Private, with a way back

**Undo** (⌘Z) takes back any of the last 50 changes, large or small, even after you quit. Cards are also backed up on your Mac before each edit, merge, and deletion. There's no account and no tracking, and macOS itself keeps the app off the internet. [Read how](PRIVACY.md).

<div align="center">
<img src="docs/images/en/safe.jpg" width="860" alt="A backup every time, the app cannot go online, you approve deleting and merging, and the code is open source">
</div>

### English and Arabic

Both are complete, and the Arabic window is laid out from right to left. Choose the language in Settings.

## Ask an AI, or use Terminal

Contacty has a built-in [MCP](https://modelcontextprotocol.io) server and a command, `contacty`. Both are **off until you turn them on** in **Settings > AI and Command Line**, and they work while the app is open.

<div align="center">
<img src="docs/images/en/ai.jpg" width="860" alt="A sample chat where an assistant finds a contact saved twice and asks before merging, above three contacty commands in Terminal">
</div>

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

# Take back the last change, whoever made it
contacty undo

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

Every save is read back to make sure it all arrived, and merging deletes a card only after its information has reached the other one. **Undo** (⌘Z) takes back any of the last 50 changes. Cards are also backed up before edits, merges, and deletions, and the backups stay on your Mac. To bring a card back from one, choose **File > Import Cards** and pick its file.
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

<sub>The pictures are illustrations. All names, numbers, and emails in them are made up. Contacty is an independent project. It isn't made or endorsed by Apple. iPhone, iCloud, Mac, and macOS are trademarks of Apple Inc.</sub>
