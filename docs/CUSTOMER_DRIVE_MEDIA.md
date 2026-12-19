# Customer-owned Google Drive media

Wedding module media uploads must go to the signed-in customer's connected Google Drive.

## Migrated modules

- AI Couple Swap uploads the template video and both consented face photos through the resumable `wedding-editor-media` API. The provider receives temporary copies for processing; the completed MP4 is uploaded back to the customer's Drive. Supabase stores only the job state and Drive file IDs.
- Invitation photos and recorded invitation voiceovers use the same resumable Drive upload path. The public invitation function streams a photo or voiceover only when the file ID is referenced by that published invitation and belongs to its owner.
- The app's editor-media asset table stores file metadata and Drive IDs, not media bytes.

## Legacy compatibility

Existing invitation records that contain legacy `photo_url` or `voiceover_path` values remain readable where supported. New uploads no longer write to the old Supabase Storage buckets. The old bucket-creation migrations are retained as no-op migrations for fresh installs; no existing customer objects are deleted.

## Required configuration

The existing Google Drive OAuth integration must be configured with `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `GOOGLE_TOKEN_ENCRYPTION_KEY`, and the customer's encrypted Drive refresh token. AI Couple Swap additionally requires `VIDMAGE_API_KEY`.

## Verification checklist

1. Connect a test Google account and confirm its Drive quota is visible.
2. Upload an invitation photo and voiceover; verify both files appear in that account's Wedding Video Share Drive folder.
3. Publish an invitation and load its photo and voiceover URLs in a signed-out browser.
4. Upload a consented test video and two face photos; verify inputs and final MP4 appear in the same customer's Drive.
5. Confirm a different customer cannot reference or download those Drive file IDs.
6. Confirm no new media objects are created in Supabase Storage.
