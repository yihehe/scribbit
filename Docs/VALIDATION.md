# Validation record

## Reopen when returning during a close — December 10, 2026

Moving back under the notch right after a hover dismissal did nothing until the
pointer left and came back. Closing takes a moment (save, then the collapse), and
pointer movement was ignored during it. When the close finished with the pointer
under the notch, close-until-exit suppression applied as if it were an explicit
close made there. Now suppression applies only when the close began with the
pointer over a notch. Otherwise a notch reached during the close is a fresh
entry: the note reopens when the collapse ends, and time spent there counts
toward the hover delay. Escape or Cmd-W over the notch still needs leave and
reenter. The collapse is not reversed mid-animation.

| Check | Evidence |
| --- | --- |
| Swift/native/filesystem | 243 tests in 35 suites pass |
| Offline CI / shell | 26 Python tests and three shell runner contracts pass; `git diff --check` clean |
| Signed build | `Scripts/build-app.sh` produced build/Scribbit.app |
| Native GUI | Full native suite PASS (17 markers), before and after rebasing onto #30. `HOVER_RETENTION` now dismisses by moving away, returns under the notch while closing and requires a hover reopen, then checks an explicit close over the notch still stays closed |
| Actual WebKit, real controller | Before rebase: full rich suite PASS (25 markers) on rerun, after one failure at the known "First open did not focus the new web editor when its animation began" flake. After rebasing onto #30: three runs failed at that same launch-time check, which runs before any close and before this change can act. A control run of the #30 build, which passed earlier the same night, failed identically, so the desktop was not letting the freshly launched app become key. Every other rich check up to that point passed |
| Manual | The user tried it in the candidate build and found it more responsive |

Logs: build/smoke-native/, build/smoke-rich/ and build/smoke-rich-run1/ (failed
runs after rebase). No real notes, preferences or clipboard were read.

## Resting wing after display changes — December 10, 2026

