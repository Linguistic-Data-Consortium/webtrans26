# Notes for Claude Code sessions

**Read [ARCHITECTURE.md](ARCHITECTURE.md) before touching the annotation tool.**
It covers how a transcript is stored (the annotation log), the two projections
built from it, how the client folds and edits it, and the traps that have cost
real debugging time — a store mirror that lags, two keymaps that share keys, iid
arithmetic that several call sites depend on.

Verifying work here:

    bundle exec ruby script/transcription_auto.rb   # needs bin/repl on :3001
    bundle exec ruby script/session_expiry_auto.rb  # saves across an ended session
    bin/rails test
    npx vitest run
    bin/rails test:system

The browser harness is the one that matters for anything touching the editor —
it drives real gestures and then checks the annotation log the client wrote.
Read its pass/fail line, not just the tail of its output.

If you change the client's write path, prove the messages didn't move: run the
same gestures with and without your change and diff the annotations
(message, iid, value, docid, begr/endr, begi/endi, last_iid). The log is the
record; everything else is rebuilt from it.

`bin/rails test:system` intermittently errors in the layout's `vite_javascript_tag`
when the suite runs slowly. It passes on a re-run and is unrelated to whatever
you changed.

## This repository is public

Nothing in it may name the unpublished applications it shares code with. That
includes documentation, comments and commit messages, and it holds even when
one of them is the actual evidence for a claim: a reader outside the
organisation has no idea what those names are, so citing one either puzzles
them or hands them an internal project name for nothing. Make the claim on its
own terms instead.

The test is whether a reader with nothing but this repository could resolve
the name. If not, it does not belong here — which is also why this page does
not list the names: a file explaining which words to avoid, by listing them,
discloses exactly what it is trying to protect.

The pre-publication scanner does not catch this — it greps for hostnames,
buckets, AWS identities, keys and developer paths, not for sibling app names.
Nor should any comment here cite a path outside this repository: the same
reasoning applies, and a reader cannot follow it.

**Its history is published, so don't rewrite it.** The first two commits are on
`origin/master`; an amend or a squash of anything at or below them means a force
push over what people have already cloned. New work is new commits, however
small.
