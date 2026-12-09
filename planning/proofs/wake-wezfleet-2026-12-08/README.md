# T-0116: the wezfleet waker, shown against the fleet's real command (2026-12-08)

This folder is the evidence that moved six capabilities of `wakers/wezfleet/capabilities.json` from
`unverified` to `yes`. The files in `evidence/` are the run's own output, copied, each as a plain-text `.md` file (the repository's `planning/` folder holds only `.md` and `.html`), with two changes
only: the user's home path is written `%USERPROFILE%` and the user name `USERNAME`, and every
character outside ASCII (box-drawing, spinner glyphs, an accented letter) is written ASCII-only
(`[uXXXX]` for a glyph; a box-drawing line is a run of `-`). Line endings are LF.

The `.md` files in `evidence/` are raw captured outputs (pane text, journal lines, registry JSON), stored as `.md` only because `planning/` allows just `.md` and `.html`. They are evidence, not documents, and not data the repository reads.

## Who witnesses it

The witness is the fresh reviewer who did not write the code and who reads these files. Nobody who ran
the passes witnesses their own run, and the builder of the pull request that carries this folder does
not either. A capability is `yes` only after that reviewer has read the files named for it below and
agrees they show it.

## The run

- Two throwaway sessions, both unowned, started only for this, each in a folder of its own, label
  t0116-proof: 08e0f8a7-2a46-448c-a911-eb3ae8af0bec (passes 1 to 6) and
  668d67da-ee75-4f5a-aa00-01aedb5667a2 (pass 4). Nothing else was nudged.
- Each pass: `horde wake run -Proof -Target <session id> -Once`, one pass at a time, with unread mail
  left by `wezfleet mail post ... -NoWake` (types nothing). The pane text was read before and after
  with `wezterm cli get-text`.
- A proof pass reads a session's pane only when the session is otherwise ready (idle, mail at least 3
  seconds old; core/Wake.ps1). So for a session that is not idle the waker's own reads were run beside
  the pass (`readstate`: form A, the whole-fleet row, and form B, the one-pane read) and the nudge
  call was made straight at the session (`nudge-direct`: the waker's own nudge function, the identical
  call the watcher makes). Those two helpers are not in the repository; their output is in `evidence/`.
- The body of each mail posted (the marker word it carried) is in `evidence/mail<N>-body.md`.
- A pane's earlier turns stay on screen, so an earlier mail's marker word can appear in a later
  capture. What counts is the typed line, and the typed line is the same one pointer line each time:
  it names the mail id and none of the body.

## Capability to files

| Capability | Result | Files in `evidence/` |
|---|---|---|
| nudge.pointer-only | pass 1: one idle session, one unread mail with marker 7731; one nudge, woken; one pointer line typed, marker absent. Pass 6 typed the same one line, marker 6604 absent | p1-mailid, p1-post, p1-state-before, p1-pane-before, p1-pane-after, p1-stdout, journal-proof.jsonl; p6-post, p6-pane-before, p6-pane-after, p6-stdout |
| state.box | yes read: pass 1 (empty box, nudged, looks +1 blind +0). no read: pass 2 (draft line in the box: no nudge, pane identical, looks +1, the waker's own read says boxEmpty no) | p1-status-before, p1-status-after, p1-stdout; p2-boxtype, p2-state-before, p2-readstate, p2-stdout, p2-pane-before, p2-pane-after, p2-status-after, p2-clear |
| state.turn | no read: pass 1 (nudged only after midTurn no). yes read: pass 3 (inside one 200 second tool call: the waker's own read says midTurn yes and idle no; the pass typed nothing; the pane changed only by running timers) | p3-submit, p3-submit2, p3-state-before, p3-readstate, p3-stdout, p3-status-after, p3-pane-before, p3-pane-after |
| nudge.guarded | pass 2b: box not empty, nudge answers busy `box-not-empty`, nothing typed, pane identical. Pass 3b: mid-turn, answers busy `mid-turn`, nothing typed, pane changed only by timers. A resting session was rung in passes 1 and 6, so the guard does not refuse everybody | p2b-gate, p2b-nudge, p2b-pane-before, p2b-pane-after; p3b-nudge, p3b-pane-after (compare with p3-pane-after) |
| reach.unseen | pass 5 ended the session with /exit; pass 6 resumed it alone (`--resume`, no prompt, no turn), mail posted, the pass rang it once, woken, one pointer line in the new pane. THE ROUTE WAS THE REGISTRY (see below) | p5-exit, p5-registry, p5-state-after; p6-spawn, p6-registry, p6-wezlist, p6-state-before, p6-pane-start, p6-pane-before, p6-pane-after, p6-pane-end, p6-stdout, journal-proof.jsonl |
| state.between-turns | pass 4 (second session): a background SHELL job started and the turn ended; the fleet's row reads betweenTurns yes, idle yes, reason between-turns-background-work; the pass nudged it, woken, journaled "idle by the between-turns rule", one pointer line typed, marker 4415 not typed. A first try with a background AGENT kept the turn open ("Waiting for 1 background agent") and never read yes: on this Claude Code version only a background shell job produces the state | p4-spawn, p4-gate, p4-gate2, p4-gate3, p4-submit (first try, agent), p4-try1-pane, p4-submit2 (second try, shell), p4-mailid, p4-post, mail4-body, p4-state-before, p4-pane-before, p4-pane-after, p4-stdout, p4-journal (holds the earlier passes' lines too) |

Setup and housekeeping files: pass0-gate, pass0-status, passS-gate, passS-spawn, passS-state,
passS-pane (the throwaway started; the shadow watcher fresh before the first pass), `*-gate` (the
founder-idle and free-memory check made before each pass), end-exit, end-state, end-status (the
session ended and the shadow heartbeat still fresh), p4-exit, p4-state-end, p4-pane-end (the pass 4 session ended).
The name of another agent host that the fleet's listings carry is written `<other-host>` in these files.

## What this run does NOT show

- reach.unseen: THE YES COVERS THE REGISTRY ROUTE ONLY (the case after a real restore, where each session's
  SessionStart hook re-registers its pane). The PROCESS route (registry stale) stays an open item, tracked in
  the ledger under T-0116. Detail: the nudge finds a pane from the fleet's registry first and from the
  session's process only when the registry is stale (a session restored and not seen since). Here the
  resumed session's SessionStart hook re-registered its new pane before the pass (p6-registry: pane
  74, lastSeen 15:40:11Z), so the registry route found it ("found by registry" in p6-stdout). The
  process route has NO real-world proof: forcing it would have meant editing the fleet's registry, and
  that was ruled out. Shown as defined (resumed, no turn since, rung) through the registry route. If it
  ever fails in practice, reverting is one word in `wakers/wezfleet/capabilities.json`.
- The fleet's exit helper reported "TEXT LEFT BEHIND ... could not be read" for the two /exit calls
  (p5-exit, end-exit): the pane had already gone, so its box could not be read after the exit. The
  session's own state afterwards (p5-state-after, end-state: reachable unknown, liveness-unknown) and
  the new pane in p6-wezlist are what show the exit.
- state.limit stays unverified: no usage-limit error can be made on demand, and a real one is not
  provoked for a test. A read-only capture of the next real usage-limit stop is armed until
  2026-12-15 (M's ruling); it is the only thing that can move it.
- nudge.guarded closes the gap between the nudge's reading of "idle" and its first key only as far as
  the fleet's own code does: it reads idle once, at the start of the command (see the evidence text).
  That gap was not provoked.
