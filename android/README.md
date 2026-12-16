# Chore Board for Android

The same board as the iPhone and web versions, sharing the same Firebase data. Changes show up live. Needs Android 8 or later. GitHub builds it, so Android Studio isn't needed.

<p>
<img src="../docs/screenshots/android/1-board.png" width="200" alt="Board">
<img src="../docs/screenshots/android/2-schedule.png" width="200" alt="Schedule">
<img src="../docs/screenshots/android/3-points.png" width="200" alt="Points">
<img src="../docs/screenshots/android/4-settings.png" width="200" alt="Settings">
</p>

## Get the app

Open **Actions → Android build**, pick the newest green run and download the APK under *Artifacts*. Unzip it and send the `.apk` to the phone. Open it there and allow installing from that app when Android asks.

- **ChoreBoard** is signed with your own key, so each version updates the last.
- **ChoreBoard-trial** is built while there is no key yet. Uninstall it before installing anything newer.

Everyone with the app sees and can change this household's board, so share it only with people who live there.

## One-time setup

**1. Alerts.** In the [Firebase console](https://console.firebase.google.com/project/trash-removal-27506/settings/general), choose **Add app → Android**, with package name `com.afsallais.choreboard`. Download `google-services.json` and upload it to `android/app` here. It holds public identifiers, not secrets. Skip Firebase's remaining steps.

**2. Signing key.** In PowerShell on your PC, run:

```
irm https://raw.githubusercontent.com/afsallais/IOS-Chore-Board/main/android/make-signing-key.ps1 | iex
```

It makes a key, copies each value for you, and tells you which [GitHub secret](https://github.com/afsallais/IOS-Chore-Board/settings/secrets/actions) to paste it into: `ANDROID_KEY` and `ANDROID_KEY_PASSWORD`. Back up the folder it creates. Never put the key in the repository or a chat.

Then run **Android build** again.
