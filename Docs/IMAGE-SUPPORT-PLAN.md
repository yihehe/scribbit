# Image support — Sol implementation handoff

Status: proposed, November 19, 2026. Design only; do not start until user approval.
Read [IMAGE-SUPPORT-DESIGN.md](IMAGE-SUPPORT-DESIGN.md) and repository `AGENTS.md`.

## Baseline and delivery

Research baseline: `033d9f4`, including disabled floating formatting toolbar.
Planning branch: `stephen.he/image-support-design`. Before implementation, inspect
the working tree and latest main, preserve this documentation, and determine
whether the toolbar change has landed. Do not blindly reset/rebase uncommitted
work. Use author-prefixed branches and repository Git hook restrictions.

Deliver one cohesive feature PR with ordered implementation phases. Each phase
must build and have targeted tests; image import remains disabled until lifecycle
integration passes. Do not ship partial image support that can insert unsavable
references. Do not include list dragging or unrelated editor refactoring.

## Phase Summary

| Phase | Deliverable | Exit gate |
| --- | --- | --- |
| 1 | Public-API schema/serialization proof | Independent image semantics and no private URL leakage |
| 2 | Native assets, authorization and bounds | Safe immutable publication and hostile-path tests |
| 3 | Secure previews and admission | Actual WebKit rendering and missing-image preservation |
| 4 | Paste/chooser import UX | Cancellation, mapped insertion, one-step Undo/Redo |
| 5 | Save/recovery/copy lifecycle | Real disk save/reopen/copy with failure preservation |
| 6 | Acceptance, documentation and review | Full regression evidence and explicit manual gaps |

## Phase 1: Prove the pinned editor integration

Inspect `WebEditor/Milkdown/editor.js`, pinned commonmark image schema,
`Sources/Scribbit/RichMarkdownEditor.swift` validators and shared parity corpus.
Prototype only through public schema/NodeView APIs. Keep upstream Markdown
parse/serialize; correct missing HTML title fallback and disable image dragging.

Test independent expectations for URL, empty/nonempty alt, title absent/present,
quotes, escapes, Unicode, images in list items and adjacent marked text.
Classify reference-style syntax as Source fallback. Verify no-change source byte
preservation. Test that preview capabilities never enter Markdown or copy HTML.
Prove external HTML-image paste is rejected without partial mutation.

**Stop for review** if pinned APIs require vendor patching, weakening parity, or
repurposing alt text. Do not “fix” unsupported images by dropping nodes/attrs.

## Phase 2: Implement native asset ownership

Add cohesive components for binary asset validation/publication, reference
policy and native authorization. Keep text-only `NoteSession` and `NoteStore`
authority intact. Integrate worker-side operations next to the existing
`SessionWorker`; bound decoding concurrency without blocking the main actor.

Touchpoints: `NoteModel.swift`, `AppDelegate.swift`, `AppSettings.swift`,
new focused core/app files, and corresponding Swift tests.

Implement explicit folder grants, bookmark lifecycle/reset, ImageIO static-image
validation, normalization, hash verification, safe staging/exclusive publication.
Validate exact public SDK semantics rather than assuming permission or filesystem
behavior from a mock.

Tests: PNG/JPEG/TIFF, alpha/orientation/color, multiple frames, bad signatures,
encoded/output/pixel bounds, traversal and encoding tricks, symlink roots/files,
nonregular files, replacement races, collision mismatch, cancellation, partial
writes and existing identical assets. No test may modify real user directories.

**Exit gate:** no caller-provided path grants arbitrary reads/writes; failed
operations leave original data intact and no new document reference.

## Phase 3: Render authorized assets

Add a dedicated capability scheme handler, minimal image NodeView and narrowly
scoped CSP change in `Sources/Scribbit/Resources/MilkdownIndex.html`.
Update source, JS document and Swift snapshot admission together. Maintain
bounded native-authorized inventory separate from browser snapshots.

Implement unavailable placeholders with alt text and permission/retry action,
bounded thumbnails/cache and lazy display. Cancel stopped tasks; rotate
capabilities on page/note generation changes. Preserve layout during loading.

Test unknown/stale capabilities, denied permission, deleted/replaced assets,
handler stop/teardown, CSP denial of network/file/data/blob requests, source/rich
toggle, unrelated text edits with unavailable images and repeated open/close.
Use actual WKWebView evidence before declaring this boundary complete.

## Phase 4: Import and edit

Add Choose Image to existing native file actions and user-triggered image File
paste. Apply size checks before encoding and independently on native receipt.
Use separate typed bridge messages with existing nonce/origin/request checks.

Implement explicit preflight/import/published/cancelled states, pending
decoration, mapped selection with content revalidation, and one final insertion
transaction. Add native alt-description editing. Untitled flow asks to save then
repeat insertion. Hold hover dismissal during native dialogs.

