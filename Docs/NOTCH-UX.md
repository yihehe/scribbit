# Notch-attached UX and motion

Scribbit presents a black, screen-attached note surface below the camera housing.
It uses public AppKit screen geometry and Core Animation to animate a silhouette
inside a fixed-size window. See [Apple platform API references](REFERENCE.md).

## Motion and interaction settings

The motion parameters below describe **1× speed**. A persisted 0.5×–2× playback
rate scales all shape/content/completion durations together, not the sampled
spring geometry. Hover deadlines and the fixed Reduce Motion fade do not scale.
Changing the rate during motion only affects subsequent transitions.

| Aspect | Implementation |
| --- | --- |
| Resting left wing | Optional 36-point pencil wing; one contour connects it to the cutout, with an offset-aware morph into/out of the editor |
| Information and settings | Bottom disclosure contains file/full path, togglable pin/preview icon buttons, and settings gear. The always-visible footer has a quiet frog/Scribbit mark at left and native chevron at center, in a 20-point row with 8-point top padding. Cmd-comma opens settings even when collapsed; no persistent menu-bar icon. The section slides up from behind the footer and back down, clipped so the editor's immediate resize stays hidden. Settings opens below its anchor and holds Launch at Login, Note height, Hover to open, Animation speed, the Note file actions, a Keyboard Shortcuts page shown in place, About and Quit |
| Attached surface | Black silhouette reaches the screen's top edge, concave shoulders and rounded bottom corners; content stays below the physical camera |
| Width expansion | Perceptual duration 0.44 s, bounce 0.25 |
| Height expansion | Perceptual duration 0.38 s, bounce 0.22 |
| Width / height collapse | 0.30 / 0.26 s, critically damped, no overshoot |
| Overshoot | At most 12 points, included in a fixed window reservation |
| Content arrival | 0.45 s fade, opacity held at zero for first 35%; scale 0.86 to 1 about content top-center, cubic timing control points 0.22, 1, 0.36, 1 |
| Departure | Outgoing source remains visible, fading for 0.16 s while the shape contracts; text is released only after dismissal completes |
| Shape geometry | Shoulder capped at 14 pt, lower radius capped at 28 pt; native circular arcs |
| Hover entry / exit | Configurable 0–1000 ms dwell in 50 ms steps, default 100 ms. Exit is a dismiss meter past a configurable safe margin: 0.9 s just past it, 0.4 s halfway to the full-speed point, 0.12 s from it on, linear between; time already spent counts, reentry empties it, typing holds it for 1 s |
| Open-surface pointer grace | Hover dismissal allows the safe margin (default 48 pt, 0–400 pt) beyond each horizontal edge and half that below the open surface, clipped to its display. The closed trigger and actual click contour do not grow |
| Focus | Menu and completed hover openings restore the note and focus its editor at the restored selection before the opening animation starts; type without clicking, even while the notch is still expanding |
| Reopen | Scroll offset and caret/selection are in place while the panel is still hidden; nothing scrolls, refocuses or moves once content is visible |
| Pin | Keeps the note open across pointer exit, outside clicks, and app deactivation; Escape/Cmd-Return/Cmd-W/normal quit still save and close |
| Working-surface holds | Settings popup, menus, dialogs, file I/O, and active pointer drags inhibit hover dismissal |
| About | Native panel-parented sheet with app icon/name/version and Close only; at panel level, below camera-safe content boundary |
| Accessibility | Reduce Motion uses a 140 ms fade, without the size spring or content growth |
| Blur | No arrival blur or private filter discovery |
| Scope | No haptics, glass, floating companion controls, mission-control detection, content switching, or dynamic-size motion retargeting |

The *perceptual durations* above are oscillator parameters, not hard animation
cutoffs. `NotchMotion.Plan` samples at 120 Hz through settling within 0.5 point,
then supplies an exact final target. Onscreen animation runs in Core Animation;
there is no per-frame SwiftUI layout, window resize, polling timer, or display link.

These are Scribbit's configured motion values, not a claim that Apple publishes
this exact profile or a ready-made notch presentation component.

## Responsibilities

