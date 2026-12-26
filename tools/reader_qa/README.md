# Miauboxd Reader QA — isolated, not an official release

The dedicated workflow checks out the exact requested SHA, stages a fresh
Flutter project outside the repository, and only uploads an Actions artifact
after verification. Application ID `com.clara.miauboxd.readerqa`, label
`Miauboxd Reader QA`: separate Android sandbox and explicit disposable debug signing. Release AOT
is used only for the standalone QA artifact; no production release script,
production signing, version feed, credentials, Firebase, notification services,
OAuth integration, real account, library or backup is included.

## Implementation boundary

`stage.py` pins the Git blob SHA of each reviewed source/asset from integration
2e7492c2e623aca208ea53eb30d89fae9e526fe3. It copies the actual parser, native
pagination, viewport, snapshot, WebView host and browser assets. For the large
reader source it prepends a limited set of imports to the **unchanged exact
source body** from `enum _KoSyncReaderAction { lookup, send }` to EOF. This
avoids including the unrelated production shelf, local store and cloud
orchestration. It prints a SHA-256 of that source body. QA-only in-memory
revision notifiers preserve reader invalidation interface; KOSync data types
are only declarations for null callbacks, no auth or transport. The volume
widget uses the same original body and a local revision-only import; hardware
volume control is not part of this test. Two native Kotlin reader classes
retain logic exactly with only QA package namespace changed. No production
reader file is rewritten by staging.

The Android launcher opens only a one-shot ACTION_OPEN_DOCUMENT EPUB picker,
no persistent grants. EXTRA_LOCAL_ONLY is a provider hint, not proof of its
origin. The tester must download the EPUB before testing and enable airplane
mode with Wi-Fi off; select the file already on the phone, not a cloud file.
The QA app has no Internet permission but cannot control a separate document
provider's capabilities. A misbehaving provider may delay the stream; the app
does not impose a remote-provider timeout. Actual stream read is bounded at 32 MiB, with
production EPUB validation afterward. The file stays in memory while selected;
'Esquecer EPUB' drops application references, and clearing/uninstalling the QA
app cannot touch official app data. No temporary EPUB file, queue, upload,
account or real library exists. Android may keep its system document-provider
history; the QA does not request or retain a persistent URI grant. Preferences
for reader appearance are private to this package.

## Physical test

1. Install verified QA APK alongside official Miauboxd. Download the EPUB
   before testing. Enable airplane mode and verify Wi-Fi is off. Open the QA
   app and choose the downloaded EPUB stored on the phone.
2. **Paginação nativa**: turn pages, swipe vertically (supported measured
   sheets should not scroll), increase font and margins via A, rotate, inspect
   top/bottom lines; unsupported layouts identify their readable fallback.
   QA shows the first rejection code for that mounted section, line count L,
   missing-anchor count A and supported viewport height V (dp). This diagnostic
   has no book text, title, source offset, filename or account record; it does
   not alter the geometry decision and is not exposed by the default reader.
3. Back and choose **Fontes originais Android**: verify title and body,
   appearance half-sheet and actual renderer confirmation; fallback is not
   proof of original-font rendering. This route intentionally does not activate
   the measured native paginator.
4. Both routes start independently; no KOSync, exact persisted anchors,
   continuous-flow redesign, or combined renderer/paginator is claimed.

## Safety gates

The job uses read-only repository access, no repository secrets or credential
persistence, a newly generated ephemeral QA debug certificate explicitly bound to the
  generated Gradle debug signing config and a separate application ID. The key
  stays outside the stage/artifact and is never uploaded. Each QA build has a new signing key, so
  replacing a previously installed QA build may require uninstalling only the
  QA app; the official Miauboxd remains unaffected. It
builds a release/AOT APK to avoid debug-only network permission. Verification
checks the actual merged APK manifest, resolves the manifest's backup reference against
AAPT2's actual resource table (exact package/name/ID and sole default XML,
no alternate qualifier or alias), decodes only that packaged entry even if
AAPT2 shortened its physical filename, and verifies all-domain exclusion rules and rejects permissions other than the app's
private signature-only internal receiver permission, rejects exported components
other than the launcher, deep links and backup, checks the exact single signer DER bytes returned by the same installed SDK's
ApkVerifier API against the newly generated QA public certificate (not HOME's
default debug keystore), rejects rotation/lineage/stamp, and retains CLI
cryptographic verification. A real SDK synthetic signed-APK probe runs first,
proving positive and wrong-certificate rejection before compiling Flutter, scans packaged bytes for production config/credential
markers and exact renderer assets, and verifies the source SHA embedded in
the application. The artifact is available only after all checks pass; separate
from official releases and feed, never upload to store. The scanner is defense
in depth; the primary isolation is the source allowlist with no production
integration modules or secrets, and the actual manifest.

Run the policy fixtures with
`python3 -m unittest discover -s tools/reader_qa -p 'test_*.py'`.
The build and physical proof require the specified Flutter/Android environment.
