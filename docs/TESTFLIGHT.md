# Push notifications and TestFlight: one-time setup

You need the paid Apple Developer Program. Keys go straight into Firebase and GitHub; never put them in the repository or in a chat.

## 1. Apple: app ID and push key

At [developer.apple.com/account](https://developer.apple.com/account), open **Certificates, Identifiers & Profiles**.

1. **Identifiers → + → App IDs → App.** Description `Chore Board`, bundle ID (explicit) `com.afsallais.choreboard`. Tick **Push Notifications**, then register.
2. **Keys → +.** Name it `Chore Board push`, tick **Apple Push Notifications service (APNs)**, set it up for production (or both environments), and register. Download the `.p8` file, which Apple offers only once, and note the **Key ID**.
3. Note the **Team ID** under **Membership details**.

## 2. Firebase

In the [Firebase console](https://console.firebase.google.com/project/trash-removal-27506/settings/general), open **Project settings**.

1. **General → Your apps → Add app → iOS.** Bundle ID `com.afsallais.choreboard`. Download `GoogleService-Info.plist` and skip the remaining steps.
2. **Cloud Messaging → Apple app configuration → APNs authentication key → Upload.** Use the push key from step 1, its Key ID and your Team ID. If it shows a development and a production slot, fill in the production one.
3. In this repository, open the `App` folder, choose **Add file → Upload files**, and add `GoogleService-Info.plist`. It holds public identifiers, not secrets.

## 3. App Store Connect

At [appstoreconnect.apple.com](https://appstoreconnect.apple.com):

1. **Apps → + → New App.** iOS, bundle ID `com.afsallais.choreboard`, any SKU. The name must be unique in the App Store, for example `Chore Board Afsal`.
2. **Users and Access → Integrations → App Store Connect API → Team Keys → +.** Give it the **Admin** role, which Apple requires for signing on a build server. Download its `.p8` file, and note the **Key ID** and the **Issuer ID**.

## 4. GitHub secrets

In this repository, open **Settings → Secrets and variables → Actions → New repository secret** and add:

| Name | Value |
|---|---|
| `ASC_KEY_ID` | Key ID from step 3 |
| `ASC_ISSUER_ID` | Issuer ID from step 3 |
| `ASC_PRIVATE_KEY` | The whole text of the `.p8` file from step 3, not the push key |
| `APPLE_TEAM_ID` | Team ID from step 1 |

The Trash-Removal repository also needs its `FIREBASE_SERVICE_ACCOUNT_JSON` secret, which lets it send the alerts. See `FCM-DEPLOYMENT.md` there.

## 5. Send a version

**Actions → Send to TestFlight → Run workflow.** Apple takes a few minutes to process an upload. Then, in App Store Connect, open the app's **TestFlight** tab:

- **Yourself:** create an internal group and add your Apple ID. No review.
- **Friends:** create an external group, add the build and invite them by email or public link. Apple reviews the first build.

Everyone with the app sees and can change this household's board, so share it only with people who live there.

Each version works for 90 days. Run the workflow again before then.
