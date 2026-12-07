# Image support — integrated review candidate

Updated December 6, 2026. **Implementation is integrated, and an independent
review's findings are fixed (see "December 6 review" below), and the full rich
GUI suite passes on the fixed build. Manual/resource acceptance is not complete.
The earlier intermittent native failures were traced to physical input during runs.**
Images are enabled only in the explicitly marked Image Candidate.
Normal builds and ordinary Milkdown candidates remain gated off. The user
subsequently authorized launching the review candidate for manual testing; the
November 20 resumed review does not stop, replace or relaunch that process.

The approved design and ordered handoff remain in IMAGE-SUPPORT-DESIGN.md and
IMAGE-SUPPORT-PLAN.md, with the explicit November 20 same-note clipboard amendment.
Public origin/main was
fetched: the toolbar change landed as 41c64fa, with a tree identical to baseline
033d9f4. No reset/rebase, commit, push, PR, dependency or vendor change occurred.

## Candidate behavior

| Operation | Implemented behavior |
| --- | --- |
| Choose Image | ⇧⌘I, listed under settings → Keyboard Shortcuts; select one static PNG/JPEG/TIFF, normalized to immutable PNG without downsampling |
| Raw image paste | Only the File supplied by the paste event; preflight before encoding, separate bounded one-shot base64 message, native revalidation and worker-side decoding |
| Opening a note | With no resolvable folder grant: a note that already references managed images asks for its folder and does not open if declined; any other note chosen with Choose File or New File is offered the grant once per session, and declining just defers to insertion time. Granting stores a bookmark only; the .assets folder is created by the first image |
| Declined at insertion | Paste or Choose Image asks for the folder; declining rejects the insertion without changing text or selection |
| Untitled note | Clear pending File/bytes, offer Save As, then require repeating insertion; no busy gate held across nested Save As |
| Source / .txt / code-block target | Explain the rich-Markdown/context requirement; no implicit conversion or content replacement |
| Description | Native camera-parented sheet edits alt text only; title remains independent; stale selection/revision refused |
| Existing managed image | Strict relative reference and native folder authority; authorized capability preview or accessible unavailable placeholder with Authorize/Retry |
| Unsupported URL / reference-style image / opaque HTML | Source fallback, never a remote fetch; portable copy refuses untrustworthy analysis, including CSS/media resources rather than calling them image-free |
| Pending import | Decoration outside canonical document, mapped original target and content revalidation; selection movement does not retarget it |
| Cancellation / history | Explicit Cancel/Escape, Undo while pending, target change, mode/reset/teardown cancel; successful insertion is one Undo/Redo step |
| Save / close / copy while pending | Immediate visible finish-or-cancel error, not a hung continuation, auto-close or silent draft loss |
| Missing existing asset | Preserve reference and permit ordinary text saving and new imports; portable copy refuses to silently omit it |
| Cut / copy-delete-paste | Cut copies through the retained same-note Slice, then deletes; pasting it back (or after deleting a copied image) succeeds once native verifies the file under the existing grant |
| Save a Copy | Only notes containing a literal 64-hex managed hash take the portable path; all others keep the ordinary copy. Portable path analyzes CURRENT source with bounded Markdown AST, including Source mode, up to the 1 MiB rich bound; both parent grants; at most 50 verified refs / 256 MiB, assets first, new note last, no overwrite for image-bearing copies |
| Rename / copy filename | Existing relative sidecar roots are retained, not derived from the new note stem |
| Reset / Undo / removal / failed save | Forget owned permission settings or remove references only; never delete published image files |

The separate candidate uses the existing **RAM preferences and no-login** launch
path and its own bundle ID, com.stephenhe.Scribbit.candidate.images. Directory
bookmarks in this evaluation candidate are RAM-only, just like its note bookmark.
A normal future-enabled build would use the existing persistent settings store;
this candidate does not modify production settings. A grant that no longer
resolves is renewed through the placeholder Retry or the next insertion prompt,
and the newest bookmark is tried first so a renewed grant supersedes a revoked
one. Cancelling a picker keeps the draft and original selection.

## Ownership and publication flow

```mermaid
flowchart TD
    U[Paste File or Choose Image] --> P[Public plugin pending target and decoration]
    P --> B[Nonce origin request and note-generation bridge checks]
    B --> G[Explicit parent-folder grant and balanced native lease]
    G --> W[Serial asset worker validates bounds and ImageIO raster]
    W --> I[Private stage fsync and exclusive link publication]
    I --> V[Hash and directory identity verification]
    V --> C[Opaque native preview capability]
    C --> T[Mapped target revalidation and image export proof]
    T --> E[One editor transaction]
    E --> S[Existing native snapshot and coordinated text conflict checks]
```

