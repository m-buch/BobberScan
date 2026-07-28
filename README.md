# BobberScan

Camera-based bobber scanner addon for fishing in WoW 1.12.1. Sweeps the view in rows after you
cast and stops when a fishing bobber lands under your cursor.

## Install

Drop the folder into `Interface/AddOns/`.

## Use

Equip a fishing pole. A small box appears near the top of the screen; put
your cursor inside it and it turns green. Look roughly toward the horizon, zoomed in either all the way or close to all the way.

Cast fishing, which will automatically begin a scan until the bobber is found.


## Aiming the scan

The first scan saves your camera position and every later scan returns to
it. To pick a new one: move the cursor out of the box, aim the camera
where you want, then move back in. The next scan starts from there.

## Commands

- `/bobberreset` — use this if somehow your camera CVars are not restored properly. This addon modifies them to scan properly.

## Notes

The Camera API functions in 1.12.1 are fairly limited.

Uses saved view slot 5 and overwrites it permanently. Change `VIEW_SLOT`
if you use that one.

Temporarily changes `cameraPitchMoveSpeed` and `cameraYawMoveSpeed` while
scanning and restores them after, including on logout. If they ever get
stuck, `/bobberreset` puts them back to 90 and 180.

Non-English clients need `BOBBER_NAME` changed to the local name for the
fishing bobber.