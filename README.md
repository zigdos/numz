# NUMZ

A terminal spreadsheet for `.xlsx` and `.csv` files, written in Zig. NUMZ
comes from ZDOS and runs on Linux, macOS, Windows, and the BSDs as well.

`numz [file]`

## Features

- Sheets as tabs; number and date formats, merged cells, and frozen panes
  from the file
- Formulas, recalculated after each change; a cycle shows `#REF!`. A
  function NUMZ lacks keeps the value saved in the file, shown in yellow
- Dates and times typed in ISO order (`2026-1-1`, `2026-01-01 14:30`,
  `14:30`) become dates; a formula on a date (`=A1+2`) gives a date
- Saving rewrites only the sheets that changed. CSV keeps its delimiter
  (`,` `;` or tab) and saves the values of the current sheet
- Inserting and deleting rows and columns (refused on sheets with tables or
  pivot tables; defined names, charts, and conditional formats are not
  moved)
- Undo and redo; draws only what changed on the screen

## Keys

| Key | Action |
|---|---|
| Arrows, PgUp, PgDn, Home | move (Ctrl+arrows: to the data edge); Shift selects |
| Typing | a value or `=formula` into the cell; Esc cancels |
| F2 | edit the cell |
| Enter, Tab | take it and move down, right |
| Del | clear the cells |
| Ctrl+C, Ctrl+X, Ctrl+V | copy, cut, paste (formulas move) |
| Ctrl+Z, Ctrl+Y | undo, redo |
| Ctrl+G | go to a cell (`B12`, `Sheet2!A1`) |
| Ctrl+F, F3 | find, find next |
| Ctrl+PgUp, Ctrl+PgDn, F6 | other sheets |
| Ctrl+W | column width |
| Ctrl+S, F12 | save, save as `.xlsx` or `.csv` |
| Ctrl+N, Ctrl+O | new workbook, open |
| Ctrl+Q | quit |
| F1 | the keys |
| Esc, F10 | the menu (Esc: when no selection is to be canceled) |

## Clipboard

Copied cells go to the system clipboard as text, tab-separated, one line per
row: on Windows through the Windows clipboard, in terminals through OSC 52
where allowed. Pasting with the terminal (often Ctrl+Shift+V) fills cells from
that text. Ctrl+V brings back the last NUMZ copy with its formulas; on Windows
it takes the Windows clipboard text when another program changed it.

## Download

Get the latest release from [releases](../../releases) of this repo.

## Building

Needs Zig 0.14.

For this machine, into zig-out/bin/numz:  
`zig build -Doptimize=ReleaseSmall`

For another system, for instance Linux on RISC-V:  
`zig build -Dtarget=riscv64-linux-musl -Doptimize=ReleaseSmall`

The release set (Linux, macOS, Windows for x86-64 and ARM64, Linux for
RISC-V), into zig-out/dist with SHA256SUMS:  
`zig build dist`

For packing, `tar`, `zip`, and `sha256sum` must be installed (on macOS: BSD
`tar` and `shasum`); the version in the file names is the one in
`build.zig.zon`.

On Linux, any distribution runs the static builds. Windows 10 or later is
required, for escape sequences in the console. The BSDs need a native build
(`zig build -Doptimize=ReleaseSmall`), because NUMZ links the C library there
and Zig 0.14 can't cross-compile it.

CJK characters and emoji, which a terminal draws two columns wide, show as `?`.
