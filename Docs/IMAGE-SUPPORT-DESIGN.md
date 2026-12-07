# Image support — proposed design

Status: draft for approval, November 19, 2026. No runtime implementation.
Implementation handoff: [IMAGE-SUPPORT-PLAN.md](IMAGE-SUPPORT-PLAN.md).
Original design record above; implementation subsequently approved. November 20
user-approved amendment: support image copy/paste within the same live note
through retained page-local Slice provenance and fresh native asset verification,
not by admitting arbitrary image HTML. GUI/manual acceptance remains separate.
December 7 user-approved amendment: drop the parent-folder grant described under
"Storage and authorization". Scribbit is not sandboxed, so the grant only added
prompts; images use the note's realpath-resolved folder directly, with the same
containment and publication rules. See IMAGE-SUPPORT-IMPLEMENTATION.md.

## Outcome and scope

Paste a screenshot or choose an image, see it in the rich editor, and save/reopen
it reliably. Notes remain ordinary Markdown, not JSON documents. Temporary
bridge encoding is not the storage format.

| Included in the first release | Deferred |
| --- | --- |
| One static PNG, JPEG or TIFF per paste/import | Animated images, SVG, PDF, HEIC |
| Native Choose Image action and image-file clipboard paste | Remote downloads, external file drops |
| Standard Markdown image references, alt and title preservation | Resize/crop UI, captions, image galleries |
| Delete, Undo/Redo, missing-image placeholder | List dragging, automatic asset cleanup |
| Portable Save a Copy for supported managed references | Arbitrary external image paths and cross-note image-rich HTML paste |

No floating formatting toolbar or block grip is reintroduced.

## Storage and authorization

Example of the proposed first import:

```text
Meeting.md
Meeting.assets/
  <sha256-of-stored-png>.png
```

Markdown stores `![description](Meeting.assets/<hash>.png)`. Preserve `src`, `alt`
and optional `title` independently. Normalize supported static raster input to
PNG using native ImageIO, with orientation applied and nonessential metadata
removed. Do not silently downsample; reject an oversized result with an
actionable explanation. Color/orientation fidelity needs fixture validation.

The first import requires explicit authorization for the note's parent folder.
A note-file bookmark does not authorize sibling storage. Keep a separate
directory bookmark, balance security-scoped access, and clear owned permission
settings on Reset without deleting note or image files.

Folder authorization is not permission for unrestricted WebKit reads. Support
only direct-child sidecar directories with the `.assets` suffix and lowercase
SHA-256 PNG filenames. Validate decoded path components once; reject absolute
paths, traversal, encoded separators, symlinks and nonregular files. Verify file
content against the filename hash. Path validation and opening must resist
replacement races, not merely use a string-prefix check followed by an open.
Use public filesystem APIs; if that cannot be done robustly, stop for review.

On first insertion derive the root from the note stem. On reopen, derive the
authorized managed references from document content, not the current note name:
renaming or copying a note must not invalidate existing relative paths.
Reconstruct the native authorized asset inventory on every note generation;
never treat JavaScript's manifest as filesystem authority. No permanent manifest
file or new note format is needed.

### Publication and failure semantics

1. Validate input and destination; normalize off the main thread.
2. Write a private staging file inside the authorized directory.
3. Publish the final immutable hash-named file with exclusive/no-clobber
   semantics. Reuse an existing file only after exact-content verification.
4. Only then insert the relative reference in one editor transaction.
5. Save Markdown through the existing coordinated conflict-checked text path.

This is **not an atomic transaction across image and note files**. A failure can
leave an unused image; it must not cause data deletion or a newly inserted
reference to an image never successfully published. Do not combine Foundation
`.atomic` and `.withoutOverwriting`; select and test a valid exclusive
publication primitive. Never overwrite a mismatching hash-named file.

