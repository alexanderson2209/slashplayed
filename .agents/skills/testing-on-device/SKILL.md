---
name: testing-on-device
description: "Tests Slashplayed in a real game on the owner's iPhone or iPad: installs a test copy that plays scripted touches, starts a game, taps, drags, holds, and pinches, takes screenshots, and puts the normal build back. Use when asked to test, try, or check something on the phone or iPad, or after changing touch input, the on-screen controls, or an in-game addon."
---

# Testing on the phone

`scripts/phone.py` does the work; run it with no arguments for its commands. Run the repo's own tests first
(`addon/test/test.sh`, `shims/appkit/test/test.sh iphone`): they take seconds, and a phone run takes minutes.

It's for an iPhone or iPad with the companion set up and a game installed. The Vision Pro isn't covered.

## Rules

- **It's someone's phone.** Installing or starting closes the game, and the test takes over the screen. Run
  `check` first. If the screen is on or Slashplayed is running, they may be using it: ask, and wait for the answer.
  If it's off, say in chat that you're about to start, and that the phone should be left alone, before you do.
- **One device.** Others may be paired, some of them other people's. `phone.py` uses only the one the companion
  installs on; don't work around it when it refuses.
- **The owner's character is real.** Log in only when asked to test in game, and ask which character if it isn't
  known. Stay somewhere safe, such as an inn. Never sell, delete, mail, trade, spend, accept a bind, or chat. Note
  anything you change (gear, windows, layouts) and put it back.
- **Screenshots are private.** They show other players' names. Look at them; never commit, publish, or attach them
  to a PR. They're in `$TMPDIR/sp-phone`.
- **No passwords.** `type` is logged: it's for slash commands. If the game asks for a sign-in, stop and ask the
  owner to do it.
- **Always finish with `restore`**, also when a test fails. The test copy must not stay on the phone.

## A run

```sh
P=.agents/skills/testing-on-device/scripts/phone.py
$P check
$P install               # builds the companion from this checkout, uncommitted changes included
$P start forever         # in the background: it runs until the game ends
$P shot start            # look at the picture, then use its pixels
$P tap 650 829
$P log gesture           # the app's own log lines
$P restore
```

1. `start` takes about 80 seconds to reach the character screen, and Enter World about 25 more. Take a screenshot
   to see where it is instead of trusting the time. It exits with an error when an install or another `start`
   closes the game: that's expected.
2. Take a screenshot before and after each touch, and open it. A touch that "played" proves only that it was sent.
   Coordinates are the last screenshot's, so take a new one after the phone is folded, unfolded, or turned.
3. Check that the phone is folded or unfolded as the test needs (`check` and `shot` say). On an iPhone Duo the two
   screens have different layouts. Only the owner can change it.
4. For anything else with several fingers, pipe lines to `play`: here, the joystick held while another finger
   turns the camera.

   ```sh
   printf '%s\n' 'down 1 231 750' 'wait 60' 'move 1 231 690' 'wait 300' \
     'down 2 650 450' 'wait 120' 'move 2 750 450' 'wait 60' 'up 2' 'up 1' | $P play
   ```

## When something looks wrong

- **Nothing happened.** See what the finger landed on: `$P log sp:play` names the view that took it. A tip box, a
  tooltip, or an addon's window over the spot is the usual reason; repeat the test on clear ground before calling
  it a bug.
- **The wrong item or button reacted.** The window may have moved under the finger. Compare the two screenshots.
- **The joystick or layout changed how the game looks.** A connected controller, or the joystick's own virtual one,
  can switch the game's layout.
- **`install` fails.** It prints the end of the companion's log. Another companion the owner has open writes the
  same log; ask before closing it.

## Reporting

Say what you saw on the phone, what only the automated tests cover, and what nobody has tried. These touches are
made up: they say nothing about how a real finger feels, the haptics, or speed, so ask the owner about those.
Say that the normal build is back.
