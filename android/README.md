# Chore Board for Android

The same board as the iPhone and web versions, sharing the same Firebase data. Changes show up live. Needs Android 8 or later. GitHub builds it, so Android Studio isn't needed.

<p>
<img src="../docs/screenshots/android/1-board.png" width="200" alt="Board">
<img src="../docs/screenshots/android/2-schedule.png" width="200" alt="Schedule">
<img src="../docs/screenshots/android/6-shopping.png" width="200" alt="Shopping">
<img src="../docs/screenshots/android/7-costs.png" width="200" alt="Costs">
</p>

## Get the app

Send this link to each Android phone, open the file and allow the install when Android asks:

**https://github.com/afsallais/IOS-Chore-Board/releases/download/android/ChoreBoard.apk**

That's needed once. After that the app looks for a new version when it's opened and shows an **Update** button. Settings → **Check for updates** looks straight away. The first time, Android asks to allow Chore Board to install updates.

- If the old **ChoreBoard-trial** is installed, uninstall it first. It was signed with a different key.
- The download is public, and everyone with the app sees and can change this household's board.

## Release a new version

Merge the change to `main`. GitHub tests it, signs it with your key and offers it to every phone. Raise `versionName` in `app/build.gradle.kts` if you want a new number shown; the internal number goes up by itself.

## One-time setup

**1. Alerts.** In the [Firebase console](https://console.firebase.google.com/project/trash-removal-27506/settings/general), choose **Add app → Android**, with package name `com.afsallais.choreboard`. Download `google-services.json` and upload it to `android/app` here. It holds public identifiers, not secrets. Skip Firebase's remaining steps.

**2. Signing key.** In PowerShell on your PC, run:

```
irm https://raw.githubusercontent.com/afsallais/IOS-Chore-Board/main/android/make-signing-key.ps1 | iex
```

It makes a key, copies each value for you, and tells you which [GitHub secret](https://github.com/afsallais/IOS-Chore-Board/settings/secrets/actions) to paste it into: `ANDROID_KEY` and `ANDROID_KEY_PASSWORD`. Back up the folder it creates. Never put the key in the repository or a chat.

Then run **Android build** again.