Tests: selected text preserved on failure; target edits/deletion during import;
selection movement; Undo before/after completion; Redo; note/mode switch; reset;
stale response; duplicate response; concurrent paste; oversize message; chooser
cancel; save/close while importing. Ensure pending work cannot deadlock Save As.
Preserve normal text/HTML clipboard behavior and toolbar/grip configuration.

## Phase 5: Integrate persistence and portable copy

Keep immutable publication before reference insertion; use existing text conflict
checks. Ensure async capture sees no unfinished import. Recover image inventory
and capabilities after WebKit termination without trusting old URLs.

Replace text-only image-bearing copy with validated asset enumeration, explicit
destination authorization, assets-first publication and new-note creation last.
Analyze current source with a bounded Markdown AST, including Source mode.
Keep relative paths unchanged, even when destination note stem differs.

Add actual-filesystem/WebKit fixtures covering:

| Scenario | Required result |
| --- | --- |
| Import, edit list, save, close, reopen | Same image attrs and surrounding text |
| Image insert then text-save conflict | Draft/asset retained; original note unchanged |
| Undo, save, reopen; Redo before teardown | Correct reference/history; asset not deleted |
| Missing existing image, ordinary text edit | Text saves; image ref remains |
| Cross-directory copy then reopen | Copy renders independently from original directory |
| Same-directory copy under new filename | Original relative root remains usable |
| Source-mode copy after reference edit | Inventory follows current source or fails safely |
| Asset failure / destination collision | No published new note falsely claiming successful copy |
| Reset, cancellation, rollback | Published note/assets never deleted |

## Phase 6: Validate and prepare review

Expand independent must-save fixtures in `Tests/Fixtures/markdown-parity.json`
and the real WebKit save/close/disk-reopen harness. Keep expected results
independent of production normalization. Preserve all existing text regressions.

Run repository commands from the implementation worktree:

```sh
Scripts/test.sh
(cd WebEditor/Milkdown && npm run build && npm test)
python3 -m unittest discover -s Tests/CI -v
/bin/bash Tests/Scripts/test-runner.sh
APP_PATH="$PWD/build/image-support/Scribbit.app" Scripts/build-app.sh
```

GUI commands require user authorization and fresh disposable project-local output:

```sh
APP_PATH="$PWD/build/image-support/Scribbit.app" Scripts/gui-smoke.sh rich "$PWD/build/image-rich-fixtures"
APP_PATH="$PWD/build/image-support/Scribbit.app" Scripts/gui-smoke.sh native "$PWD/build/image-native-fixtures"
```

Use available sandbox escalation for coordinator tests if needed; never bypass
coordination. Do not overwrite or relaunch the user's running app automatically.

Measure small screenshots, worst accepted input, many-image notes and repeated
open/close. Record import/first-preview latency, UI stalls, native plus WebKit
process memory, cache release and bridge-copy overhead with tooling/machine
context. Compare a text-only baseline. Limits are provisional until measured:
reduce transport limits or propose a different bounded transfer if memory spikes
are unacceptable; do not add a speculative streaming subsystem.

Manual acceptance: physical screenshot paste and file chooser, actual permission
grant/revocation, Escape/cancel, focus, VoiceOver image/placeholder description,
long-note scrolling and copy behavior in another app. Report skipped checks
honestly; do not use synthetic tests as OS interoperability proof.

Update `AGENTS.md`, `Docs/MILKDOWN-EDITOR.md`,
`Docs/MILKDOWN-PRODUCTIONIZATION.md`, `Docs/MILKDOWN-CONFIGURATION.md`,
`Docs/TESTING.md`, `Docs/VALIDATION.md` and user documentation to describe only
implemented behavior and evidence. Rebuild committed web assets/hash manifest.
Remove deferred-image guidance only when its safety gates are satisfied.

## Sol start prompt

After the user approves the design defaults, give Sol this instruction:

> Implement the approved image-support design and ordered plan in this repository.
> Read AGENTS.md, IMAGE-SUPPORT-DESIGN.md and IMAGE-SUPPORT-PLAN.md first.
> Preserve ordinary Markdown, exact-byte conflicts, parity gates, incognito
> behavior, public APIs, disabled toolbar and disabled dragging. Use synthetic
> project-local fixtures only. Start with the pinned-library proof and stop if
> it requires a fragile workaround. Report any deviation or unresolved product
> decision before implementing it. Do not commit, push, open a PR, modify real
> preferences/notes/login state, launch GUI tests or replace the running app
> without authorization. Provide tests run, limitations and a reviewable diff.

Model selection: user requested Sol for implementation. This document does not
claim Sol has been dispatched. Implementation, GUI acceptance and publishing
permissions are separate.
