# Update mirror transport experiment (not shipped)

Run `python3 scripts/tests/update-mirror/run.py` on macOS after building MacKit with the
Sparkle 2.9.6 artifact available. The harness uses a fresh random test seed explicitly
passed to Sparkle's sign_update, two independently signed one-item appcasts, and
non-executable synthetic bytes. No user keys, production endpoints, app launches,
installs, DNS configuration or changes to the scheduler. The test's loopback HTTP,
600 ms deadline, single-item XML parsing, in-memory downloads and CLI verification
are fixture-only. No HTTP or ATS exception is intended for products.

MirrorPolicy is an isolated decision prototype. A source is a distribution host,
not a Sparkle release channel. A verified, eligible GitHub release wins. A trusted
current version is not an outage; an authenticated empty feed means unpublished.
A 404 alone cannot establish whether a repository was hidden or never published.
A missing or short approved package can fall back only to the same signed full
artifact. A bad signature, a different artifact or a stale release never installs.

## Before real adoption

- Direct distribution only. Provision an independent HTTPS origin and upload immutable
  packages before feeds; independently sign each feed with its own enclosure URLs.
  Include release notes and any delta assets. Verify public anonymous downloads
  from both origins. Keep channels, app identities and platform eligibility separate.
- Use Sparkle's pinned keys, required signed feeds and pre-extraction verification,
  Developer ID and notarization. End-to-end test signatures, redirects, full and
  delta packages using a disposable signed app. No private signing key in clients.
- Keep the existing delegates and scheduler. Select the feed before the cycle;
  a failed full download triggers an abort, not a resumable mirror callback.
  Wait for a finished idle cycle before a bounded retry and preserve user consent.
  Do not retry cancellation, bad signatures or TLS failures as connectivity issues.
  Preserve manual checks, opt-outs and no new automatic installations.
- Persist trustworthy version/identity high-water marks per application/channel.
  A previously unseen newer release cannot be inferred from a valid old GitHub
  feed alone. Publish feeds atomically where possible; independently monitor drift.
  This experiment takes a known build as input and does not persist it.
- Existing GitHub-only installs need a signed bootstrap build delivered while
  the old scheme works or via a trusted manual download.

Pinned references: [delegate](https://github.com/sparkle-project/Sparkle/blob/2.9.6/Sparkle/SPUUpdaterDelegate.h),
[download driver](https://github.com/sparkle-project/Sparkle/blob/2.9.6/Sparkle/SPUCoreBasedUpdateDriver.m#L256-L278),
[feed validation](https://github.com/sparkle-project/Sparkle/blob/2.9.6/Sparkle/SUAppcastDriver.m).

## Native opt-in adapter

The MacKit built-in delegate (only when no external updater delegate is supplied)
accepts `MacKitFallbackFeedURL` in the signed host Info.plist. Both feeds must be
credential-free HTTPS on distinct DNS hosts, with a 32-byte `SUPublicEDKey`,
`SURequireSignedFeed=true`, `SUVerifyUpdateBeforeExtraction=true`, and
`SUSignedFeedFailureExpirationInterval=0` (no unsigned recovery period).
Packets on the backup appcast must be full packages served from its own HTTPS
origin. Do not change these values on an installed application; rebuild/sign
the application as usual.

The adapter retries an availability failure once using Sparkle's own cycle and
normal signature checks. A failed interactive full download may start a new
standard prompt for the identical bundle/build/length/EdDSA signature.
No auto-approval or new automatic install is introduced. A background attempt
with automatic downloads enabled is not retried; disabled automatic checks
stay disabled. Primary deltas retain Sparkle's native full-package fallback;
publish only full enclosures in the backup appcast. Unsupported/ineligible or
already-current versions keep Sparkle's native no-update behavior.
The exact HTTP classification is conservative for Sparkle 2.9.6; unrecognized
error representations fail closed. A truncated archive rejected at signature
or extraction time is deliberately not classified as safe native retry; the
transport-only experiment detects known short lengths before that stage.
