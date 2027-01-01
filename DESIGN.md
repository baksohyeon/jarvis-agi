# Jarvis screen design

Read this before changing `bin/hologram.swift`. To change a rule here, get the owner's word first, then edit this file, then the code.

## What the owner decided
- Apple's Human Interface Guidelines are the standard: https://developer.apple.com/design/human-interface-guidelines/materials (add `.md` to read a page as text).
- The glass is clear Liquid Glass that shows and bends what is behind it. It must feel like glass and refracted light.
- The glass behaves like real glass. It does not read the screen, and it never switches between a light look and a dark look. A part that sits half over white and half over black differs exactly where the backdrop differs. (2026-12-30: a backdrop sensor and a frosted redesign were built and thrown away. The light look over bright pages was put back once that afternoon and the owner had it removed within minutes. Do not bring it back.)
- Text is white in dark mode. The look follows the Mac's light or dark appearance and nothing else.
- Buttons and the input box share one recipe: clear glass over a 24% fill (`Look.veil`), dark, or white when macOS is in light appearance. The caption and cards are clear glass with a bare rim that bends what is behind it, around a frosted middle that keeps the words readable (`Pane(reading: true)`). On 2027-01-01 the owner rejected the earlier regular glass over dark mist as a black plate; this recipe comes from the private edition's `liquid-glass-rounds`.
- The caption shows the spoken English line emphasised (19 pt, accent colour) and the Korean line under it as a subtitle (17 pt).
- No opaque black or grey backing. Parts never overlap. Bar and button text is not small.
- The input button opens the input box; a second press closes it and keeps the draft.

## Tokens
Every size on the screen has a name in `enum Look` in `bin/hologram.swift`. Use the names. A test fails if a font size, corner radius or the veil strength is written as a bare number.

| Kind | Names and values |
|---|---|
| Text sizes | `speech` 19 (caption English, approval title), `large` 17, `choice` 16 (approve and deny), `chat` 14.5 (history bubbles), `body` 14 (cards), `small` 13, `tiny` 12, `date` 11.5, `name` 11 (bar labels, speaker and time), `icon` 18. These are the first sizes; a tidy to five sizes was tried on 2026-12-30 and the owner had it undone. |
| Corners | `cardCorner` 24, `speechCorner` 26, `keyCorner` 20, `bubbleCorner` 15, `fieldCorner` 21, `statusCorner` 27 |
| Sizes | bar button `keyWide` 68 by `keyTall` 54, `statusWide` 86, `choiceTall` 46, `panelWide` 460, `speechWide` 560, `inset` 22 |
| Colours | `ink` (text), `glow` (accent), `veil` (the fill, strength `Look.veil` 0.24) |

The typeface is the system one (SF Pro, Apple SD Gothic Neo for Korean). Motion respects Reduce Motion.

## Known trade-off
Over a plain white page, white text on this glass measures about 3:1 (caption 2.9, button labels 3.1, typed text 2.8); Apple's minimum is 4.5:1. Over photos and dark screens it is 5.9:1 or more. A stronger fill reaches 4.5:1 but turns the glass into a flat grey plate, and the owner chose the glass.

## Before you say a screen change is done
Photograph the real hologram over a bright and a dark backdrop and look at it. Show the owner one before and after pair of the one thing that changed.

Tools: `test/render_ui.py SCENE.json OUT.png` draws off screen (layout only, no real glass); `test/render_ui.py --press` clicks the buttons off screen.