After a second monitor was plugged in, the frog wing could stay stuck in the
middle of the built-in display. Since the persistent wing (#28), a display change
only moved a wing when its computed layout had changed. macOS can move the wing
window itself while displays reconfigure, and if that display's layout was
unchanged the wing was never put back. Now refreshing the wings also compares
each window's actual frame, and each wing returns to its notch whenever its
window is moved or changes screen.

| Check | Evidence |
| --- | --- |
| Swift/native/filesystem | 243 tests in 35 suites pass |
| Offline CI / shell | 26 Python tests and three shell runner contracts pass; `git diff --check` clean |
| Signed build | `Scripts/build-app.sh` produced build/Scribbit.app |
| Native GUI | Full native suite PASS (17 markers). The shell lifecycle check now moves a wing away and requires it to return, then stay in place and visible after a display change |
| Actual WebKit, real controller | Full rich suite PASS (25 markers) |
| Manual | The user reported the stuck wing with a screenshot and tried the fix in the candidate build. Physical plug and unplug cannot be automated here |

Logs: build/smoke-native/ and build/smoke-rich/. No real notes, preferences or
clipboard were read.

## Distance-scaled hover dismissal — December 10, 2026

A hover-opened note no longer closes on a fixed 180 ms timer once the pointer
leaves the grace area. Past a safe margin, a dismiss meter fills at a rate that
grows with distance from the note: 0.9 s just past the margin, 0.4 s halfway to
the full-speed point and 0.12 s from it on, linear in between. Time already
spent far away still counts after coming back closer. Re-entering the grace area
empties the meter, and typing in the note holds it for 1 s. The meter is event
driven: each pointer event integrates the time since the previous one and
reschedules a single deadline, with no polling. Pin, drag, settings, dialogs,
menus, busy and closing states reset it. Clicking outside and Escape are
unchanged.

**Close when pointer leaves** in the settings popup is one 0–400 pt track with
two handles, in 8 pt steps: the safe margin (default 48 pt at the sides, half
below, as before) and the full-speed point (default 352 pt). Dragging the margin
to the far end means click outside only. Dragging full speed onto the margin
closes at full speed as soon as the pointer is past it. Reset restores the
defaults.

| Check | Evidence |
| --- | --- |
| Swift/native/filesystem | 243 tests in 35 suites pass. New `HoverDismissalTests` cover zone snapping and track ends, the curve and its scaling with the ramp, staying put, time carried over from far away, fling versus drift, typing hold, click outside only, and the half-depth margin below the note. `HoverSettingsTests` checks the stored zone is normalized and reset |
| Offline CI / shell | Python CI tests and three shell runner contracts pass; `git diff --check` clean |
| Signed build | `Scripts/build-app.sh` produced build/Scribbit.app |
| Native GUI | Full native suite PASS (17 markers). `HOVER_RETENTION` now also checks that a point just outside does not close within 400 ms, that returning empties the meter, and that a margin at the far end never closes on exit. An earlier run that the user interrupted failed once at "New file inherited another file's position"; the rerun passed unchanged |
| Actual WebKit, real controller | Full rich suite PASS (25 markers) |
| Manual | The user tried the meter and the two-handle track in the candidate build |

Logs: build/smoke-native/ and build/smoke-rich/. No real notes, preferences or
clipboard were read.

## Persistent resting wing — December 7, 2026

The resting frog wing no longer pops in and out around the open and collapse
animations. Previously it was handed off "break before make". Opening ordered
every wing window out before the note panel was shown. Collapse ordered the
panel out, then released the document, and only then built brand-new wing
windows. For a few frames nothing was drawn beside the notch, and then the frog
snapped in. Display changes also rebuilt every wing. Now there is one wing
window per display, created once and updated in place. The wing on the note's
display stays under the panel, whose opaque silhouette starts from and collapses
back to the same contour. The frog is hidden while covered and fades back in
after collapse: 120 ms at 1×, scaled by Animation speed, fixed under Reduce
Motion. Wings on other displays fade out while the note is open. Wing windows
also disable automatic window animation and deactivation hiding, and use the
presenter's window level. `NotchPresenter`, `NotchContour` and `NotchMotion` are
unchanged.

The cause was found by two independent read-only reviews (Fable 5.2 and GPT-6.2
Astra), which agreed on it. Both prototypes were then compared on the user's
display. Both removed the pop, so the one that leaves the presenter untouched
was chosen.

| Check | Evidence |
| --- | --- |
| Swift/native/filesystem | 233 tests in 34 suites pass. New `RestingWingTests`: the note's wing is never hidden and opening does not blank the frog early. Every opening and collapse keyframe, on three displays and three note heights, keeps the top edge fixed and covers the wing and frog. The frog fade follows Animation speed and stays fixed under Reduce Motion |
| Offline CI / shell | 26 Python tests and three shell runner contracts pass; `git diff --check` clean |
| Signed build | `Scripts/build-app.sh` produced build/Scribbit.app |
| Native GUI | Full native suite PASS (17 markers). The lifecycle check now asserts the same wing windows persist and stay visible while opening, and that the frog returns after collapse |
| Actual WebKit, real controller | Full rich suite PASS (25 markers) twice. An earlier run failed once at "First open did not focus the new web editor when its animation began": the responder was the web view, but the panel was not yet key, seconds after another app had quit. The two reruns passed unchanged |
| Manual | The user compared both prototypes on a physical notch at normal and slow speeds; the pop-in was gone in both |

Logs: build/smoke-native/, build/smoke-rich/, build/smoke-rich-run1/ (the
failed run) and build/smoke-rich-run2/. No real notes, preferences or clipboard
were read.

### Not established

The reported gap between the wing and the top of the screen during animations
has no code-level cause. Keyframe, frame, window-level, shadow and menu-bar
layering checks all put both surfaces at the screen top. It was not separately
confirmed gone; a high-frame-rate recording would settle it. Hiding the wing
from screen recording was researched and not implemented: Apple documents
`NSWindow.SharingType.none` as not for capture exclusion, and no public API
detects an active share.

## Image folder grant removed — December 7, 2026

Scribbit no longer asks the user to authorize a note's folder before storing or
showing images. Scribbit is not sandboxed, so the grant was a prompt the app
imposed on itself, not one macOS required. Images are stored in the note's
own `<stem>.assets` folder. The folder path is resolved with `realpath`, so
notes in symlinked folders such as /tmp still work. The missing-image control
now reads Retry image and never prompts. Settings shows which folder images are
saved in. The stored `imageFolderBookmarks` value is retired and is cleared by
Reset. The protections did not change: a no-follow folder walker, hash-verified
reads, exclusive publication and capability-scoped previews.

| Check | Evidence |
| --- | --- |
| Swift/native/filesystem | 230 tests in 33 suites pass. The grant tests were removed along with `ImageFolderAuthorization.swift`. New `resolvedFolderLetsSymlinkedNoteFoldersStoreImages` covers notes in symlinked folders. Preview handler tests use the folder capability |
| Web editor | Bundle rebuilt; 89 JS tests pass. The only bundle change is the Retry image control |
| Offline CI / shell | 26 Python tests and three shell runner contracts pass; `git diff --check` clean |
| Signed build | `Scripts/build-app.sh` produced build/Scribbit.app |
| Native GUI | Full native suite PASS (17 markers) |
| Actual WebKit, real controller | Full rich suite PASS (25 markers), including import, disk, copy, conflict, CSP, missing, recovery, history, same-note and text clipboard, source copy and denied file access image checks, all without a grant |

Logs: build/smoke-native/ and build/smoke-rich/. No real notes, preferences or
clipboard were read.

### Not established

Whether macOS shows its own privacy prompt the first time an image is stored
in a protected location such as Documents, Desktop or iCloud Drive was not
tested.

## Settings popover cleanup — December 7, 2026

The settings popover drops Done, Save Now, Save a Copy, the image buttons and
Authorize Image Folder, and adopts a single-pane layout: Launch at Login, Note
height, Hover to open, Animation speed, Note file actions, an in-place Keyboard
Shortcuts page built from the hidden `NSApp.mainMenu`, About and Quit. It opens
below its anchor. Choose Image and Image Description move to ⇧⌘I and ⌥⌘I. Menu
items without a key equivalent were removed. The information section slides from
behind the footer in both directions. A new persisted Note height setting sizes
the open surface live.

| Check | Evidence |
| --- | --- |
| Swift/native/filesystem | 232 tests in 34 suites pass: shortcut sections, merged actions, glyphs and hidden/unreachable items (`ShortcutListTests`); NoteHeight normalization and screen-capped geometry (`NoteHeightTests`); stored, independent and reset note height (`HoverSettingsTests`) |
| Offline CI / shell | 26 Python tests and three shell runner contracts pass; script syntax, Info.plist lint and `git diff --check` clean |
| Signed build | `Scripts/build-app.sh` produced build/Scribbit.app with a strict signature |
| Native GUI | Full native suite PASS (17 markers). SETTINGS_POPUP_SMOKE_PASS now also checks that the popover opens below its gear anchor and that Note height resizes the open panel live under the popover, keeping its top edge, then restores the exact frame |
| Actual WebKit, real controller | Full rich suite PASS (25 markers), including image CSP/missing-asset and reopen checks |

One native run failed at the new check because the test edit dropped the
popover close before waiting for dismissal; restoring that line fixed it. Smoke
waits now report their caller's line on timeout. Logs: build/smoke-native/ and
build/smoke-rich/. No real notes, preferences or clipboard were read.

### Not established

The section slide, popover resizing between pages and live height dragging were
reviewed manually in the Image Candidate only; there is no frame-level animation
assertion for them. ⇧⌘I and ⌥⌘I routing through WebKit was not exercised by the
GUI suites.

## Seamless reopen — December 6, 2026

Close and reopen now restore scroll offset and caret/selection while the panel
is hidden and focus the editor before the opening animation, in Source and rich
modes, for menu and hover opens. See MILKDOWN-EDITOR.md "Reopening in place" and
NATIVE-EDITOR.md "Restoring editing position".

| Check | Evidence |
| --- | --- |
| Bundled JS/JSDOM | 87 tests pass (81 before, 6 added): selection JSON for range/caret/node with direction, restoration inside load before the loaded message with frame callbacks disabled, node selection round trip, clamped/dropped invalid positions that never reject a document, top-of-document default, image geometry surviving document replacement |
| Swift/native/filesystem | 223 tests in 32 suites pass (217 in 31 before): model ownership and invalidation of both viewports and the rich position, untitled/save-as/discard/reset, mode-switch capture under the busy gate, bounded position parsing and payload round trip |
| Offline CI / shell | 26 Python tests and three shell runner contracts pass; the wrapper now requires RICH_REOPEN_SMOKE_PASS and EDITOR_REOPEN_SMOKE_PASS |
| Actual WebKit, real controller | Full rich suite PASS on the Image Candidate and the normal bundle, including new RICH_REOPEN_SMOKE_PASS; Image Candidate repeated three times, all PASS |
| Native GUI | Full native suite PASS on both bundles, including new EDITOR_REOPEN_SMOKE_PASS; Image Candidate repeated three times, all PASS |

Bundles: build/reopen-final/Scribbit Image Candidate.app and
build/reopen-final/Scribbit.app, strict signatures verified, not launched outside
the harness. Logs: build/reopen-final/smoke-*/run.log and
build/reopen/swift-test.log. The running manual-review candidate was not
stopped, replaced or relaunched. No real notes, preferences or clipboard were
read. No GUI rerun was needed for an input-interference failure.

### The new checks fail against the previous implementation

The two new GUI checks were written first and run against a build of the
unchanged production code (build/baseline/).

| Suite | Observation against the previous implementation |
| --- | --- |
| native | EDITOR_REOPEN: during the hover-open animation the panel was key but its first responder was the panel itself, not the editor. Focus arrived only after the animation |
| rich | RICH_REOPEN: during the explicit-open animation the page reported scroll offset 0, an empty DOM selection and no focus; the web view was not first responder |

### Follow-up: caret lost after reveal in notes with lists

Manual review of build/reopen-final found that a reopened rich note kept its
scroll offset but showed no caret, and the first physical key scrolled it to the
top. The first GUI fixtures were paragraphs only and sampled no later than the
end of the animation, so they could not see it.

| Step | Evidence |
| --- | --- |
| Reproduced | A structured fixture (200 list items, code block, tasks) added to RICH_REOPEN failed on the unfixed code (build/reopen-fix/exp1/run.log): selection correct while expanding, then anchor and head at the first node of the document once visible, scroll offset unchanged |
| Cause | Crepe list items capture `view.state.selection` at mount and re-dispatch it from one frame callback. The page was hidden, so that ran on the first visible frame with the selection captured before restoration: the document start |
| Fix | `load` composes document, settled typing paragraph and selection on the `EditorState` before `updateState`, so list items mount under the final selection. One guarded frame callback restores non-text selections that Crepe's anchor/head replay flattens. No timer, polling, scroll lock or vendor patch |
| JSDOM | 89 tests pass (2 added): frame callbacks are held as in a hidden page, every request made while the document mounts sees the restored selection, and running the held frames changes nothing for a caret, a backwards range, the trailing typing paragraph and a whole-document selection; an edit made before the frames is not overwritten by the guard. Both fail with the selection dispatched after the document |
| Actual WebKit | RICH_REOPEN now reopens the structured note by hover and by menu, waits for the reveal and two rendered frames, then requires focus, matching DOM selection, on-screen caret, first responder, and a window-routed key inserting in place with unchanged scroll. Image Candidate: PASS twice (rich-candidate-2, rich-candidate-3); normal bundle: PASS (rich-app-1). rich-candidate-1 failed at the very first open with the panel not key, before any reopen step, and passed unchanged on both reruns: input-focus interference |
| Native | EDITOR_REOPEN made equally strict (key panel, editable, insertion point inside the visible rectangle after reveal, window-routed key after the menu reopen inserting in place without scrolling). No native production change was needed. Image Candidate PASS twice, normal bundle PASS |
| Other suites | Swift 223 tests in 32 suites, Python 26, shell 3 contracts: all pass |

Bundles: build/reopen-fix/Scribbit Image Candidate.app and
build/reopen-fix/Scribbit.app; logs in build/reopen-fix/. build/reopen-final and
the running candidate were not touched.

### Not established

- What is on screen. The checks read editor state through public APIs while the
  presenter is expanding; they do not capture displayed pixels, so the absence
  of a WebKit repaint flash under the 35% content-opacity hold is by design and
  inspection, not measurement.
- Physical keyboard, IME, hover on a physical notch, and multi-display reopen.
  Keys are app-local synthetic events. The follow-up fix has not been confirmed
  on the real device with the real note.
- A caret inside a code block (CodeMirror owns that selection) or a table cell
  across reopen in the real shell. Source reading found no other Crepe view that
  writes the selection at mount, but no GUI fixture places the caret there.
- An image above the reading position reopened in the real shell. The reserved
  image box is checked in real WebKit and the cache logic in JSDOM, but no GUI
  fixture combines an image-bearing note with a deep scroll offset. The size
  cache is lost if the web page is reloaded.
- Source to Rich and Rich to Source do not map a caret between the two
  representations; each editor returns to its own last place for unchanged bytes.

## Resumed image review — November 20, 2026

| Check | Evidence |
| --- | --- |
| Bundled JS/JSDOM | 79 tests pass; generated-copy same-note images preserve src/alt/title, formatted adjacent text and one-step Undo/save parity; forged/stale/cross-note/missing/cancelled rejection plus text-only and raw-file routing regressions |
| Swift/native/filesystem | 215 tests in 31 suites pass with authorized host coordination/bookmark access; current-note copied-reference inventory validation added |
| Offline CI / shell | 26 Python tests and three shell runner contracts pass |
| Actual WebKit / native disk / clipboard | Full rich suite PASS on final review bundle, including 12 shared parity cases and every image gate |
| Native GUI | Full native suite PASS on the same final bundle; two earlier intermittent failures remain recorded, root cause unproven |
| User clarification / cause | Rejected selection contained an image, not text alone; old MVP rejected its own image HTML. Retained-Slice/native-verification path implemented, user reports same-note paste works manually |

Final bundle: build/image-final-review/Scribbit Image Candidate.app, bundle ID
com.stephenhe.Scribbit.candidate.images, strict signature verified. Executable
SHA-256: e8a691ad03651e5006cdd1647a14ffdc76b548b36252c48184608d2b20e51f9c.
Exact-bundle GUI logs: build/image-final-review-rich/run.log and
build/image-final-review-native/run.log. Final unit/offline/build logs:
build/image-final-review/. Bundled 79-test evidence: build/image-same-note-review/.
Existing running manual-review candidate was
not stopped, replaced or relaunched. No real notes/preferences/clipboard were
read by this review. GUI suites ran only after explicit user authorization.
Broader physical clipboard/picker/permissions, VoiceOver and whole-app/WebKit
resource acceptance remain incomplete; normal-build images remain gated off.

### Failed runs preserved and oracle correction

| Output directory under build/ | Observation |
| --- | --- |
| image-gui-acceptance-nov20-rich | Global 60-second timeout after recovery; old CSP probe waited for a fourth violation event that WebKit did not emit for file |
| image-gui-acceptance-nov20-native | Explicit reopen selection correct but key/editable false and panel responder; cause unproven |
| image-gui-diagnose-native1 | Unchanged-candidate full native PASS |
| image-gui-hardening1-rich | Strict native-bounded probe failed promptly: CSP events observed for blob/data/https only, about 1.07 seconds |
| image-gui-hardening2-rich | Full rich PASS with separate actual file-access denial evidence |
| image-gui-hardening2-native | Existing posted Shift-Tab fixture failed, selection 113 versus expected 110; cause unproven |
| image-final-review-native and image-final-review-rich | Both full suites PASS on the exact final bundle; no production native focus/input changes or relaxed assertions |

Production CSP is unchanged. The corrected oracle requires the exact restrictive
img-src policy, explicit https/data/blob violations, and load error plus zero
decoded dimensions for all four sources including a known-valid fixture file.
File access denial is not falsely described as an observed file CSP event.
Native-bounded event collection replaces 100 potentially throttled browser
timers; an eight-second per-JavaScript harness deadline improves diagnostics,
without extending the global 60-second watchdog. See the implementation record
for full chronology and remaining acceptance.

## Integrated image candidate — November 19, 2026

Implementation now includes candidate-only admission, native chooser/paste and
folder renewal, mapped import/cancellation/history, alt description, secure lazy
previews, current-source portable copy and recovery. Normal builds remain gated
off; only an explicitly double-marked RAM/no-login Image Candidate enables it.

| Evidence | Scope |
| --- | --- |
| Bundled JS/JSDOM | 72 tests passed, including existing 285 must-save text edits and image lifecycle, source-copy, snapshot/clipboard, attr/saveability and offscreen presentation guards |
| Swift/native/filesystem | 214 tests in 31 suites passed; no GUI launched; synthetic real-file copy and raw BOM/CRLF preservation included |
| Resource fixture | 15,597,596-byte / 16MP JPEG passes input cap, rejects PNG expansion beyond 32 MiB without downsampling; approximately 1.1–1.2 seconds direct normalizer component time, not UI/WebKit performance |
| Actual WebKit image gate | Implemented and compiled, NOT RUN; all new RICH_IMAGE_* markers required by wrapper |
| Manual/resource acceptance | Physical paste/chooser/grants/revocation, VoiceOver, focus/scroll and native-plus-WebKit process measurements remain pending |

See [IMAGE-SUPPORT-IMPLEMENTATION.md](IMAGE-SUPPORT-IMPLEMENTATION.md) for exact
boundaries and reproduction. No production image rollout, real user data,
preferences, clipboard, login registration, app replacement, commit or push.
The earlier foundation checkpoint below is historical, not the current scope.

## Image foundation checkpoint — November 19, 2026

**Not enabled or complete.** Public image schema/clipboard proof, native bounded
normalization/immutable publication, directory-grant primitives and the opaque
preview-handler foundation are implemented. Full evidence, commands and explicit
remaining phases are in [IMAGE-SUPPORT-IMPLEMENTATION.md](IMAGE-SUPPORT-IMPLEMENTATION.md).
The bundled JS suite passes 52 tests; host Swift suite passes 192 tests in 30
suites; offline helpers pass 26 tests. Source/ProseMirror/native image admission
still reject images, CSP still denies them, and no import UI is exposed.
Actual WebKit/native/disk image acceptance, chooser/paste/history/portable-copy
integration and whole-app measurements are NOT claimed. No GUI launch performed.

## Disable selection formatting toolbar — November 19, 2026

The floating bold/italic selection popup is disabled through the built-in
Crepe.Feature.Toolbar flag. The plugin is excluded, not hidden through CSS.
Link tooltips, table UI and slash commands retain their existing configuration.

| Check | Result / scope |
| --- | --- |
| Editor JavaScript | 47 tests passed, including selecting text, executing actual bold/emphasis commands, verifying marks/saveable snapshot and absence of the toolbar DOM widget |
| Existing parity coverage | 285 must-save fixture edits remain passing within the editor suite |
| Native/core/resources | 166 tests in 27 suites passed with host file coordination |
| Offline helpers | 26 tests passed |
| Build | Fresh build/no-format-toolbar/Scribbit.app; strict signature and whitespace checks passed |
| Scope | Build-time library flag, not a new Scribbit settings preference. No app restart, physical selection acceptance, commit or push performed |

The configuration inventory is in
[MILKDOWN-CONFIGURATION.md](MILKDOWN-CONFIGURATION.md).
Ignored evidence: build/no-toolbar-web-tests.log, build/no-toolbar-swift-tests.log,
build/no-toolbar-ci-tests.log and build/no-toolbar-build.log.

## Markdown parity follow-up — November 19, 2026

Baseline: main c87263c. Current contracts and implementation are in
[MARKDOWN-PARITY.md](MARKDOWN-PARITY.md). The previous 72-case review's remaining
22 guarded refusals now export successfully without weakening the canonical
comparison or moving/trimming marked whitespace.

| Check | Result / scope |
| --- | --- |
| Red/green must-save test | Running the new independent corpus against the committed baseline bundle failed on a leading space inside strong text; the same suite passes with the adapter |
| Original review probe | 72/72 snapshots now succeed, compared with 50/72 after the targeted whitespace fix; synthetic fixture outcomes, not a real-user rate |
| Editor JavaScript | **46 tests passed**: bundled integration including **285 explicit must-save edits across 19 contexts**, six whitespace-only marked cases, literal entity/HTML-looking text, exact soft/hard break and code handling, plus the pure whitespace-encoder rejection unit |
| Independent oracle | Fixture-defined text/marks/breaks and semantic ancestor attrs, untouched blocks retained; no production comparison helper used for the supported corpus |
| Native/WebKit persistence | Full rich gate passed, including **12 shared fixtures through actual coordinated save, close, editor release and disk reopen**, with independent DOM expectations |
| Swift/core/resources | **166 tests in 27 suites passed** with host coordination; new adapter included in generated source hashes |
| Offline helpers | **26 tests passed** including the mandatory native parity pass marker; three system-Bash wrapper scenarios passed |
| Reproducibility | Repeated JS/CSS/notices/inventory/manifest generation was byte-identical |
| Release | Fresh build/markdown-parity/Scribbit.app built without compiler warnings and passed deep strict signature verification |
| Native Source GUI | Full gate passed on isolated rerun. An initial run failed the pre-existing settings/viewport checkpoint assertion while other suites were active; no production native code or assertion was changed to suppress it |
| Scope / remaining acceptance | Fixture-only headless and browser automation. No physical keyboard/IME, VoiceOver, OS clipboard/crash delivery, multi-OS or whole-app performance claim |
| Delivery / privacy | Local uncommitted branch stephen.he/markdown-parity; no normal app restart, user-note/settings/login inspection, commit, push or external activity logging |

The first expanded rich run reached its overall deadline while awaiting an
animation frame in the existing cursor fixture. Background WebKit can suspend
frames. That test now takes one task turn and synchronously computes styles;
the new DOM-edit test waits for native dirty acknowledgement, not a frame or a
fixed editing delay. The following complete rich runs passed.

The native viewport failure above is not established as a parity regression or
as harmless. Its isolated rerun passed; retain the failure evidence and investigate
if it recurs rather than silently retrying or weakening the check.

Ignored evidence: build/parity-before-failure.log, build/parity-after-probe.json,
build/parity-web-tests.log, build/milkdown-supported-parity.json,
build/parity-swift-tests.log, build/parity-ci-tests.log,
build/parity-build.log, build/parity-regeneration-hashes.json,
build/parity-rich-smoke/run.log, build/parity-native-smoke/run.log and
build/parity-native-retry/run.log.

## List boundary whitespace export — November 18, 2026

Reproduced single trailing-space and space-only empty-item save refusal using
synthetic list edits. Pinned Milkdown's Markdown text handler bypasses the safety
encoder for some whitespace-bearing text, so Markdown/reparse drops characters.
The public remarkStringifyOptionsCtx now replaces only that text handler with
state.safe; vulnerable spaces use character references. No draft trimming,
structural comparison relaxation, code-handler replacement or vendor edits.

The subsequent [parity review](MARKDOWN-PARITY-REVIEW.md) compared 72 synthetic
edits before/after: 38 to 50 successful snapshots, with no previously successful
case newly refused. It also identified pre-existing refusals at mark/link and
table-cell boundaries, not only the soft-linebreak case below. The broader parity
test improvements remain proposed follow-up work, not part of this fix.

| Check | Result / scope |
| --- | --- |
| Bundled JavaScript | 43 tests passed, including 36 edit/export/reopen cases across bullet, non-1 ordered, task and nested lists; leading/trailing/space-only items with 1, 2 and 4 spaces |
| Other semantics | Existing internal-space, code/inline-code and Undo authority checks pass; all order/checked/text/structure loss guards remain strict |
| Known separate limit | Whitespace before an intra-paragraph soft linebreak can still fail strict roundtrip; the existing negative test remains passing |
| Swift/core/resources | 166 tests in 27 suites passed with host file coordination |
| Offline helpers | 26 tests passed, including required whitespace GUI marker |
| Real WebKit | Full rich GUI gate passed, including edit/export/reopen of a space-only item and exact text-content comparison |
| Build | Fresh build/list-space/Scribbit.app; strict signature and whitespace checks passed |
| Scope | Markdown remains authoritative, unchanged-tree bytes still bypass serialization, boundary spaces may show as numeric character references in Source |

An initial real-WebKit fixture used a bare empty list marker that the existing
source-admission semantics rejects; the final fixture uses a supported encoded
space and verifies an additional space survives export/reopen. The headless
36-case corpus separately creates new empty items through actual Enter commands.
Neither test inspects user notes. No normal app restart, commit or push performed.

Ignored evidence: build/list-space-repro.mjs, build/list-space-web-tests.log,
build/list-space-swift-tests.log, build/list-space-ci-tests.log,
build/list-space-build.log and build/list-space-smoke/run.log.

## List-marker cursor state — November 18, 2026

Pinned Crepe list node views may retain a readonly label class after loading
unlocks the editor. Scoped app CSS derives marker cursors from ProseMirror's live
root contenteditable attribute instead, preserving actual lock state and task
interaction. No vendor edits, JS mutations, node-view replacement or polling.

| Check | Result / scope |
| --- | --- |
| Before fix | Real-WebKit regression failed: editable list markers retained disabled cursors |
| After fix | Rich GUI gate passed with computed-style assertions for bullets, numbers, checked/unchecked tasks, read-only lock, unlock and save settlement |
| Behavior | Read-only task click leaves source unchanged; editable task click toggles checked state and exports valid Markdown |
| Bundled JS | 41 tests passed; only CSS and its generated manifest changed in web resources |
| Swift/core/resources | 166 tests in 27 suites passed with host file coordination |
| Offline helpers | 26 tests passed, including required cursor pass-marker reporting |
| Release | Fresh build/list-cursor/Scribbit.app passed deep strict signature verification |
| Limits | Computed cursor style and synthetic pointer events, not physical mouse-hover acceptance. No normal app relaunch or user-note inspection |

Ignored evidence: build/list-cursor-before-smoke/run.log,
build/list-cursor-smoke/run.log, build/list-cursor-web-tests.log,
build/list-cursor-swift-tests.log, build/list-cursor-ci-tests.log and
build/list-cursor-build.log. Changes remain local and uncommitted.

## Rich clipboard formatting — November 18, 2026

Rich copy keeps upstream HTML and replaces Milkdown's Markdown plain-text
fallback with readable text. Rich HTML paste uses the upstream schema-parsed
slice instead of forcing text/plain. Native Source mode and note persistence
are unchanged; unsupported image/HTML nodes and size/depth guards remain active.

| Check | Result / scope |
| --- | --- |
| Bundled editor | 41 tests passed: actual copy event emits HTML list/bold and readable text, paste roundtrip preserves structure/marks, external ordered-list start/italic survives, code paste stays literal, image/read-only/quota guards reject without mutation |
| Native/core/filesystem | 166 tests in 27 suites passed with host coordination |
| Offline publisher/workflow/wrapper | 26 tests passed with the new required clipboard marker |
| Real WebKit | Rich harness passed including synthetic HTML list/bold paste and native save/snapshot validation |
| Build | Fresh release under build/rich-clipboard/Scribbit.app; signature and whitespace checks passed |
| Limits | The harness uses in-memory synthetic clipboard events, never the system clipboard. Actual macOS copy delivery and destination-app behavior require manual acceptance |

The initial synthetic WebKit copy fixture did not produce clipboard formats and
was not counted as copy acceptance. Copy representations are tested with the
actual bundled editor in JSDOM; the real-WebKit gate tests HTML paste. A list
pasted at a heading caret can legitimately fit inline; the final structure test
uses an empty note established through the normal editable mode-switch boundary.
No production DOM rewriting or test-only editor access was added.

Ignored evidence: build/rich-clipboard-web-tests.log,
build/rich-clipboard-swift-tests.log, build/rich-clipboard-ci-tests.log,
build/rich-clipboard-build.log and build/rich-clipboard-smoke/run.log.
No commit, push, normal app restart or user-note inspection was performed.

## Full-codebase audit follow-up — November 18, 2026

Baseline: merged main b87dbc1, local branch stephen.he/codebase-audit. Findings,
fixes, architecture risks and future-agent testing contracts are recorded in
[CODEBASE-AUDIT.md](CODEBASE-AUDIT.md). This entry supersedes older statements
that no native/WebKit integration harness has been run; it does not supersede
unperformed physical-input or whole-app resource gates.

| Check | Result / scope |
| --- | --- |
| Red/green storage regression | New Save As test initially failed three assertions: own-BOM draft rejected and raced BOM-only byte difference accepted. After the raw-byte adoption fix all pass; equal serialized bytes do not trigger an unnecessary rewrite |
| Red/green recovery regression | Double Restore initially emitted SWIFT TASK CONTINUATION MISUSE despite pass markers. The wrapper rejected that run; single-flight restoration now passes double-click and real timeout/retry cases without the warning |
| Swift/native/core/filesystem | **166 tests in 27 suites passed** with approved host coordination |
| Bundled JavaScript | **38 tests passed**; regenerated JS/CSS/notices/inventory/hash manifest match the baseline byte-for-byte |
| Offline CI/publisher/GUI-wrapper | **26 tests passed**; includes fake-executable checks for missing markers, process failures and continuation diagnostics |
| Shell / metadata | Three system-Bash runner scenarios passed, shell syntax and plist lint passed |
| Native UI harness | **Full gate passed**: presenter cancellation, indentation, five synthetic composition contracts, native history, settings, hover, caret/viewport and blocked-hover-deadline retry |
| Real WebKit/native bridge | **Full gate passed**: original-byte no-write, edited saves, unsaved mode switches, external conflict, explicit reload, source fallback, closed-content clearing, invalid snapshot errors/retry, inactive termination, double Restore and timeout/retry |
| Launch safety | Pure parser tests plus the built executable reject missing smoke/benchmark arguments and unknown engines with exit 64 before normal startup |
| Build / signature | Fresh normal release at build/audit/Scribbit.app; deep strict signature passed; no compiler warnings in final release log |
| Coverage | Debug/unit-only core line coverage 457/458, **99.78%**; total report **20.96%**, including low-coverage UI and compiled acceptance harnesses. Release GUI runs are deliberately not folded into this number |
| Privacy / delivery | Fixture-only testing, RAM settings for native shell, no user-note/settings/login inspection, no system clipboard, no external logging, no commit/push or replacement of the normal running app |
| Remaining acceptance | Physical IME, VoiceOver, actual OS crash delivery, cross-app clipboard, login cycle, multi-OS/architecture and whole-app resource measurements remain unverified |

The rich harness opens one real WKWebView panel but injects synthetic clipboard
events and directly exercises the termination delegate; it does not kill a shared
WebKit process. Native screenshots contain harness views, not desktop captures.
Neither passing UI gate is a substitute for physical-notch/manual acceptance.

Ignored evidence: build/audit-before-fixes.log, build/audit-swift-tests.log,
build/audit-web-tests.log, build/audit-ci-tests.log, build/audit-coverage.txt,
build/audit-build.log, build/audit-native-smoke/run.log,
build/audit-rich-before-restore-fix/run.log and build/audit-rich-smoke/run.log.
The short idle sample printed by the native harness includes test allocations
and is not a whole-app benchmark.

## Review fixes — November 18, 2026

| Check | Result / scope |
| --- | --- |
| History routing | Rich Undo/Redo and menu validation now require the key note window, rich responder ancestry, and no active auxiliary UI; native fields use the key window responder |
| Focus regression | Public NSView ancestry test covers editor, descendant, sibling text field, ancestor, nil and non-view responders; no physical sheet keyboard automation |
| Depth admission | JavaScript and native tests agree on depth 99 accepted/depth 100 rejected; a rejected transaction leaves the original draft saveable |
| Invalid snapshot | Matching document-validation failures now abort the pending request immediately rather than silently timing out |
| Bundled editor | 38 tests passed against regenerated resources |
| Swift/native/core/filesystem | 161 tests in 26 suites passed with host file coordination |

Ignored test evidence: build/review-fixes-web-tests.log and
build/review-fixes-swift-tests.log. These tests do not establish physical
WebKit/IME, sheet keyboard delivery or accessibility acceptance.

## Commit readiness recheck — November 18, 2026

The temporary rich-clipboard prototype was fully reverted. Normal rich copy and
paste retain the existing Milkdown/plain-text behavior; it is not part of this
change. The three existing local implementation commits were left intact.

| Check | Result / scope |
| --- | --- |
| Remote base | Fetched origin; main remains cb340bd, with zero main-only commits and three local feature commits |
| Bundled editor | 37 tests passed after regeneration; generated resources and manifest are byte-identical to the committed versions |
| Swift/native/core/filesystem | 159 tests in 25 suites passed with host access for disposable coordinated filesystem fixtures |
| Sandbox attempt | Initial filesystem tests failed under restricted coordination; rerun used the unchanged storage implementation, not a coordination bypass |
| Helpers | Three system-Bash runner scenarios and 19 offline publisher/workflow tests passed |
| Fresh normal build | build/milkdown-commit-prep/Scribbit.app built and passed deep strict signature verification |
| Static checks | Shell syntax, plist lint and feature-diff whitespace checks passed |
| Documentation | README now distinguishes rich list shortcuts, native source indentation/find and the existing Markdown clipboard representation |
| GUI acceptance | Earlier user-requested relaunches verified the intended executable path; this recheck did not inspect user notes or automate the UI |
| Remaining gates | Physical WebKit/IME, VoiceOver, crash injection, cross-app clipboard and whole-app resource acceptance remain unverified; hosted CI has not run on the unpushed branch |
| Repository actions | No new commit, history rewrite, push or PR creation performed during this recheck |

Ignored evidence: build/commit-prep-web-tests.log,
build/commit-prep-swift-tests.log, build/commit-prep-swift-tests-host.log and
build/commit-prep-build.log. Source-mode behavior and Markdown persistence were
not changed during this readiness pass.

## Hide the floating block drag/add widget — November 18, 2026

The floating widget beside blocks is disabled without disabling slash commands.
A public blockConfig.filterNodes override is registered after Crepe's default
BlockEdit setup. No targets are eligible, so the real block service/provider
never activates the gutter drag grip or its attached add button. BlockEdit itself
remains enabled; no vendor patch, production DOM hack or CSS-only hiding was used.
The declared blockHandle.shouldShow callback is not consumed by pinned 7.23.0's
provider, so it was deliberately not used.

| Check | Result / scope |
| --- | --- |
| Actual bundled JavaScript | **37 tests passed**, including the existing list/task/code-fence/Tab/Shift-Tab and unchanged-source/list-safety regressions |
| Actual block event path | Headless geometric hit-testing drives the real pointer handler/filter/service/provider: disabled target filter hides the widget, positive control enables it, restoring the production filter hides it again |
| Slash menu | Actual slash text opens the menu and real Bullet List, Task List and Code actions create editable/saveable content |
| Native/core/filesystem | **159 tests in 25 suites passed** with approved filesystem coordination |
| Helper suites | Three system-Bash runner scenarios and 19 offline publisher/workflow contract tests passed |
| Separate signed builds | build/milkdown-no-block-handle/Scribbit.app and build/milkdown-no-block-handle-isolated/Scribbit Milkdown Candidate.app built; deep strict signatures verified |
| Native UI / real data | No launch, restart, user-note/DOM inspection, real preferences/login/reset, commit or push; physical macOS pointer/visual acceptance not performed |

Ignored evidence is under build/milkdown-no-block-handle-*. The first test attempt
selected an old empty provider element from queued headless initialization;
selecting the actual populated widget made the positive control meaningful.
The configuration alone was not treated as behavioral proof.


## Mixed-list edit export guard — November 18, 2026

The reported list-edit serialization refusal was reproduced without user notes:
load a bullet item containing a nested ordered child, then Shift-Tab the child
into the nonfirst bullet sibling position. Only stale upstream list-item label
and listType presentation attrs differed after Markdown/reparse. The narrow
parent-aware comparison projection now accepts known markers while keeping
parent order, checkbox state, nesting, text, paragraph counts and other/custom
attrs exact. This does not mutate upstream transactions or fix its stale visual
marker; saved/reopened Markdown follows the actual parent list.

| Check | Result / boundary |
| --- | --- |
| Actual bundled JavaScript | **35 tests passed**, including ordered-to-bullet lifts/start3/task states, restarted numbering and exact save/reopen expectations |
| Public edit corpus | 32 keyboard/command/checkbox fixture cases plus 432 seeded short edit/flush steps; 343 source snapshots reimported, 89 guarded drafts retained, 238 public-key actions handled |
| Guard safety | Explicit negative order/checked/text/nesting/paragraph/custom marker and unknown-attr tests remain rejecting |
| Actual whitespace-loss case | Tab before a soft linebreak inside a list inserts spaces that upstream trims; guard still refuses, leaves editable draft unchanged and Undo recovers |
| Diagnostics | Bounded category/schema path only; no note text, URLs or attribute values; specific trailing-indentation recovery hint |
| Native/core/filesystem | **159 tests in 25 suites passed** with approved coordination; headless tests do not establish GUI acceptance |
| Helpers and builds | Three system-Bash runner scenarios and 19 offline publisher/workflow tests passed; separate normal/isolated signed list-fix apps built without launch |
| User data / app state / remote | No user note/DOM inspection, restart, real preferences/login/reset, commit or push |

Local ignored investigation and evidence live below build/milkdown-list-*. The
first 42 simple list-key cases did not reproduce; mixed-parent lifting did.
Normal item-end spaces that upstream safely encodes are not falsely rejected.
These deterministic stress-fixture counts are not a real-world failure rate or
proof that all list-edit failures are resolved. The prior commit remains intact;
this fix is separate working changes.


## Normal Milkdown integration and PR audit — November 17, 2026

Supersedes the earlier staged-only default and size-limit descriptions below.
The user explicitly approved Milkdown as the normal editor. Normal entrypoint
now enables it with the unchanged production identity/bookmarks/persistent
settings/login semantics; no running app, real preference or login item was
changed by these tests/builds. The separate developer marker still uses RAM-only
preferences and no login registration.

| Check / finding | Evidence / result |
| --- | --- |
| Actual bundled JavaScript | **29 tests passed**; complete no-edit/edited corpus, mode replacement, placeholder removal, navigation-link sanitization, >1 MiB growth/export, rejected over-quota paste and exact Unicode/control/slash JSON budget |
| Native/core/coordinated filesystem | **159 tests in 25 suites passed**, including both no-save mode directions, grown source persistence, navigation admission and canonical quota/baseline alignment |
| Page replacement safety fix | One exact nonce-bearing programmatic main-frame native boot/recovery is admitted once; same-path links/reloads/changed query/frames/replay are denied. Page nonce rotates after crash without discarding native source/mirror. Policy tests are not actual WebKit delivery tests |
| Size recovery fix | 1 MiB initial admission is distinct from 2 MiB live canonical-document quota and existing 64 MiB exported-source cap; over-quota transactions reject before mutation, grown admitted drafts can still save/switch Source |
| Canonical quota consistency fix | Native document size and baseline encoding uses withoutEscapingSlashes, matching JavaScript for slash/control/Unicode. Exact 2 MiB passes, one-byte-over rejects, slash-heavy grown source exports without truncation and unchanged source reuse remains valid |
| Authored source and dependencies | WebEditor/Milkdown, package scribbit-milkdown-editor; exact locked public-registry dependencies, preserved full licenses; fresh no-lifecycle-script npm ci completed |
| Regeneration reproducibility | Repeat JS/CSS/notices/runtime-inventory/manifest generation was byte-identical; Swift manifest hashes passed |
| CI release gate | New read-only pinned-Node web-editor job tests/regenerates/checks committed output; development release requires both macOS and web-editor success, keeping the macOS artifact identity. Remote CI not run |
| Local helper suites | Three system-Bash runner scenarios and **19 offline publisher/workflow contract tests passed** |
| Signed normal app | build/milkdown-audit/Scribbit.app built, production ID com.stephenhe.Scribbit confirmed, strict deep signature passed, all five Milkdown resources packaged |
| Signed isolated developer app | build/milkdown-audit-isolated/Scribbit Milkdown Candidate.app built, RAM-only marker confirmed, strict deep signature passed |
| Native builds | Consume committed resources without npm/network; native GUI harness remains explicitly native-only, not Milkdown coverage |
| Actual GUI / IME / VoiceOver / menu-focus / crash injection / app-plus-WebKit resources | Not run or measured; remaining acceptance gates |
| Images | Still deferred; source fallback and visible paste/drop rejection, no unapproved asset writes |
| Real notes / production preferences / login / launch / reset / commit / push | Not performed |

Transaction-admission component benchmark: Node 22.19.0, darwin arm64/JSDOM,
30 samples after five warmups. Actual JSON gate median/p95: 4 KiB
0.008/0.012 ms, 64 KiB 0.113/0.119 ms, 1 MiB 1.863/2.552 ms. Excludes DOM,
layout, paint, physical IME and all WebKit/whole-app work; no interactive latency,
whole-app memory or resource-budget claim follows. No per-key Markdown export.

Ignored evidence: build/milkdown-audit-js-tests.log,
build/milkdown-audit-tests.log, build/milkdown-audit-build.log,
build/milkdown-audit-isolated-build.log, build/milkdown-audit-shell-tests.log,
build/milkdown-audit-publisher-tests.log and
build/milkdown-admission-benchmark.json. Initial test-macro compilation failures
were corrected and complete suites rerun; no filesystem-coordination bypass.


## Milkdown editable Rich and Source modes — November 17, 2026

One toolbar mode action replaces the candidate read-only preview and duplicate
Use Source/status controls. Mode switches accept current unsaved content without
saving or changing the file baseline. Failure retains the originating editable
mode. No GUI was launched; the existing no-placeholder build was left running.

| Check | Result |
| --- | --- |
| Actual bundled JavaScript | **25 passed**, including the retained placeholder regression and mode replacement/history/generation case |
| Native/core/coordinated filesystem | **153 tests in 21 suites passed**, including seven mode-transition regressions |
| System Bash / offline publisher | **3 scenarios / 16 tests passed** |
| Fresh separate candidate | build/milkdown-modes/Scribbit Milkdown Candidate.app built and strict deep signature verified |
| GUI / physical IME / accessibility / crash / performance | Not run; remaining acceptance gates, not unit-test claims |


## Milkdown empty-editor placeholder — November 17, 2026

Disabled Crepe's public Placeholder feature so blank notes and empty paragraphs
remain visually blank. No serializer, note-storage, or newline behavior changed.

| Check | Result |
| --- | --- |
| Bundled editor tests | **24 passed**, including absence of placeholder plugin/decorations in empty notes and new empty paragraphs, with typing still functional |
| Native/core/filesystem tests | **146 tests in 20 suites passed** with approved host coordination |
| Separate signed release | Passed; `build/milkdown-no-placeholder/Scribbit Milkdown No Placeholder.app` |
| Live GUI | Not run; the running candidate was not restarted |

## Untitled drafts and first-time setup reset — PR preparation, November 16, 2026

Rebased the local feature onto fetched main at `1308509`, preserving the shared
NoteFooter's 20-point native row and 8-point top padding, forgiving hover retention,
README demo and all prior validation records. The independent file-watching /
64 MiB proposal is not included; the existing 2 MiB selected-file limit remains.
README first-use and recovery instructions now describe the actual untitled mode.

| Check | Result / ignored project-local evidence |
| --- | --- |
| Rebase | Clean onto `1308509`; feature remains a single author-scoped local branch |
| Full unit/filesystem/resource suite, approved coordination access | **115 tests in 14 suites passed**; `build/untitled-pr/tests.log` |
| Shell runner regressions | **3 scenarios passed** under system Bash; `build/untitled-pr/script-tests.log` |
| Offline development-publisher suite | **16 tests passed**; `build/untitled-pr/publisher-tests.log` |
| Fresh ad-hoc-signed release candidate | Passed; `build/untitled-pr/Scribbit.app`, build log alongside it |
| Script syntax / plist / whitespace | Bash syntax, Info.plist lint and diff whitespace passed |
| User-file, production preferences, reset, login or GUI execution | **Not performed** during this preparation |

Manual acceptance remains required for no-file focus, draft reopen position,
Save As cancellation/errors, hidden-draft quit, reset-from-preview native focus,
undo clearing, camera-safe sheet sequencing and actual login unregister/relaunch.
The unit suite is not evidence for these native GUI / operating-system flows.
No existing running or installed app was replaced or launched.

## Open-note footer identity — November 16, 2026

Added a subtle frog/pencil plus Scribbit wordmark to the bottom-left of the open
surface. It reuses the cached 14-point asset. Following user feedback, the
20-point footer row now has 8 points of breathing room above it, reserving
28 points total. The native centered disclosure/settings anchor and optional
closed-wing setting are unchanged. No editor command, note lifecycle or
preference was changed.

| Check | Result / ignored local evidence |
| --- | --- |
| Rebased source | Based on latest fetched main `a549ca2`, including README demo and forgiving hover dismissal |
| Final unit/filesystem/resource suite with approved coordination access | **109 tests in 14 suites passed**; `build/footer-branding-pr/tests.log` |
| Windowless footer tests | Both expansion states preserve centered native disclosure, 20-point control height, 28-point total footer, accessible labels and working action; native editor layout verifies 8-point clearance with native pixel-rounding tolerance |
| Separate signed release build | Passed; `build/footer-branding-pr/build.log`; candidate `build/footer-branding-pr/Scribbit.app` |
| Initial pre-rebase candidate | **106 tests in 14 suites passed** and signed build; `build/footer-branding/tests-host.log` and `build/footer-branding/build.log` |
| Initial fixture-only optical preview | `build/footer-branding/footer.png` and `editor-footer.png`; generated offscreen before the padding change, not current-spacing acceptance |
| User review — November 16, 2026 | Earlier candidate launched at user's request; user requested more separation between logo and text view |
| Updated spacing manual review — November 16, 2026 | Updated candidate launched at the user's request before PR preparation; automated GUI/physical-notch assertions were not executed |

The sandboxed suite encountered the documented NSFileCoordinator access failure;
the same suite passed with approved host access without bypassing coordination.
Tests now use windowless geometry fixtures without generating image captures.
Implementation and automated tests did not access real notes, mutate production
preferences or install/restart the app. The updated candidate was subsequently
launched at the user's request for manual review. The README's existing
rendered demo remains illustrative and was not re-exported for this adjustment.

## README rendered demo — November 16, 2026

Added a README GIF and still-image alternative, generated offscreen from current
shared geometry/motion/default-hover sources and disposable sample text.

| Check | Result |
| --- | --- |
| Renderer execution / reproduction | Passed twice with byte-identical GIF and PNG outputs on this host |
| GIF contract | 138 frames, 800×560, 6.90 seconds, 20 FPS, infinite loop, 66,985 bytes; decoded timing/dimensions/loop and 4 MiB cap verified |
| Script syntax / diff whitespace | Bash syntax and `git diff --check` passed |
| Static visual inspection | Regenerated open poster and decoded first GIF frame inspected: actual frog-and-pencil asset in resting left wing and proposed open footer, wordmark, chevron, attached silhouette and caption |
| Existing app suite | **104 tests in 13 suites passed**; `build/readme-demo/tests.log` |
| Fresh signed release build | Passed; `build/readme-demo/build.log`; candidate built but not launched |
| Live UI / physical-notched display | Not exercised or claimed; this is a rendered fixture, not a recording |

Reproduction and privacy boundaries are documented in [README demo](README-DEMO.md).
No app source/runtime behavior or dependencies were changed.
The footer-branding layout is explicitly marked proposed in the README caption;
the independent no-file draft feature is not described as shipped. The optional
resting-notch indicator is explicitly enabled in this demo, not claimed as the
app default. Its shared geometry and asymmetric spring offset are used.
Re-exported GIF and PNG were byte-identical across two runs after adding the frog; the PNG
poster is 27,525 bytes.

## Forgiving hover dismissal — November 15, 2026

Hover-opened notes now retain the pointer within a display-clamped region
extending 48 points beyond each side and 24 points below the expanded surface.
The visible contour, native panel, closed entry target and outside-click hit
testing are unchanged. The existing 180 ms exit delay, reentry cancellation,
pin/dialog/settings/drag holds and save-before-close policy remain.

| Check | Result / ignored local evidence |
| --- | --- |
| Unit/filesystem suite with approved host coordination access | **107 tests in 13 suites passed**; `build/hover-retention/tests.log` |
| Fresh release build and strict signature | Passed; `build/hover-retention/build.log` |
| Focused geometry regressions | Side and bottom thresholds including exact boundaries, physical screen top, unchanged closed trigger, display clipping and translated display origins |
| Whitespace and GUI script syntax | Passed; `git diff --check` and `bash -n Scripts/gui-smoke.sh` |
| New opt-in GUI acceptance | Compiled assertions cover staying in grace, canceling a pending exit on reentry, and strict outside-click dismissal; **not executed** |
| Manual acceptance — November 16, 2026 | Candidate launched at the user's request; user reported “looks good” and approved PR preparation. This does not establish execution of every GUI assertion |

Automated validation did not launch the GUI or access production notes/preferences.
The standalone candidate, `build/hover-retention/Scribbit.app`, was subsequently
launched at the user's request for manual review. No installed bundle was replaced
or login registration changed. No new runtime dependency or event monitor was added.

## Automatic development downloads — November 15, 2026

Added default-retention Actions artifacts for successful builds and a separate,
main-push-only publisher for one rolling development prerelease. App runtime,
signing identity and launch/login behavior are unchanged.

| Check | Result / ignored local evidence |
| --- | --- |
| Offline publisher suite | **16 tests passed**; `build/downloads-validation/publisher-tests.log` |
| Existing app suite | **104 tests in 13 suites passed**; `build/downloads-validation/tests.log` |
| Fresh signed release build | Passed; `build/downloads-validation/build.log` |
| ZIP roundtrip | Extracted bundle strict signature, executable bytes/mode and commit/checksum metadata verified; `build/downloads-validation/package.log` |
| Workflow checks | YAML syntax, write-job event/dependency guards, read-only build permissions, no artifact-retention override, and shell/whitespace checks passed |
| Hosted Actions/publication | **Not run**; no release/tag or repository setting was mutated during development |

Publisher tests use an in-memory API double and disposable project-local files.
The rolling release requires mutable releases and permission to update the
reserved `development` tag. The first hosted run and actual download on another
Mac remain integration/manual acceptance. No GUI was launched or running app
replaced by this change.

## Notch settings popup — November 15, 2026

Replaced the persistent menu-bar item with a native settings popover. The bottom
section keeps the selectable file path, Pin/Preview icon buttons, and settings
gear; collapsed Command-comma uses the visible chevron as its native anchor.
The popup holds automatic dismissal and Escape dismisses settings before the
note. No-file startup has safe Choose/New/settings access. Native editing menu
shortcuts and save-before-close protections remain.

About is a minimal native sheet with the app icon, name, version and Close. It
is parented to the note panel and attached below the geometry's camera-safe
boundary, rather than using an unparented alert below the panel's window level.

| Check | Result / ignored local evidence |
| --- | --- |
| Unit/filesystem/resource suite | **104 tests in 13 suites passed**; `build/settings-popup-polish/tests.log` |
| Fresh release build and strict signature | Passed; `build/settings-popup-polish/build.log` |
| Focused regressions | Welcome/outgoing-buffer safety, RAM popup state, About metadata, sheet geometry across screen origins and window-level policy |
| Full GUI suite | **Not passed for this feature**: earlier attempts stopped in native Tab/Shift-Tab checks before reaching popup checks |
| Visual/physical acceptance | Candidate launched with user approval; full live ordering, camera/display and input-method matrix not independently verified |

Candidate: `build/settings-popup-polish/Scribbit.app`. The branch is based on
main revision `3bc5e8e025a8dbf8eea5f55e59ea39c00c690e86`, including merged
cursor/scroll and configurable-hover changes. The 0–1000 ms hover setting is
preserved in settings. No new third-party package was added. Tests use project
fixtures and RAM-only settings, not production preferences or login registration.

Manual checks include selected-state Pin/Preview buttons, full selectable path,
collapsed Command-comma, minimal About content/Close below the camera, popup
hover hold/Escape behavior, and retained native selection, scrolling and history.
Generic error/reload dialogs were not broadly converted to sheets by this change.

## Configurable hover opening delay — November 15, 2026

Entry dwell defaults to **100 ms**, down from 250 ms. The bottom disclosure's
**Hover to open** slider selects **0–1000 ms in 50 ms steps**, persisted through
`AppSettings.hoverDelay`. Zero removes the wait, not file loading, animation or
pointer eligibility checks. Nonfinite values fall back to the default; finite
values are bounded and rounded. No third-party dependency or runtime service
was added.

| Check | Result / ignored local evidence |
| --- | --- |
| Final PR-base unit/filesystem/resource suite | **97 tests in 12 suites passed**; `build/hover-pr-prep/tests.log` |
| Final PR-base release build and strict signature | Passed; `build/hover-pr-prep/build.log` |
| Earlier zero-option unit suite | **97 tests in 12 suites passed**; `build/hover-settings-zero/tests.log` |
| Earlier isolated GUI with 50 ms minimum | **GUI_SMOKE_PASS**, including `HOVER_SETTINGS_SMOKE_PASS`; `build/hover-settings/gui.log` |
| Zero-option GUI attempt | Stopped at the existing native Tab assertion before hover checks; **not passed**; `build/hover-settings-zero/gui.log` |
| Added zero-delay GUI cases | Opening, cancellation before queued work runs, and explicit-close suppression; compiled but not reached in the interrupted run |
| Physical timing and actual preference quit/relaunch cycle | Manual acceptance not independently recorded |

The PR is based on the merged cursor/focus/scroll implementation; only hover
configuration is changed. The settings-popup feature is excluded. Changing a
pending delay cancels and restarts only eligible work, without resetting
`HoverGate` or bypassing close-until-exit suppression. Exit delay and animation
clocks are unchanged.

Tests use disposable files, RAM-only settings and app-local events. The zero-delay
candidate was launched with user approval. No further GUI run is included during
PR preparation, while the separate settings-popup candidate is under manual
evaluation.

Reproduce with host file-coordination and GUI permissions where required:

```sh
Scripts/test.sh
APP_PATH="$PWD/build/hover-pr-prep/Scribbit.app" Scripts/build-app.sh
APP_PATH="$PWD/build/hover-pr-prep/Scribbit.app" Scripts/gui-smoke.sh native "$PWD/build/hover-pr-prep/smoke"
git diff --check
```

## Restore editing position — November 15, 2026

Reopening restores the last file's caret/selection and focuses the native editor
for both menu and hover opens. Unchanged source also restores its independent
viewport, including an intentionally offscreen caret. External byte changes fall
back to showing the safely clamped caret. State remains RAM-only for the last
successfully opened file; source is still read fresh and released after close.

| Check | Result / ignored local evidence |
| --- | --- |
| Unit/filesystem/resource suite | **89 tests in 10 suites passed**; `build/restore-caret-scroll/tests.log` |
| Separate release build and strict signature | Passed; `build/restore-caret-scroll/build.log` |
| Isolated native GUI suite | **GUI_SMOKE_PASS**; `build/restore-caret-scroll/gui.log` |
| Selection gate | **EDITOR_SELECTION_SMOKE_PASS**: caret/selection, preview recreation, hidden source release, keyboard focus, click-free typing, deactivation, Unicode clamp and file switch |
| Viewport gate | **EDITOR_VIEWPORT_SMOKE_PASS**: offscreen caret, preview, menu/hover reopen, native typing reveal and same-length external-change fallback |
| Existing GUI regressions | Presenter lifecycle, all five composition contracts, native history, Shift-Tab, controls, motion, hover and save/conflict checks passed |
| Clean-source PR check | Fresh export with no reused build cache: **89 tests in 10 suites passed**, signed release build and strict signature passed; `build/restore-caret-pr/clean-tests.log` and `clean-build.log` |
| Publication hygiene | 67 intended files, 62 UTF-8 files screened, 17 local Markdown links resolved; no findings in the bounded local-path/retired-reference/credential-pattern check; `build/restore-caret-pr/audit.json` |
| Shell/plist/coverage checks | Bash 3.2 runner regressions, script syntax, plist and whitespace checks passed; unit-only coverage report generated separately from GUI checks |
| Manual smoke feedback | Positive user feedback after launching the candidate; not a claim that every manual-matrix case was exercised |
| Remaining manual checks | Physical input-method candidate UI, full display/keyboard matrix, login cycle and long-running/large-file performance remain unverified |

Candidate: `build/restore-caret-scroll/Scribbit.app`. This change includes no
settings-popup or configurable-hover work. No production preference or login
configuration was changed by tests; isolated GUI fixtures use disposable files
and RAM-only settings. The candidate was later launched with user approval.

Apple's CryptoKit computes a 32-byte source fingerprint on the serial file worker;
there is no third-party package, hidden text cache, scroll observer or polling.
Native layout applies a pending viewport once and constrains it to current bounds.
Offsets do not track semantic text through external insertions or reflow.

Desktop deactivation initially raced controlled GUI assertions. Isolated tests
now invoke the shared controller handler directly; production still observes the
native notification. Pin, dialog and save-failure protections remain in place.
No retry timer or event-group workaround was added to production editing.

Reproduce from the repository root, with host file-coordination access and GUI
launch permission where required:

```sh
/bin/bash Tests/Scripts/test-runner.sh
Scripts/test.sh
APP_PATH="$PWD/build/restore-caret-scroll/Scribbit.app" Scripts/build-app.sh
APP_PATH="$PWD/build/restore-caret-scroll/Scribbit.app" Scripts/gui-smoke.sh native "$PWD/build/restore-caret-scroll/smoke"
git diff --check
```

## Branding pre-commit review — November 15, 2026

Reviewed the complete branding diff and exports. No blocking correctness or
privacy findings remained. Added an ImageIO regression test that decodes the
ICNS export and checks the required 16–1024-pixel representations.

| Check | Result / ignored local evidence |
| --- | --- |
| Exact staged-source export, without reused caches/research | **77 tests in 9 suites passed**; `build/branding-review/tests.log` |
| Fresh separate release build | Passed; `build/branding-review/build.log` |
| Package integrity and signature | Icon, four glyph exports and MIT license match the sources; identity unchanged; strict signature passed; no Testing framework linked |
| Isolated GUI gate | **GUI_SMOKE_PASS**, including packaged-resource lookup and menu template; `build/branding-review/gui.log` |
| Shell runner regressions, script/plist syntax, whitespace | Passed |
| Public index audit | 65 intended files, five intended binaries, 17 local Markdown links; no findings in the bounded path/credential screen; vector SVGs have no embedded images/scripts/external references |
| Hosted CI and daily-use optical acceptance | Not established by this review |

The selected SVGs exactly match the approved Curious Tilt and Chest Cross
masters. Source/export consistency, Retina image sizing, template tint behavior,
bundle lookup/signing and unchanged indicator preference were reviewed.
This does not replace a legal/security audit or physical-notch acceptance.

Review candidate: `build/branding-review/Scribbit.app`. The running app was not
replaced, and no production note, preferences or login registration were changed.

## Frog branding — November 14, 2026

Integrated the selected Curious Tilt paper-style app icon and Chest Cross
frog/pencil mark. The menu bar uses an 18-point template and the notch a 14-point
template, each with explicit 1x/2x PNG representations. SVGs remain the editable
source; exports are committed so normal builds need no new tools/dependencies.
The existing indicator preference and geometry are unchanged.

| Check | Result |
| --- | --- |
| Unit/filesystem/resource suite | **76 tests in 9 suites passed**; `build/frog-branding/tests.log` |
| Separate signed candidate | Passed strict signature verification; `build/frog-branding/build.log` |
| Packaged resource integrity | Icon and four glyph exports byte-identical to source exports; correct icon plist key |
| Native GUI smoke | **GUI_SMOKE_PASS**, including menu template identity and packaged-bundle lookup; `build/frog-branding/gui.log` |
| Visual review | Export preview and `build/frog-branding/smoke/left-wing.png` inspected; actual tiny notch mark visible |
| Shell regression and syntax, plist, diff whitespace | Passed |
| Actual daily-use menu contrast/physical-notch optical acceptance | Pending user review; running app not replaced |

Candidate: `build/frog-branding/Scribbit.app`. No production note, preferences,
login registration or running app were changed. No commit or push performed.

During validation, the initial image-loader initializer failed compilation and
was corrected to decode PNG Data. The first SwiftPM bundle placement at the app
root failed strict signing; it now lives in Contents/Resources with explicit
lookup and a GUI assertion preventing fallback to a local build cache. The final
results above are after these corrections. macOS iconutil required approved host
access for the SVG-export packaging step.

## CI shell compatibility — November 14, 2026

The hosted runner failed before Swift started: expanding an empty optional-flag
array under `set -u` raised an unbound-variable error in macOS Bash 3.2. The local
CLT installation supplied framework arguments, so the previously tested path
did not exercise that empty expansion.

`Scripts/test.sh` now builds optional flags with positional parameters and
`"$@"`, preserving strict error handling and all compiler/linker arguments.
No application source or SDK was changed. CI now runs shell regression tests
before the Swift suite and syntax-checks each shell script individually.

| Check | Result / local evidence |
| --- | --- |
| Regression against the original wrapper | Failed with the same unbound-variable error, as expected; `build/ci-fix/before.log` |
| `/bin/bash Tests/Scripts/test-runner.sh` | Three checks passed: no framework flags, exact framework arguments with spaces, Swift failure-status propagation; `build/ci-fix/shell-tests.log` |
| `Scripts/test.sh` with approved filesystem coordination | **75 tests in 8 suites passed**; `build/ci-fix/swift-tests.log` |
| Separate signed release candidate | Passed; `build/ci-fix/build.log`, output `build/ci-fix/Scribbit.app` |
| Per-file Bash syntax, workflow YAML, diff whitespace | Passed |
| Hosted rerun | Not run yet; local results do not establish GitHub CI success |

The running app, selected note, production preferences and login registration
were not changed. GUI smoke was not rerun for this shell-only change.

## Public-source preparation — November 14, 2026

Version: **0.5.2**, build **8**. Package/executable: Scribbit; core: ScribbitCore.
Bundle identifier: `com.stephenhe.Scribbit`.

This identity starts with fresh preferences. Selected-file bookmarks and login
registration from differently identified development builds are not migrated.
No existing note, production settings, installed/running app or login registration
was modified during preparation.

### Reproduce

```sh
Scripts/test.sh
Scripts/build-app.sh
Scripts/coverage.sh
bash -n Scripts/*.sh
plutil -lint Resources/Info.plist
codesign --verify --strict build/Scribbit.app
```

With explicit permission to open disposable test windows:

```sh
Scripts/gui-smoke.sh native "$PWD/build/smoke"
```

### Current checks

| Check | Result |
| --- | --- |
| Clean-source export: unit/filesystem tests | **75 tests in 8 suites passed** |
| Clean-source export: signed release build | **Passed**; produced build/Scribbit.app with no ignored source/build inputs |
| Metadata, executable, bundled license and signature | **Passed**; Scribbit identity/version, one Scribbit executable, byte-identical MIT license, strict signature; no retired editor packages or Testing framework linked |
| Native GUI smoke on renamed app | **Passed**, exit 0 / GUI_SMOKE_PASS; all five composition contracts, indentation/history, presenter lifecycle, controls/speed/motion, hover and save/conflict gates |
| Public-file inventory, branding/local-path/secret-pattern screen, links | **53 UTF-8 files screened**, no findings; 16 local Markdown links resolve after the platform-reference cleanup; no public symlinks or files over 1 MiB |
| Script/plist/workflow syntax | **Passed**; bash -n, plutil and YAML parser |
| Coverage command | **Passed**; unit-only line coverage 15.52% overall, including UI/harness code not run by the unit suite; core files 87.01–100% line coverage; separate GUI results are not merged |
| Reference text screen | No matches in five consecutive whitespace-normalized, nonblank/noncomment lines totaling at least 100 characters, against the inspected local reference checkouts; not a legal/provenance determination |
| Reference license review | GPL-3.0-or-later and separate trademark/trade-dress policy checked; no MIT exception identified for the referenced implementation; publication licensing boundary remains unadjudicated |
| Platform-reference cleanup | Public named-reference sweep passed; documentation and one source comment changed, executable code unchanged; full tests were not rerun for this documentation-only follow-up |
| GitHub Actions | Workflow added; not run on GitHub |
| Real notch, physical IME candidate UI, login cycle, notarization, long-running resource use | Manual/not run for this change |

The local environment is Apple silicon, macOS 26.7.3 and Apple Swift 6.3.3.
The CLT manifest-interface workaround is local to ignored build output. Filesystem
tests use actual NSFileCoordinator and require approved host access when a command
sandbox blocks the macOS coordination service.

Two metadata regression tests cover the display/executable names, bundle identity,
accessory mode and minimum macOS version. Core/editor behavior was not rewritten.
Historical experiments, naming research, old logs, downloaded source and retired
dependency notices are not part of the public source tree or current bundle.

Local evidence is intentionally ignored under `build/public-prep/`: clean-tests.log,
clean-build.log, clean-coverage.log, gui.log, audit.json, linked-libraries.txt,
reference-similarity.json and editor-similarity.json. Historical originals are
preserved there rather than rewritten as evidence for the current app. The
clean-source export contains only the files Git would include, without Git
metadata, downloaded source or reused build caches.

### Limits

Source publication is not a notarized app release. Local ad-hoc signing does not
establish Gatekeeper acceptance or login approval on another Mac. Automated GUI
tests use app-local events and API-driven composition, not every keyboard layout,
physical input method or physical-notch interaction.

The repository screen is a bounded text/path/packaging check, not a guarantee that
no secret exists, a vulnerability audit, a trademark clearance or legal clearance.
The [platform reference catalog](REFERENCE.md) documents the Apple APIs used;
it does not establish source independence or resolve licensing obligations.

## Untitled notepad candidate

The no-file welcome has been replaced by the regular native editor with a RAM-only
draft, explicit Open/Save As and a visible loss warning. File-backed behavior is
unchanged. See the untitled acceptance matrix in TESTING.md. GUI validation,
including modal cancellation and hidden-draft quit, has not been run for this
candidate. The running user app and production preferences have not been touched.

| Candidate check | Result |
| --- | --- |
| Scripts/test.sh with approved host coordination | 107 tests in 13 suites passed |
| Sandboxed initial run | Existing NSFileCoordinator fixtures and new read-back fixture blocked with Cocoa 256; not treated as behavior failures |
| Scripts/build-app.sh | Ad-hoc-signed build succeeded; no launch/install |
| git diff --check | Passed |
| GUI sheets, cancellation, hidden-draft quit and physical notch | Not run; manual validation required |

### About reset follow-up

Reset App is a secondary About action with explicit reset scope and separate
Save or Save As / Cancel / Discard handling. Only known app preference keys and
RAM state are cleared; no note file is deleted. ServiceManagement unregistering
is production-only and occurs only after explicit confirmation. The confirmation
explains that the next real launch repeats first-launch automatic registration.

| Check | Result |
| --- | --- |
| Updated host-coordinated unit/filesystem suite | 110 tests in 13 suites passed |
| Reset-specific tests | RAM preference defaults/idempotence, worker/model file and hidden-draft reset, selection/viewport clear, busy refusal and no store I/O on discard |
| Production reset, real defaults or login mutation | Not run |
| GUI confirmation/cancel/failure ordering and focus | Not run; manual acceptance remains required |

## Selected-file watching and 64 MiB source acceptance

Supersedes earlier statements about fresh reads on every reopen and no hidden
cache. Production now uses one on-demand RAM snapshot, invalidated by native
file/parent observation, saves and explicit reload, with worker-side metadata
fallback. Session/UI closed buffers still clear. The source acceptance limit is
64 MiB, not total process memory. See ARCHITECTURE.md for consistency tradeoffs.

- Initial sandboxed test run: filesystem coordination failed with Cocoa error
  256 in existing and new tests. Coordination was not bypassed.
- Approved host-access Scripts/test.sh: final **111 tests in 14 suites passed**, including
  native directory notification, external replacement/deletion/recreation, cache
  reuse/reload, successful-save invalidation, preservation of visible unsaved
  edits, conflict safety, and actual 64 MiB read/successful-save/oversized-save
  bounds. Log: build/file-watching-tests-final.log.
- Scripts/build-app.sh: fresh release build and ad-hoc signature succeeded.
  Log: build/file-watching-build-final.log. An earlier build correctly rejected
  a concurrent source edit; this result is from a separate completed rerun.
- Git diff whitespace validation passed.
- No app launch, GUI tests, preferences, real notes, login, install, commit or push.
- Native editor/undo/preview latency and whole-app memory at 64 MiB remain manual
  and unverified. No claim of smooth editing at the source limit.

### Rebase onto remote main — November 16, 2026

| Check | Evidence / result |
| --- | --- |
| Latest fetched origin/main | aee065a, including README demo, dismissal tuning, persistent footer frog, untitled drafts and first-time reset |
| Rebase integration | Preserved merged features and documentation; production model still uses the watched store while untitled drafts remain separate |
| Reset lifecycle | Clears hidden store snapshot and cancels file/parent observation on worker before controller releases scoped access; no note read/write/delete |
| Untitled Save As | Opens through normal store path; balances any previously retained selected-file scope on success |
| Approved host filesystem/unit suite | **123 tests in 15 suites passed**; build/file-watching-rebased-tests.log |
| Fresh signed candidate | **Build and strict signature verification passed**; build/file-watching-rebased/Scribbit.app and build/file-watching-rebased-build.log |
| Whitespace | git diff --check passed |
| GUI / launch | No GUI tests or reset exercised; candidate handed to parent for authorized normal app relaunch |
| Remote mutation | No push or release publication |

64 MiB native editing/undo/preview responsiveness and whole-app memory remain
unverified; passing storage boundaries is not a GUI performance measurement.

### Selected-file cache core benchmark — November 16, 2026

The [performance report](FILE-WATCHING-PERFORMANCE.md) records reproduction,
environment, complete paired timing tables, backing read counts, process CPU/RSS
and important limitations. Production storage/cache/save code was unchanged.

| Check | Result |
| --- | --- |
| Optimized harness | swiftc -O against production core sources; no GUI/app launch |
| Deterministic self-test | Percentile math, fixture bytes, cache reuse, save and external replacement contracts passed |
| Completed measurement | 96 unique cells across six sizes, two layers, four workloads and two store modes |
| Result checks | Sample/result shape and backing read-count bounds passed; all measured source SHA-256 hashes match current files |
| Fixture cleanup | Final-run private per-cell temporary directories were removed automatically |
| Static checks | Shell syntax, Python AST and git diff --check passed |
| Production source diff | Empty; no cache/save optimization added during benchmarking |
| Whole-app GUI / energy / cold disk | Not measured; existing app was left untouched |
| Commit / push | Not requested or performed for the benchmark work |

Raw final artifacts remain ignored below build/file-watching-benchmarks-final;
the durable report contains the results without committing generated outputs.

## Staged Milkdown full-shell candidate — November 17, 2026

This is a separately marked, opt-in evaluation build based on remote main
`cb340bd`, not a default-editor switch or note-format migration. It uses the real
notch/session/storage shell with RAM-only preferences and no login registration.
See MILKDOWN-EDITOR.md for contracts, limits, corpus and remaining gates.

| Check | Result / boundary |
| --- | --- |
| Actual bundled Milkdown JavaScript | **25 tests passed** in headless JSDOM against the committed bundle, not a reimplementation |
| Keyboard / Markdown fixtures | List Tab/Shift-Tab, tasks, code whitespace, tables/empty cells, links/references, literal escapes, multiline plain paste and edited export/reopen passed |
| No-edit and Undo authority | Native committed tree is supplied before serialization, Swift verifies equality independently, and original source bytes are reused; upstream caret append is settled before baseline |
| Unsafe links | Actual upstream DOM sanitizer neutralizes unsafe/obfuscated explicit schemes while stored destinations and original Markdown survive; literal code URLs remain code; native external navigation remains denied |
| Native / core / coordinated filesystem | **153 tests in 21 suites passed** with approved host coordination, including close-before-clear, snapshot authority, failed settlement/conflict/reset and bundled resource hashes |
| Signed candidate | Fresh release build and strict signature verification passed; separately marked bundle ID com.stephenhe.Scribbit.candidate.milkdown |
| CI helper regressions | Three system-Bash runner scenarios and 16 offline publisher tests passed; no remote release mutation |
| Single editable mode toggle | Both directions accept newest unsaved source without save/baseline changes; failures retain source/draft, busy/reentry blocks file switches, .txt/large fallback remains native; bundle tests cover generations/history and placeholder removal |
| Rich limits | 1 MiB source and 2 MiB JSON bridge bounds; native source fallback remains 64 MiB; none is a total-memory guarantee |
| Images | Intentionally deferred: source falls back, image/file paste/drop is visibly rejected without any asset write |
| GUI / WebKit / physical IME / VoiceOver / crash / performance | Not run or measured; headless DOM tests do not establish these outcomes |
| Real notes / production preferences / login / install / restart / commit / push | Not performed |

Ignored local logs: build/milkdown-mode-js-tests.log,
build/milkdown-mode-tests.log, build/milkdown-mode-build.log,
build/milkdown-shell-tests.log and build/milkdown-publisher-tests.log.
Initial sandboxed filesystem coordination failures were rerun with approved host
access; no coordination bypass was used. Candidate output is
build/milkdown-modes/Scribbit Milkdown Candidate.app. The normal unmarked app
entrypoint remains native. Image authorization/storage, actual disposable-note
GUI acceptance, app-plus-WebKit resource measurements and explicit rollout
approval remain required before any default enablement.