```mermaid
flowchart LR
    Event[Mouse event] --> Intent[Configured entry dwell / dismiss meter]
    Intent --> Session[Read fresh source or save dirty source]
    Session -->|success| Presenter[NotchPresenter]
    Session -->|save failure| Keep[Keep expanded editor and error]
    Presenter --> Plan[NotchMotion.Plan]
    Plan --> Mask[CAKeyframeAnimation on silhouette path]
    Presenter --> Content[Fixed-layout content fade and top-anchored growth]
    Mask --> Rest[Remove animations at rest]
```

- `AnimationSpeed` normalizes untrusted persisted rates and scales durations. `AppSettings`
  persists the speed; the presenter snapshots it at transition start.
- `HoverDelay` validates the independent entry dwell in seconds. `AppSettings`
  persists it; the controller schedules one cancellable work item per entry.
  Changing a pending delay restarts that entry's full dwell only while its
  target is still eligible. It never resets `HoverGate` or its close-until-exit
  suppression. Exit timing, motion clocks and Reduce Motion are unchanged.
- `NotchGeometry.panelFrame` is a top-attached reservation, including spring
  overshoot. The hosting view is laid out once inside that reservation.
- `NotchGeometry.hoverRetentionFrame` is only a pointer grace region for an
  already-open hover note. `DismissMeter` integrates distance from it on each
  pointer event and schedules one deadline; the deadline callback updates the
  meter again, so returning to the grace region cancels dismissal. Outside-click handling still
  uses the visible contour; transparent buffer space never intercepts clicks.
- `NotchContour` generates the shared shape for animation, hit-testing, screenshots,
  and the fixture-only animated preview. Transparent corners are not interaction targets.
- `NotchPresenter` owns Core Animation and transition completion. Display changes
  settle old transitions and invalidate stale callbacks. Close during expansion
  waits for arrival, saves, then dismisses. It never hides after a failed save.
  Since 0.5.1 it accepts a standard NSPanel and arbitrary content. One cancellable
  task replaces the callback/continuation-waiter bookkeeping. Phase and visibility
  have one completion owner; superseded callers cannot alter replacement motion.
  This is a lifecycle refactor, not a change to the motion parameters above.
- `NoteModel.close(keepPresentation: true)` preserves outgoing UI text after the
  worker has saved. `clearClosedPresentation` releases it after the collapse. The outgoing editor is
  noneditable, and its keyboard focus is resigned before save, so late keystrokes
  cannot enter an already-saved buffer during departure.
- `AppDelegate` distinguishes hover openings from explicit menu openings for
  pointer-exit dismissal, not keyboard focus: both focus the editor. It lays
  out and focuses the already-restored editor before calling the presenter, so
  the content that fades in during the first 35% opacity hold is final. The
  presenter itself still has no note or editor dependency.
  A pending hover rechecks pointer eligibility after disk read to avoid a late
  flash or activation after the pointer has left.
- Production pointer reads always come from NSEvent. The isolated GUI harness can
  inject coordinates without warping the real cursor or posting global events.

## Evidence and preview

`build/smoke/motion-preview.gif` is a **rendered fixture preview**, generated
from the same oscillator and content timing parameters. It is not a recording of
the user's desktop or proof of physical notch event delivery.
No screen-recording permission is needed to generate it.

Automated tests cover timing, bounded overshoot, monotone collapse, fixed top
edge, reserved bounds, top-edge hit testing, working-surface holds, and retaining
outgoing text. The opt-in native harness additionally inspects the installed CA
animations, invariant window frame and arrival anchor, Reduce Motion, display
changes, close-during-opening, controller dwell/exit, reentry cancellation, pin,
and a failed save during hover dismissal. Hardware event delivery and subjective
animation quality still require manual checks.

## Version 0.3 native checks

The new harness verifies that expanding/collapsing bottom controls retains the
same NSTextView, selection, undo stack, and source bytes, and returns the viewport
to its full collapsed height. It checks actual CA durations at 2× and 0.5×,
in-flight speed stability, and Reduce Motion's independent fade. It also compares
the first/last animation paths against the left resting wing's exact global frame.
The popup preference is tested with RAM-only settings; no production defaults
or login registration is changed by testing.