Standard Markdown remains storage authority; there is no JSON note migration or
permanent asset manifest. Only commonmark's standard image schema is extended,
through public imageSchema.extendSchema and $view APIs. The pinned parser,
serializer and commands stay upstream-owned; no alt text is repurposed. The image typing input rule is removed
publicly so a rejected image transaction cannot swallow its closing keystroke;
chooser/paste and Source import own explicit image insertion. Crepe
ImageBlock, floating formatting toolbar and block drag/add grip stay disabled.

Source, ProseMirror and Swift admission agree on bounded src/alt/title strings,
managed paths and the shared mark allow-list (bold/italic/strike/link may span
an image). Image additions and attribute or mark changes must pass strict
serialization roundtrip BEFORE mutation, so they cannot strand an unsaveable
image draft. Ordinary typing does not serialize on every keystroke.
Existing parity checks and exact unchanged-tree/original-byte authority remain.

Folder bookmarks are independent of the selected note bookmark, kept one per
folder (renewal replaces, stale ones are dropped, at most 32), and compared by
symlink-resolved path. For import and same-note paste the page supplies the
reference set (document JSON or clipboard inventory); native bounds every entry
to the managed-reference format and verifies hash/PNG bytes in a sibling
.assets folder under an existing grant. Preview URLs contain opaque generation-bound IDs, never paths. Stored
src remains relative; clipboard and canonical snapshots never contain capability
URLs. Plain-text image copy uses alt text; cross-app image transfer is not
promised. Image context menus and drag starts are suppressed through public DOM
hooks; the public NodeView selection hooks keep selected images non-draggable
as well. Physical clipboard/context-menu delivery remains manual acceptance.
External or unrecognized rich HTML containing images is rejected atomically, including img
without src and inert nested templates.
Same-live-note image copies retain one bounded immutable ProseMirror Slice in
page RAM, keyed by a 256-bit random clipboard nonce plus current generation.
Custom MIME or HTML nonce hints select that retained Slice; pasted image HTML
and its paths are never insertion authority. Native revalidates the
managed-reference format and actual hash/PNG bytes under an already existing folder
grant before one mapped transaction. Membership in the current document is not
required, so cut-and-paste and copy-delete-paste work. Stale/cross-note,
unavailable or unauthorized copies fail atomically. Copying adjacent supported formatted text
with the images is included. Load/clear/recovery drops the retained Slice.

The dedicated WKURLSchemeHandler is separate from bundled resources. CSP permits
only scribbit-asset for images and continues denying network/file/data/blob image
sources, connections, frames and external navigation. Capabilities rotate on
page/note recovery/reset/teardown. Within one note generation they are additive:
an image deleted before another import keeps its preview, so Undo restores it
rather than a placeholder. Only non-current references are evicted, at the 50
cap. The placeholder Retry button reuses a valid grant and prompts only if none
resolves. There is no separate Authorize command: opening, insertion and Retry
prompt when needed.

Thumbnails are lazy and at most 1600 pixels per edge. An IntersectionObserver
releases offscreen image DOM/src after intrinsic geometry is known, preserving
that geometry in a presentation-only aspect-ratio box and restoring width/height
on re-entry. These dimensions are not serialized attributes. Native caches
encoded thumbnails, charged by the larger of their decoded RGBA size or encoded
bytes, within 24 MiB. Stop/revoke checks suppress late native task data. Native
cache hits reverify original file bytes; this is not a promise about WebKit's own
image cache or instant on-screen external-deletion notification. Retry/reopen
rebuilds capabilities and forces fresh native checks.

## Disk and encoding guarantees

Directory FDs are opened component-by-component with O_NOFOLLOW; root components
are decoded exactly once and validated before openat. Symlinks, separators,
traversal and nonregular files are rejected. Existing hash names are reused only
after exact-content verification, never overwritten on mismatch. Private staging
and linkat publication avoid partial final names and the invalid Foundation
atomic-plus-withoutOverwriting combination. Held/named parent and sidecar inode
identities are rechecked; final content is verified even after a successful link.

