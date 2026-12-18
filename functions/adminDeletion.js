const {onDocumentCreated} = require("firebase-functions/v2/firestore");
const {getFirestore, FieldValue} = require("firebase-admin/firestore");
const {deleteAccount} = require("./accountDeletion");

/**
 * Admin-side account deletion (2026-12-17, clearing test accounts before
 * the open beta; also the moderation tool for removing an abusive account).
 *
 * Write a doc at adminAccountDeletions/{uid} with {confirmUid: "<same uid>"}
 * from the Firebase console or an admin tool. firestore.rules has no match
 * for this collection, so no app client can create one - only admin
 * credentials can. Runs the SAME deleteAccount the in-app "Delete my
 * account" button uses, so photos, own footage, username claim, follows,
 * phone lookup, subcollections and the auth account all go exactly as if
 * the player had deleted themselves. The result is written back onto the
 * request doc.
 *
 * Refuses an admin account (isAdmin true) so the founder's account can
 * never be removed by a typo.
 */
exports.onAdminAccountDeletion = onDocumentCreated(
    {document: "adminAccountDeletions/{uid}", timeoutSeconds: 300},
    async (event) => {
      const uid = event.params.uid;
      const ref = event.data.ref;
      const req = event.data.data() ?? {};
      if (req.confirmUid !== uid) {
        await ref.set({status: "refused", reason: "confirmUid must equal the doc id"}, {merge: true});
        return;
      }
      const user = await getFirestore().collection("users").doc(uid).get();
      if (user.exists && user.data()?.isAdmin === true) {
        await ref.set({status: "refused", reason: "admin account"}, {merge: true});
        return;
      }
      try {
        const result = await deleteAccount({uid});
        await ref.set({status: "done", doneAt: FieldValue.serverTimestamp(), summary: result.summary}, {merge: true});
      } catch (e) {
        console.error(`admin deletion of ${uid} failed:`, e);
        await ref.set({status: "failed", error: String(e?.message ?? e)}, {merge: true});
      }
    });