Undo, image removal, failed note save, cancellation after publication, and Reset
never delete published images. Only private unpublished staging files may be
cleaned up automatically. This deliberately trades some disk space for recovery,
Redo and shared-copy safety. External deletion remains possible; show a
placeholder, not a claim of permanent availability.

## User experience

| Situation | Proposed behavior |
| --- | --- |
| Saved supported `.md` note | Paste one image or use Choose Image in existing file actions |
| Untitled note | Offer Save As first, then ask the user to repeat insertion; do not retain clipboard bytes across Save As |
| Source mode / `.txt` / unsupported Markdown | Explain that image insertion requires supported rich Markdown; no conversion |
| Folder permission cancelled | Leave document and selection untouched |
| Import succeeds | Insert at the original mapped target; one Undo removes the reference |
| Import fails | Keep text and selection; show a useful error |
| Existing managed image unavailable | Placeholder with alt text and permission/retry action; preserve the reference |
| Existing unsupported image URL/syntax | Preserve source and use Source fallback; never fetch it |

The repeat-insertion step for untitled notes is intentional MVP scope: it avoids
clipboard retention, ambiguous note adoption and nested Save As/import states.
An image description action can edit alt text using a native sheet; preserve
title even if not exposed as a separate UI control. Pickers/sheets must inhibit
hover dismissal and use the existing camera-safe parenting.

## Editor integration

Reuse pinned Milkdown commonmark image schema, commands and Markdown serializer.
Keep Crepe ImageBlock disabled: the pinned block serializer uses alt text for
aspect-ratio metadata. Use a minimal public NodeView to display authorized
previews while leaving the stored relative `src` unchanged.

Use a narrow public schema extension to disable image dragging and correct the
pinned HTML parser's missing-title fallback to alt. Do not fork or patch vendor
files. Verify the extension against the generated bundle.

Update source admission, ProseMirror admission and Swift JSON validation
together. Allow only standard image nodes with bounded string attributes;
retain exact semantic round-trip checks. Reference-style images remain Source
fallback in MVP unless independently proven safe and explicitly added to scope.
Unchanged documents retain original bytes, including BOM and formatting.

### Import state machine

```mermaid
stateDiagram-v2
    Idle --> Preflight: paste or chooser
    Preflight --> Idle: unsaved note or cancellation
    Preflight --> Importing: saved note and folder authorized
    Importing --> Published: validated immutable asset
    Importing --> Idle: failure or cancellation
    Published --> Idle: insert one transaction or ignore stale completion
```

One pending import per editor. Use request ID, page nonce and note generation.
Pending UI is a decoration, not a serialized document node. Map the insertion
range through transactions and verify the selected content is still unchanged
before replacing it. Cancel on target invalidation, Undo, mode/file change,
reset, destruction or explicit cancel. Selection movement alone must not move
the insertion target.

Save/close/copy while importing should return a visible “finish or cancel image
import” state, not hang, auto-close or lose text. Do not hold a global busy gate
across a nested Save As operation. Late completion may leave a published orphan
but must never mutate a different draft.

For paste, capture only the File supplied by the user-triggered browser paste
event. Preflight before encoding; use a separate bounded one-shot base64 bridge
request with native revalidation. No background clipboard reads. The native
chooser reads the selected file natively, avoiding this encoding overhead.
Do not send image bytes in canonical document snapshots.

### Rendering and clipboard boundary

Serve previews through a dedicated native `WKURLSchemeHandler` with opaque,
generation-bound capabilities. Requests contain no client-selected filesystem
paths. Keep the bundled-editor handler separate. Permit only the asset scheme
in CSP `img-src`; retain network/file/data/blob restrictions. Cancel stale and
stopped tasks and revoke capabilities on teardown/reset/switch.

