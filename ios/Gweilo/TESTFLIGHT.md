# Gweilo TestFlight

## First upload — 2026-09-28

- App: Gweilo, App Store Connect ID `6817005290`.
- Developer team: Ivan Tomicic (Individual), `5JKSYD4AUC`.
- Bundle identifier: `com.ivantomicic.gweilo`.
- Uploaded version: `0.1.0`, build `1`.
- Xcode confirmed successful validation and upload.
- Existing simulator unit tests: 119 passed, zero failures.
- Exported IPA: 20,537,194 bytes (about 20.5 MB); this is the upload package size, not Apple's device-specific install size.
- Includes the iPhone app, Watch app, iOS widgets/Live Activities, and Watch widgets.
- TestFlight: https://appstoreconnect.apple.com/teams/ce3fa817-518f-4b3d-b809-e92349930b49/apps/6817005290/testflight

All four targets include required-reason privacy manifests for their UserDefaults usage and declare that they do not use non-exempt encryption. The release connects to the production Gweilo backend with the public Supabase anonymous client key. Signing in and submitting scores uses real club data.

Apple processing and tester assignment are separate from successful upload. No testers were invited as part of this upload. Physical-device and Watch testing were not performed during this release preparation.

## Next upload

Keep the bundle identifiers and developer team above. Increment `CURRENT_PROJECT_VERSION` in `project.yml`, regenerate with XcodeGen, and review any generated changes before archiving. Preserve intentional scheme customizations. Follow the configuration instructions in `README.md`; never embed a service-role key.

Archive the `Gweilo` scheme using Release for a generic iOS device. It embeds all companion targets. Validate the archive, then use Xcode Organizer → Distribute App → App Store Connect. Check TestFlight processing before assigning the build to testers.

Temporary artifacts from this upload:

- Archive: `/tmp/GweiloTestFlight.xcarchive`
- Export: `/tmp/GweiloTestFlightExport/Gweilo.ipa`
- Unit-test results: `/tmp/GweiloTestFlightTests.xcresult`

These temporary files may be removed by the operating system; the uploaded build is stored by Apple.
