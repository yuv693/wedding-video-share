# Google Play Store Listing — Draft

Status: preparation draft only. Do not publish until payment, Google Drive OAuth, release signing, and real-device acceptance tests pass.

## App details

- App name: Wedding Video Share
- Android package: `com.weddingvideoshare.app`
- Current release candidate: `1.0.3+4`
- Suggested category: Video Players & Editors (confirm in Play Console)
- Short description (under 80 characters): Share wedding videos privately with family using your own Google Drive.

## Full description

Wedding Video Share helps you share wedding memories privately with family and guests.

**Your Google Drive, your storage**
- Connect the Google Account and Drive that you choose.
- Upload selected wedding videos to your own Google Drive.
- Your Google Drive storage quota is used; Wedding Video Share does not provide a separate video-storage allowance.

**Private sharing**
- Create a private guest link and six-digit PIN when sharing is available for your account.
- Send the link and PIN only to the people you want to view the video.
- You can revoke access by disabling the share link where supported.

**Your video stays under your control**
- The app does not delete the original video from your phone.
- Before sharing, you can choose whether the service may delete its Google Drive copy after the download service confirms that the full expected number of bytes was streamed.
- An interrupted or unverified transfer does not trigger automatic deletion.
- The server-side transfer check does not prove that the receiver's device saved the file.

The one-wedding sharing plan costs ₹299 per wedding. Payment is processed through Razorpay and must be confirmed by the server before private sharing is unlocked. An internet connection and a Google Account with sufficient Drive storage are required. Google Drive, Supabase, Cloudflare and payment providers process information as described in the Privacy Policy.

## Support and policy links

- Support email: ym6250067@gmail.com
- Website: https://yuv693.github.io/wedding-video-share/
- Privacy Policy: https://yuv693.github.io/wedding-video-share/privacy-policy/
- Terms: https://yuv693.github.io/wedding-video-share/terms-of-service/
- Refund Policy: https://yuv693.github.io/wedding-video-share/cancellation-refund-policy/
- Contact: https://yuv693.github.io/wedding-video-share/contact-us/

## Required store assets

- App icon: high-resolution 512 × 512 PNG, no transparency.
- Feature graphic: 1024 × 500 PNG or JPEG.
- Phone screenshots: at least two genuine screenshots from the final release candidate; show welcome, Drive connection, upload progress, and the private sharing flow only after that flow is verified.
- Do not use mock screens, personal customer videos, payment QR codes, private account details, or developer ownership certificates in public screenshots.

## Data Safety review checklist — verify before submitting

- Account identifiers and verified recovery email, if collected.
- Google Account email and Drive authorization token (refresh token encrypted server-side).
- User-selected video files and video metadata; video content is stored in the customer's own Google Drive.
- Payment/order status and payment-provider references, if payment is enabled.
- Service/security logs such as IP address, request timestamps and device/browser details processed by service providers.
- Explain that guest links are accessible to anyone who receives an active link and PIN.
- Confirm retention, deletion, encryption in transit/at rest, and data-sharing answers against the deployed backend and provider settings.

## Release blockers

1. Run end-to-end ₹299 Razorpay test-mode and live-mode payment verification from the release build; never mark an unverified checkout as paid.
2. Replace the invalid GitHub upload-keystore secret with a valid base64-encoded JKS and confirm alias/password using the build workflow.
3. Complete Google Drive OAuth production verification and test a real Drive upload.
4. Confirm the Android checkout opens Razorpay, handles cancel/failure, verifies captured payment server-side, and unlocks sharing only after server confirmation.
5. Test share-link creation, PIN validation, guest download, interrupted transfer, consent-based Drive-copy deletion, and account recovery on real devices.
6. Review Supabase security warnings and complete legal review before public release.
