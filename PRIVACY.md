# Privacy

Contacty has no account, no analytics, and no server.

**On your Mac only**

- Contacty works on the contacts already on your Mac, through Apple's Contacts framework. If you use iCloud or another account, that account syncs your changes, as it does for Apple's own app.
- Cards are copied to a backups folder before every edit, merge, and deletion. The folder is inside the app's own container. Open it from **Settings > Privacy and Backups**, and delete old files whenever you like. What Undo needs for the last 50 changes is kept beside it. The files aren't encrypted beyond what macOS does.
- Info posters can be seen by people near your iPhone when a call comes in. Notes are never written on them unless you turn that on.

**The only connection**

Once a day a small helper inside the app asks GitHub whether there is a new version. GitHub sees your IP address, as with any website. Nothing about you or your contacts is sent. You can turn this off in **Settings > General**. Updates are installed only when you click the button.

The app itself runs in Apple's sandbox without permission to connect to the internet. The helper is a separate program, and the app never gives it any contact information.

**AI assistants and the command line**

These are off until you turn them on. While they're on, programs you run on this Mac can read and change your contacts through Contacty. An AI assistant sends what it reads to its own service, under that service's privacy policy. Turn it off at any time in **Settings > AI and Command Line**.
