# Firebase rule for shopping, costs and away dates

These features store data in four new collections, which the Firebase project's rules have to allow.

**The easy way:** in the Trash-Removal repository, open **Actions → Allow new app features in Firebase → Run workflow**. It adds the rule below and keeps everything else.

**By hand:** in the [Firebase console](https://console.firebase.google.com/project/trash-removal-27506/firestore/rules), open **Firestore → Rules**, paste this directly below the line `match /databases/{database}/documents {`, and press **Publish**:

```
    match /{collection}/{id} {
      allow read, write: if request.auth != null
        && collection in ['shopping', 'expenses', 'absences', 'nudges'];
    }
```

This gives the same protection as a board without a household code: anyone who has the app or finds the web page could read these lists. Don't put anything private in them.
