# nppRandomStringGenerator for Nextpad++ (macOS)

Native macOS port of **nppRandomStringGenerator** by Maurice / CMBSolutions
(<https://github.com/cmbsolutions/nppRandomStringGenerator>, MIT). Generate
any number of random passwords/strings or GUIDs — into a new document, the
current document, appended to every line of a datafile, or replacing a
placeholder token per line. Plus "Insert GUID at cursor" with the N/D/B/P/X
and Unreal-Engine `(ID=…)` formats.

The Windows original is C#/WinForms; this port is a from-scratch
ObjC++/AppKit rewrite with a pure-C++ generation engine.

## Usage

Plugins ▸ nppRandomStringGenerator ▸ **Config & Generate**: pick character
classes (numbers / lowercase / uppercase / editable symbol set), constraints
(begin with a letter, no similar characters, no duplicates, no sequential
runs), fixed or random length, quantity, prefix/suffix — or switch to the
GUID's tab. Choose the destination under *Generate to:* and press Generate.
Settings persist in `plugins/Config/nppRandomStringGenerator/
nppRandomStringGenerator.ini` (same keys as the Windows ini).

## Deliberate divergences from the Windows plugin

- Both dialogs are floating windows, not application-modal.
- Random characters come from a CSPRNG (`arc4random`) throughout; upstream
  used `System.Random` seeded once from crypto bytes per worker.
- Inline/Replace preserve the document's own line endings; upstream
  normalized everything to CRLF.
- Generated output arrives in deterministic order across worker threads and
  as a single undo action.
- The constraint retry loops are capped, so a one-character charset with
  "no duplicates" can't hang (upstream looped forever).
- Random length stays `min..max-1` (C# `Random.Next` exclusive upper bound)
  for parity with upstream's actual behavior.
- Settings live in the plugin config folder, not `%LOCALAPPDATA%`; the
  dark-mode checkbox is gone (the host's appearance applies natively).

## Build

```sh
cmake -S . -B build-rel -DCMAKE_BUILD_TYPE=Release
cmake --build build-rel -j8          # universal dylib, macOS 11+
cmake --build build-rel --target rsg_test && ./build-rel/rsg_test
cmake --install build-rel
```
