# Security

Skyfall's security story is a boundary, not a service: one Mac, one model,
and no network use except model downloads and update checks.

## The local-only boundary

- **Inference is local.** The model runs in-process through `liblitert-lm.dylib`
  (Apple Neural Engine decode, GPU vision encoder). There is no server, no
  HTTP client and no subprocess on the hot path; the only network use is the
  onboarding download of the model files and the update check below.
- **Loopback only.** Anything that could talk to an inference endpoint is
  pinned to loopback or in-process; a non-loopback endpoint is rejected.
- **Nothing leaves the machine.** Screen frames, prompts, transcripts and
  action logs stay on the Mac. The app never appears in its own screen
  captures (both panels are `.sharingType .none`).
- **Model traces are off by default.** When the user turns them on, the
  requests and the names of the controls the model was shown go to a local
  file that only the user can read (mode 600). Nothing sends it anywhere.
- **A click after a request is looked up only then, and only once.** When a
  request asked for a control and did not end as done, the name of the first
  control the user clicks in that app within 20 seconds goes to the trace and
  counts once toward a learned pick. Not its position, not a key, and nothing
  while traces and learned picks are both off.

## Permissions

| Permission | Why | If denied |
|---|---|---|
| Accessibility | Walk the frontmost app's AX tree | `--tree-file` fixtures still work; the live tree does not |
| Screen Recording | Capture frames for vision grounding | Vision grounds nothing; the tree path still works |
| Microphone | The voice path (optional) | Typed requests still work |

**Asking before it starts** is off until the person turns it on (Settings › General ›
Startup). With it, every launch first says what Skyfall is about to use and waits for a
click on Start. Until then nothing watches the keyboard and the mouse, the microphone is
not opened and no screen is read; Quit ends it. A copy that takes over from a running one,
as after an update or a relaunch the person chose, is not asked again.

## Model integrity

- Every downloaded artifact is verified against the SHA-256 pinned in
  `config/models.lock` (onboarding) or `config/runtime.lock` (release builds);
  a mismatch deletes the file and reports.
- The app bundle is Developer ID signed with the hardened runtime and
  notarized; `spctl --assess` + `stapler validate` on a downloaded DMG prove
  the bundle and its ticket (docs/RELEASING.md, "Verifying a downloaded
  build").

## Updates

At launch and once a day the app asks the GitHub API for the list of Skyfall
releases; the request carries nothing about the user, and Settings turns it
off. A click on "Update and Relaunch" downloads the DMG. It is installed only
if it is signed with the same Developer ID team and has the same bundle id as
the running app, and the old version is put back if the new one does not start.

## Confirmation gate

Irreversible words in a task or an element label (`delete`, `submit`,
`empty trash`, …) set `needs_confirmation`; the cascade reports it and never
auto-acts, whatever the confidence. The app asks for a physical click before
such an action, unless the user chose "Never ask" in Settings: that turns off
every confirmation for the user's own requests, is off by default and is
explained each time it is chosen. Coding agents still need a click. With one,
the user can choose "Don't Ask Again" for one agent in one app: it ends when
the agent disconnects, is not offered in browsers and code editors, and never
covers a button that gives a permission.

## Reporting

Open an issue, or email the maintainer for anything you would rather not
disclose publicly. Reports about the model boundary (an endpoint that leaves
loopback, a frame that leaves the machine, a download whose checksum is not
verified) are the most interesting ones.