A 32-writer fixture caught a ctime-only race from removing the winning staging
hardlink. Readers now retain size/mtime/hash authority without falsely treating
link-count metadata changes as corruption. Cleanup checks staging inode identity
and removes only owned unpublished names. A hostile noncooperating process can
still change/delete a file after completion; no permanent availability or atomic
transaction across note and assets is claimed. Published orphans deliberately
survive cancellation, failed text save, Undo, reset and source copy failure.
Orphan disk usage is not bounded by the active-reference quota.

Image-bearing copies use the existing text session's encoding-marker authority
without advancing its conflict baseline. This preserves BOM and exact current
CRLF/source bytes despite Foundation stripping BOM from editable strings. Copies
do not re-encode PNG assets or rewrite relative paths. Missing/unauthorized assets
and destination-note collisions refuse the copy. Notes without a literal managed
hash (including .txt, inline HTML and remote or reference-style images) keep the
ordinary copy; a hash hidden behind HTML character references is not detected.
Copies resolve the destination folder's symlinks once, and the new note uses the
default 0666-minus-umask mode like an ordinary copy.

## Resource policy

| Boundary | Enforced candidate limit |
| --- | --- |
| Input file or decoded base64 payload | 16 MiB |
| Raster | One frame, 16 megapixels, 8192 pixels per edge |
| Normalized PNG | 32 MiB, reject rather than silently downsample |
| Pending imports | One per editor; decoding/publication on serial image actor |
| New-import references | At most 50 unique assets / 256 MiB; oversized external notes still retain refs and save text |
| Native previews | At most 50 capabilities, 1600px thumbnails, 24 MiB costed LRU |
| Portable copy | Current Markdown AST, 1 MiB source (parse cost; the 8 s bridge timeout makes larger sources unsafe) / 250000 nodes / depth below 100; at most 50 verified assets / 256 MiB |
| Text storage | Existing separate 64 MiB cap and coordinated exact-byte conflicts |

These are admission/cache limits, **not process-memory ceilings**. Base64, ImageIO,
WebKit and bridge copies add allocations. A synthetic 16MP JPEG of 15,597,596 bytes
passes input admission but is rejected when PNG output exceeds 32 MiB. One
direct normalizer component run took about 1.1–1.2 seconds on this host. This is
not app-worker queue, UI-stall, import-latency or whole-app memory proof.

## Verification and reproduction

| Check | Evidence / status |
| --- | --- |
| Bundled editor/JSDOM | 79 tests passed on November 20, including existing 285 must-save edits, mapped insertion, preflight/paste, same-note image copy, Undo/Redo, attr/title parity, stale/cancel/read-only/target changes, copy analysis and offscreen presentation-state tests |
| Swift unit/filesystem | 215 tests in 31 suites passed; latest evidence in build/image-final-review/swift-tests.log, including current-note clipboard inventory checks, actual public-SDK directory-bookmark roundtrip and deterministic I/O/race faults |
| Offline CI and shell contracts | python3 -m unittest discover -s Tests/CI -v and /bin/bash Tests/Scripts/test-runner.sh |
| Signed candidate | Scripts/build-image-candidate.sh; exact final output and build evidence recorded in the task result; never launched automatically |
| Actual WebKit image gate | All required rich markers PASS in build/image-final-review-rich/run.log, including import/history/save/close/disk-reopen/copy/conflict/recovery, same-note clipboard, strict source denial and missing-image preservation |
| Native GUI | All required native markers PASS in build/image-final-review-native/run.log; prior focus and key-route failures are recorded below, not declared fixed |

The actual-WebKit harness is part of the existing rich GUI suite. It must emit
RICH_IMAGE_IMPORT_PASS, RICH_IMAGE_HISTORY_PASS, RICH_IMAGE_DISK_PASS,
RICH_IMAGE_COPY_PASS, RICH_IMAGE_SOURCE_COPY_PASS, RICH_IMAGE_CONFLICT_PASS,
RICH_IMAGE_RECOVERY_PASS, RICH_IMAGE_CSP_PASS, RICH_IMAGE_TEXT_CLIPBOARD_PASS,
RICH_IMAGE_SAME_NOTE_CLIPBOARD_PASS, RICH_IMAGE_FILE_ACCESS_DENIED_PASS and
RICH_IMAGE_MISSING_PASS. It uses
synthetic project-local images and fixture chooser/grant callbacks; it proves
neither real picker permissions nor physical clipboard delivery. The wrapper
requires every marker and rejects logged failures even with process exit zero.

