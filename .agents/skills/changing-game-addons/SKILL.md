---
name: changing-game-addons
description: "Changes or adds one of Slashplayed's in-game WoW addons (SPHover, SPKeyboard, SPMovie, SPTouchBars) and what they tell the app through the pixel strip. Use when working in addon/, on touch buttons, bag or item actions, spell bars, or the on-screen keyboard's focus, or when the app needs to know something only the game knows."
---

# Changing an in-game addon

The addons are in `addon/`, their tests in `addon/test/`. Read the addon's header comment first, and
`docs/internals/shims.md` for what the app does with what it sends.

| Addon | Where | Job |
|---|---|---|
| `SPHover` | headset | look highlights |
| `SPKeyboard` | iPad, iPhone | the focused text box, and what's under a finger |
| `SPMovie` | all | a tap opens a cinematic's skip dialog |
| `SPTouchBars` | iPad, iPhone, Forever only | spell, item, and utility buttons |

## What the game allows

- **Combat locks protected frames.** In combat an addon can't show, hide, move, or re-aim a secure button. Check
  `InCombatLockdown()`, and catch up on `PLAYER_REGEN_ENABLED`. What has to change in combat goes in a secure
  snippet.
- **Casting and using items need a real press on a secure button.** Ordinary Lua can't do it for the player.
- **Values can be secret and frames forbidden.** Check `issecretvalue` before comparing, adding, or printing, and
  `IsForbidden()` before asking a frame anything.
- **Games differ.** All but `SPTouchBars` run in every flavor, so check that a function exists before calling it.
  The language is Lua 5.1.
- **No Blizzard code.** Read the game's UI source to learn how it behaves, outside the repo. Write our own.

## Traps we've hit

- **Windows move under a finger.** A bag addon may resize as an item is touched, so the click lands on another item.
  Act on the item that was touched, not on what's there now, and do nothing when unsure.
- **Other addons hide the whole UI.** A frame parented to `UIParent` goes with it. One that must survive has no
  parent, and takes its scale from itself.
- **Players use other bags and bars.** Hook what those addons share with the game's own (`GetBagID` on an item
  button), not one window's name.
- **Wheel doesn't mean scrolling.** The minimap and world map zoom with it.
- **A tooltip's mouse hint isn't a button.** Touch needs one of its own.
- **Touch and controller layouts stay separate.** Never change the player's controller layout, or save a setting
  that does, without asking them in the game. Hide touch buttons while a controller is in use. The on-screen
  joystick is a virtual controller, so "a gamepad is connected" doesn't mean the player is holding one.
- **Leave room.** The app draws the joystick and key buttons over the game, where the addon can't see them.

## Telling the app something

An addon's only way out is pixels: a strip three pixels high along the bottom of the screen, cropped from view.
`SPHover.lua` describes the format, `shims/appkit/sphoverstrip.h` decodes it, and `sphover.m` passes it on.

- Change both sides together. Add bytes at the end, at a fixed place, so that older readers still work.
- A missing strip is normal (login and character screens, loading). Say what the app does then.
- The answer comes a few frames late. Send enough for the app to tell which touch it belongs to.
- Never send text the player typed, or anyone's name.

## Check

1. Add a case to the addon's test for each behavior you change, and for the trap that caused a bug. The mocks refuse
   what the game refuses in combat; a new kind of refusal goes in the mock too.
2. `addon/test/test.sh`. CI runs it with Lua 5.1, so avoid newer syntax. If the app's side changed, also
   `shims/appkit/test/test.sh iphone` and `ipad`, and `shims/build.sh ios` and `xros`.
3. Try it in a game with the `testing-on-device` skill. Mocks don't show overlap, reach, or another addon's habits.
4. Player-facing changes go in `CHANGELOG.md` and `docs/guide.md`, how it works in `docs/internals/shims.md`.

A new addon is also listed in many places, such as the TOC tests, the bundle script, and the device kit:
`git grep -l SPMovie` finds them. Its TOC needs every flavor's Interface number (`apps/client/flavors.plist`).
