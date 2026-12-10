# Installing Overseer OS

This guide gets you from the source code to Overseer OS running on your own Mac, signed as your
own app. It takes about half an hour, plus Sentient OS's first-time setup. For what the fork adds,
see [Overseer OS.md](Overseer%20OS.md).

---

## What you need

| | |
|---|---|
| **Mac** | Apple silicon (M1 or newer), macOS 15.4 or later, 8 GB of RAM, about 10 GB free |
| **Xcode** | Xcode 26, from the App Store |
| **Apple account** | Any Apple ID. The free Personal Team is enough; a paid developer account isn't needed |
| **An AI** | What Sentient OS uses: a ChatGPT or Claude account, an API provider, or a local model |
| **Optional** | [Claude Code](https://claude.com/claude-code), for agents with `engine: claude-code` and for fixing update problems (change 18) |

Overseer OS is a separate app (`com.overseeros.app`), so you can keep the official Sentient OS
installed beside it.

---

## 1. Get the source

Overseer OS is the `custom` branch of a Sentient OS repository.

- **Starting fresh:** clone the repository you were given and check out `custom`:

  ```bash
  git clone <the Overseer OS repository> sentient-os
  ```

  ```bash
  cd sentient-os && git checkout custom
  ```

- **Adding it to your own Sentient OS checkout:** fetch the fork as a second remote and merge it:

  ```bash
  git remote add overseer <the Overseer OS repository>
  ```

  ```bash
  git fetch overseer && git merge overseer/custom
  ```

- **Wanting only some changes:** each change in [Overseer OS.md](Overseer%20OS.md) lists its files
  (**Code**) and the changes it depends on (**Needs**). Copy those files, or cherry-pick that
  change's commits (`git log --oneline main..custom` lists them with plain names).

For automatic Sentient OS updates (change 18), the official repository must be a remote named
`upstream`:

```bash
git remote add upstream https://github.com/Sentient-OS-Labs/sentient-os.git
```

The checkout is expected at `~/sentient-os`. Elsewhere works too, but then the app can't find the
update script until you tell it where the checkout is:

```bash
defaults write com.overseeros.app updates.repo /path/to/your/checkout
```

---

## 2. Sign it as your own

macOS ties privacy permissions (Full Disk Access, Accessibility, the microphone) to the app's
signature. Signing with your own certificate keeps them from being reset on every build.

1. In Xcode, open **Settings → Accounts** and add your Apple ID.
2. Select your team and press **Manage Certificates… → + → Apple Development**.
3. Find your **team ID**: it's the 10 characters in brackets after your team's name in Xcode's
   Signing settings, or in **Keychain Access** under the certificate's Organizational Unit.
4. Create `Signing.local.xcconfig` in the repository's root, beside `Signing.xcconfig`. Git ignores
   it, so it stays yours:

   ```
   DEVELOPMENT_TEAM = ABCDE12345
   CODE_SIGN_STYLE = Manual
   CODE_SIGN_IDENTITY = Apple Development
   ```

Don't set signing in Xcode's Signing & Capabilities tab: Sentient OS's build rejects project-level
signing settings. Everything else reads the team from this file, including the deploy script's
checks.

**Changing the app's identity** (only if you run two forks side by side). The bundle ID is
`com.overseeros.app`. To change it, change all of these together:
- `PRODUCT_BUNDLE_IDENTIFIER` in the Xcode project
- the wake helper's plist file name and the label inside it (`com.overseeros.app.WakeHelper.plist`)
- `machServiceName` in `Sentient OS macOS/Scheduling/WakeHelperProtocol.swift`

---

## 3. Build, install and check

```bash
Scripts/overseer_deploy.sh
```

This builds the app, installs it at `build/Sentient OS.app`, opens it, and checks:
- the code signature
- that the app is signed with your certificate and team
- the overnight wake helper, running and armed
- the 3:00 wake
- the login item

It ends with "Deployed and verified", or lists what failed.

On the first run some checks will fail until you finish Sentient OS's setup (the next section),
because macOS needs your approval for the wake helper. Run the script again afterwards.

You can also press Run in Xcode, but the script does the checks, and it keeps the build it replaces
so you can roll back (Settings → System → Previous build → **Roll back**).

---

## 4. First launch and permissions

Sentient OS's onboarding walks you through choosing your AI and sources, and downloads the
on-device model. macOS then asks for permissions as features need them:

| Permission | Where to grant it | What uses it |
|---|---|---|
| **Allow in the Background** | System Settings → General → Login Items & Extensions | The overnight wake helper and the 3:00 knowledge update |
| **Full Disk Access** | System Settings → Privacy & Security | Reading Apple Mail (several email accounts, change 17), Messages, WhatsApp and Apple Notes |
| **Accessibility** | System Settings → Privacy & Security | Workspaces (change 16), and remembering apps for Welcome back if you turn it on (change 15) |
| **Automation** | Asked the first time it's needed | Sentient OS's actions in other apps |
| **Calendars, Notifications, Microphone** | Asked the first time they're needed | Sentient OS's calendar, alerts and dictation |

Every permission is optional. A feature that lacks one says so instead of failing quietly.

---

## 5. What it costs to run

Overseer OS uses the AI you chose in Sentient OS. With a ChatGPT or Claude subscription, its use
counts toward your plan's limits. With an API key you pay per use. On top of Sentient OS's own
use, the fork adds:

- **Knowledge insights (change 13):** at most one read every 6 hours, and only when notes changed.
  Each read is up to 90,000 characters of notes (roughly 25,000 tokens).
- **Agents (change 14):** one AI run per scheduled run, sized by what the agent reads. Nothing runs
  until you approve it. A Claude Code agent can run for up to 30 minutes.
- **The obelisk:** one short run whenever your agents change, and one when you ask it to write an
  agent.

To stop all of it at once: pause your agents (right-click → Pause), and turn off **Update
automatically** in Settings → System.

---

## 6. Keeping it up to date

Leave **Update automatically** on (Settings → System → Sentient OS updates). Once a day Overseer OS
does the following:
1. merges any new Sentient OS release, in a separate copy of the code
2. builds it and runs the tests
3. installs it when you've left the Mac alone for 10 minutes

If something breaks, it writes a report and opens Claude Code on it. If an update misbehaves, press
**Roll back**. Details are in change 18.

---

## 7. Uninstalling

1. In Overseer OS, open Settings → System → **Uninstall**. This clears local knowledge, setup and
   credentials, restores your sleep settings and removes the wake helper and the login item.
2. Delete `build/Sentient OS.app` and the folder `~/Library/Application Support/SentientOS/Updates`
   (it holds the previous build and the update worktree).
3. Remove the permissions you granted in System Settings → Privacy & Security.
4. Delete the repository if you no longer want the source.

The official Sentient OS, if installed, isn't affected.

---

## If something goes wrong

| What you see | What to do |
|---|---|
| `FAILED: no bundle ID or signing team` | Create `Signing.local.xcconfig` (step 2) |
| `FAILED: build` | Open the log the message names. Signing errors usually mean the certificate isn't in your keychain (step 2) |
| `FAILED: wake helper running` or `login item enabled` | Allow it in System Settings → General → Login Items & Extensions, then run the script again |
| `FAILED: designated requirement` | The app was signed ad hoc, not with your certificate: check `CODE_SIGN_IDENTITY` in step 2 |
| Permissions reset after every build | Same cause: sign with your Apple Development certificate |
| Something broke after a build or update | Settings → System → **Roll back**, or `Scripts/overseer_deploy.sh --rollback` |

---

Overseer OS is by Shayaan Khan, co-authored with Claude Code. It's licensed AGPL-3.0, like
Sentient OS.