Build with a fresh project-local output that is not the user's running candidate,
then request permission before either GUI command:

```sh
APP_PATH="$PWD/build/image-review-next/Scribbit Image Candidate.app" Scripts/build-image-candidate.sh
APP_PATH="$PWD/build/image-review-next/Scribbit Image Candidate.app" Scripts/gui-smoke.sh rich "$PWD/build/image-rich-acceptance"
APP_PATH="$PWD/build/image-review-next/Scribbit Image Candidate.app" Scripts/gui-smoke.sh native "$PWD/build/image-native-acceptance"
```

Host: arm64 macOS 26.7.3, Swift 6.3.3, Node 22.19.0. All synthetic fixtures,
candidates, patches and logs remain under ignored project-local build/. Swift
NSFileCoordinator tests required approved host access, without bypassing
coordination. No Scribe/vault/memory/external activity logging was used.

## Acceptance still pending

- Manually check mixed clipboards (for example an Office-style text copy that
  also carries an image rendition): file paste takes priority over text.
- Physical screenshot paste and actual chooser; folder grant, cancel, revocation
  and renewal; Escape, focus and native camera-safe sheet placement.
- VoiceOver image/placeholder/action descriptions; long-note scrolling and
  first-load/offscreen geometry; cross-app copy behavior.
- Native plus WebKit memory, UI stalls, bridge-copy overhead, cache release and
  small/worst-accepted/many-image/repeated-open comparisons against text-only.
- Wider color/camera profiles and sustained hostile path-replacement stress.
  Deterministic partial-write/EINTR/zero-write/sync/link failures and staging,
  sidecar and parent replacement after precheck are covered with real files and
  a narrow internal syscall test seam; they are not an exhaustive filesystem or
  multi-version/file-provider fault campaign.

The implementation agent has not accessed real notes/preferences/clipboard/login.
Authorized synthetic GUI evidence is separate from physical interoperability,
memory ceilings, production rollout or publication; none of the latter is
implied by passing these suites.

## November 20 resumed review

The user clarified that the rejected same-note copy/paste contained an **image**,
not text alone. The original MVP intentionally rejected all image HTML, including
its own output. This was the root cause; the earlier text-copy-regression
interpretation was incorrect. The user authorized the narrow same-live-note
provenance/native-verification extension above. Text-only generated copy/paste
also remains covered in four image-bearing contexts. The user subsequently
reported same-note image paste working manually. Authorized actual-WebKit
synthetic clipboard checks also pass. Neither establishes broader physical
clipboard/other-app interoperability or all remaining manual/resource gates.

The existing paste handler already prioritized event-owned FileList files over
HTML. It now also accepts files exposed through public DataTransferItem.getAsFile
when FileList is empty, retaining size/type preflight and native revalidation.
Mixed image File plus image HTML is covered for both representations; multiple
or unavailable file items fail atomically. HTML-only image content still fails
without fetching any URL. This defensive raw-file hardening is independent of
the newly supported same-note retained-Slice image paste.

Prior resumed-review logs are under build/image-resume-review: javascript-tests-final.log has
75 passing tests, swift-tests-final.log has 214 tests in 31 suites passing with
authorized host coordination/bookmark access, ci-tests-final.log has 26 passing
offline tests and shell-tests-final.log has three passing runner contracts.
The initial sandboxed Swift run failed OS coordination/bookmark fixtures; the
unchanged suite passed with host access, without bypassing coordination.
That review's candidate-build.log records the separate ad-hoc-signed bundle at
build/image-review-resume-nov20/Scribbit Image Candidate.app, subsequently launched
by the parent chat with user authorization.

Latest same-note extension logs are under build/image-same-note-review:
javascript-tests.log has 79 passing bundled tests; swift-tests.log has 215 tests
in 31 suites passing with authorized host coordination/bookmark access;
ci-tests.log has 26 passing offline tests; shell-tests.log has three passing
runner contracts. candidate-build.log records a fresh strictly verified signed
build/image-same-note-review/Scribbit Image Candidate.app. This agent did not
launch it or stop/replace the running image-review-resume-nov20 bundle.
Clipboard provenance is deliberately not transferable from the old process:
copy the image again inside the new candidate before testing same-note paste.

## Authorized GUI acceptance and final review — November 20

