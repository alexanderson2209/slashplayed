---
name: porting-from-forks
description: "Compares Slashplayed with a fork or a similar project, and brings a feature over with its license respected. Use when asked what another project does better, what's missing compared with it, or to port, borrow, or copy a feature from a fork or another repo."
---

# Bringing in a feature from another project

## 1. Read the license before the code

Clone into the scratchpad, never into this repo, and don't run anything from it. Read its `LICENSE`, and the header
of each file you might use: a project can carry files under other terms. This repo is MIT.

| Theirs | What we may do |
|---|---|
| MIT, BSD, ISC | Port the code. Keep its copyright and license notice, and say in the file where it came from. |
| Apache-2.0, MPL-2.0 | Ask the owner first: both bring conditions with them. |
| GPL, AGPL, LGPL | Take ideas only. Copy, translate, or paraphrase no code. |
| None, or unclear | The same as GPL: no license means no permission. |

Two projects so far: Slashplayed Enhanced is an MIT fork of this one, so its code could be ported
(`SPTouchBars.lua`'s header credits it). ForeverGo is GPL-3.0, so its features were written from scratch. Check
again each time: a license can change.

**Ideas only** means writing down what the feature does for the player, in your own words, then designing it from
that and this repo's code. Don't keep their file open while writing, and don't reuse their names, constants, or
structure. If the code can't be separated from theirs, stop and tell the owner.

An asset (an icon, a font, a sound) has its own license. Nothing of Blizzard's comes in, whoever has it in their repo.

## 2. Compare

Read the code, not only the README: features are often half done or already here under another name. Check the
branches too (`git branch -a`), since ours may be waiting in one. For each difference, tell the owner:

- what the player can do with it, and whether we have it;
- which games and devices it works on;
- what it would cost, and what it might break here.

End with what you'd bring over and what you'd leave, and why. Then stop: a question about differences isn't a request
to port.

## 3. Port one feature at a time

1. Branch off `main`, unless the owner is working on another branch.
2. Read the page in `docs/internals/` for the part it touches, and find what here already does some of the job.
3. Fit it to this repo: the `sp`/`SP_` prefix, comments that say why, and no settings or layers it doesn't need. Leave
   out what we have already.
4. Keep what works today working. New input or layout behavior gets a way to turn it off, and mustn't change the
   player's existing layout.
5. Bring its tests, or write them. Include the cases their version gets wrong.
6. Try it with the `testing-on-device` skill on the device the owner plays on. Our fork's layout suited another
   screen, and only a real game showed it.
7. Update `CHANGELOG.md`, `docs/guide.md`, and the internals page. Name the source and its license in the commit.

Commit, push, and open PRs only when asked, and say which remote and branch.