Document and clipboard serialization must never contain capability URLs.
Ordinary text-rich clipboard behavior remains unchanged. In MVP reject external rich
HTML pastes containing images atomically with an explanation, rather than
silently stripping images or resolving relative paths against the wrong note.
Offer Choose Image or raw image paste instead. The November 20 amendment permits
same-live-note image copy/paste only: retain one bounded immutable copied Slice
in page RAM keyed by a cryptographically random nonce and current generation.
A custom MIME or HTML nonce is a lookup hint, never an image/path authority.
Ignore supplied image HTML and insert only the retained Slice, after native
confirms its references still belong to the current note and verifies their
actual hash-named PNG bytes using an existing independent folder grant.
Unknown, stale/cross-note, removed, missing or unauthorized references fail
atomically. Clear the copied Slice on load, clear and recovery; retain the
mapped target/cancel lifecycle and one-step Undo. No background/system clipboard
read is added. Copying an image-containing selection may preserve its
relative Markdown reference in HTML, but does not promise a portable image
transfer to another application. Add accessible text fallback; never export
private native URLs. Full image clipboard interoperability is follow-up scope.

## Save a Copy

Preserve Markdown bytes and relative references instead of rewriting paths.

| Destination | Behavior |
| --- | --- |
| Same parent | Reuse verified immutable assets |
| Different parent | Obtain folder grant; copy referenced verified assets into the same relative sidecar roots, then publish note last |
| Missing/unauthorized asset or unsupported reference analysis | Refuse portable copy with actionable error; never silently omit an asset |
| Existing destination note | For image-bearing copies in MVP, ask for a new filename; do not overwrite |
| Existing destination asset | Reuse exact match; fail on mismatch |

For example, `Archive.md` may still reference `Meeting.assets/<hash>.png`.
Do not rename that folder based on the copy's new filename. Copy only referenced
files, never an entire sidecar recursively. Keep the original note baseline
unchanged. Source-mode copies require a proper bounded Markdown AST analysis,
not a regex or the last rich snapshot. For image-free notes preserve existing
copy semantics. Unknown source constructs that prevent a trustworthy asset
inventory must fail safely rather than be called a portable copy.

## Resource policy — provisional, subject to measurements

| Boundary | Initial implementation target |
| --- | --- |
| Encoded input | 16 MiB per image |
| Decoded image | 16 megapixels and 8192 pixels per edge; one frame |
| Stored normalized PNG | 32 MiB per image |
| Concurrent import | One |
| New-import admission | At most 50 unique referenced assets / 256 MiB referenced stored bytes |
| Thumbnail | At most 1600 pixels on longest edge |
| Native decoded preview cache | 24 MiB LRU, costed by decoded bytes |

These are not measured process-memory bounds. Base64, ImageIO, JavaScript and
WebKit introduce extra copies and allocations. Probe dimensions/frame count
before full decode. Bound background work; load previews lazily and release
offscreen resources without scroll jumps. Measure before selecting final limits.
Do not block unrelated text saving because externally edited notes exceed the
image admission targets: retain refs, limit previews, and disable further imports.
The existing 64 MiB text cap stays separate. Orphan disk usage is not bounded by
the active-reference quota and must be documented.

## Safety and acceptance

- Supported image edits must save and reopen, not merely retain a rejected draft.
- Missing existing assets do not block unrelated text saves or remove references.
- Save conflicts retain the rich draft and published assets.
- Recovery after WebKit termination rebuilds capabilities from native-authorized
  state; temporary URLs are never document authority.
- No private APIs, swizzling, vendor patches, telemetry, real-note tests or
  automatic remote access.
- Test actual WebKit/native/disk boundaries separately from headless tests.
- Physical clipboard, VoiceOver and whole-app memory remain explicit acceptance
  checks; synthetic events do not prove them.
- Disabling the feature leaves Markdown and sidecars intact; older builds use
  their existing Source fallback for image-bearing notes.

## Approval points

Recommended defaults needing approval before Sol implementation:
local immutable sidecars with no automatic deletion; save-first/repeat insertion
for untitled notes; PNG normalization with explicit limits; no image-rich HTML
paste interoperability in the first release. No runtime change is authorized
by the presence of this draft.