| Run / project-local output | Result and interpretation |
| --- | --- |
| image-gui-acceptance-nov20-rich | Failed global 60-second watchdog after recovery; earlier rich/parity/image gates passed. Old CSP oracle waited for four explicit policy events |
| image-gui-acceptance-nov20-native | Failed explicit reopen focus: expected selection restored, but key false/editable false/panel responder. Cause unproven |
| image-gui-diagnose-native1 | Full native suite PASS on the unchanged same-note bundle |
| image-gui-hardening1-rich | Failed promptly with measured CSP evidence: https/data/blob emitted policy violations; file did not. Probe took about 1.07 seconds |
| image-gui-hardening2-rich | Full rich suite PASS after correcting the file-denial oracle |
| image-gui-hardening2-native | Failed existing posted Shift-Tab fixture: selection 113 versus expected 110. Cause unproven; not dismissed as unrelated |
| image-final-review-native | Full native suite PASS, including selection/focus, viewport, native input/history and lifecycle |
| image-final-review-rich | Full rich suite PASS, including every image marker and the 12 shared parity cases through native disk reopen |

WebKit rejected the known-valid local PNG without a file CSP event. The harness
now requires exact img-src scribbit-asset:, actual policy-violation events for
https/data/blob, and error plus zero decoded dimensions for all four disallowed
schemes, including the valid local PNG. File denial is reported separately; it
is not mislabeled an observed CSP violation. Browser-timer polling was replaced
with native-bounded event collection, and harness JavaScript responses now have
an eight-second diagnostic deadline. The global 60-second watchdog and production
CSP were not relaxed.

Native production input/focus behavior was not changed. Only fixture failure
diagnostics were expanded. A failed posted Shift-Tab still fails even if a
subsequent direct public command succeeds; no assertion is weakened. Two passing
runs do not explain or erase the two earlier native failures.

Final signed bundle: build/image-final-review/Scribbit Image Candidate.app.
Executable SHA-256:
e8a691ad03651e5006cdd1647a14ffdc76b548b36252c48184608d2b20e51f9c.
Bundle ID: com.stephenhe.Scribbit.candidate.images. Strict signature verification
passes. Both final GUI logs above came from this exact bundle. Final Swift/offline
logs and signing output are in build/image-final-review/. The existing manually
running same-note candidate was not stopped, replaced or relaunched by this agent.
Normal-build image admission remains disabled; no commit, push or publication.

## December 6 review

Native GUI flakiness: 10 alternating runs each of this candidate and a main
baseline with the Mac left idle all passed (build/image-dec06/loop-summary.txt).
An earlier round with the Mac in use failed 2 of 8 image runs, with the same
signatures as the November 20 failures: extra characters, a moved caret or a
lost key window. Failures now log the frontmost application.

An independent review (no data-loss or security defect found) led to these fixes:

| Finding | Fix |
| --- | --- |
| Bold or link across an image left an unsaveable draft and stopped checkpoints (Swift rejected marked images) | Swift accepts the shared mark allow-list on images; the editor's pre-mutation roundtrip also runs when image marks change |
| Cut removed an image that paste then refused; copy-delete-paste was refused | Cut goes through the retained Slice; the current-membership requirement is dropped in JS and native; previews cover pasted references |
| Save a Copy refused image-free notes containing ! or < (including .txt), and timed out on large notes | Portable path only with a literal managed hash; 1 MiB bound with an explicit refusal |
| Undo after delete-then-import showed "Image unavailable" | Preview capabilities are additive per generation |
| Retry always reopened the folder picker and appended a bookmark | Retry reuses a valid grant; bookmarks dedupe per folder |
| One missing image blocked every new import with a quota message | Missing files no longer block import; only the budgets do. Copy and same-note paste still require every file |
| Symlinked note or copy destinations (such as /tmp) failed after authorization | Folder comparisons and the copy destination use resolved paths |
| Copied notes were created 0600 | Default mode, as an ordinary copy |

Not changed: linkat publication still has no fallback, so filesystems without
hard links (exFAT, some network volumes) cannot import or copy. Per-import
re-verification of all referenced assets, the extra analysis parse on open and
the possibly unreachable published-phase path remain simplification candidates.

Evidence after the fixes: 81 bundled editor tests, 217 Swift tests in 31 suites,
the offline CI tests and the shell-runner contracts pass. The full rich GUI
suite, including every RICH_IMAGE marker, passes on the fixed build
(build/image-dec06-fixes-rich/run.log). The native suite was not rerun: the only
native-path change is a failure diagnostic.
