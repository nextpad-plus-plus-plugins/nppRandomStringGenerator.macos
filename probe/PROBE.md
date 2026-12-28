# RsgProbe — in-app test package for nppRandomStringGenerator.macos

Offline engine tests already green: `cmake --build build-rel --target
rsg_test && ./build-rel/rsg_test` → **39 checks, 0 failures** (charset
assembly incl. similar/separator stripping, constraints, C#-parity exclusive
random-length bound, GUID formats N/D/B/P/X/UE, splitLines parity, threaded
bulk/inline/replace, cancel, settings round trip).

## Run (orchestrator only)

1. Install the plugin: `cmake --install build-rel` (dylib only).
2. Install `probe/RsgProbe.dylib` to `plugins/RsgProbe/RsgProbe.dylib`.
3. No manual seeding: the probe OVERWRITES
   `plugins/Config/nppRandomStringGenerator/nppRandomStringGenerator.ini`
   at its first step (length 12, quantity 5, letters+digits only,
   **CloseNoMessage=true so no completion alert/modal ever appears**,
   SaveOnClose=false so probe clicks don't persist).
4. Launch with a keeper tab; wait for
   `/tmp/claude-502/g09b-probe/rsg-probe-done` (~20 s), read `rsg-probe.log`.

Self-driving, drives the real windows: opens Config & Generate from the menu
(title verbatim — the port strips the Windows mnemonics), verifies the seeded
quantity, clicks Generate for each mode in turn — New document (5×12-char
values from the seeded pool, first char a letter, no similar chars), Inline
(fixture 3-liner gains ";"+value per line), Replace ({{REPLACE}} placeholder
swapped, token-free lines untouched), GUID tab (5 D-format v4 GUIDs) — then
Insert GUID at cursor (N radio preselected from QuickGuidFormat, OK inserts
32 lowercase hex). The dialog closes itself after each Generate (upstream
behavior); each mode run reopens it fresh.

## Expected PASS list (30) — validated 2026-12-28, ALL PASS

- 3 menu items present (mnemonics stripped) + seeded ini (4)
- dialog open + quantity prefilled + Generate clicked, ×4 modes (New /
  Inline / Replace / GUID) with radio/tab selection checks (12)
- window closed itself after Generate
- new doc: 5×12 values, pool + begin-letter respected (2)
- inline: first and last line transformed (2)
- replace: placeholder swapped, token-free line untouched (2)
- GUIDs: 5 D-format v4 (1)
- Insert Guid: window open, N preselected, 32-hex inserted, window closed (4)
- dialog reopen checks (2)

## Cleanup

Remove `plugins/RsgProbe/`, `/tmp/claude-502/g09b-probe/rsg-*`, and
`plugins/Config/nppRandomStringGenerator/` (probe-seeded settings).

## Manual checks for the visual pass

Both tabs' full layouts, the quantity red warning above 1,024,000, min/max
validation message, Cancel during a 4,096,000-value run, Reload settings,
occurrences counter while typing a placeholder, About.
