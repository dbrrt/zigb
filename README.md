<div align="center">

# zigb

**A Nintendo Game Boy (DMG-01) emulator written in pure Zig.**

[![Zig 0.16.0](https://img.shields.io/badge/Zig-0.16.0-f7a41d?logo=zig&logoColor=white)](https://ziglang.org/)
[![Platform](https://img.shields.io/badge/platform-macOS%20%7C%20Linux-blue)](#quick-start)
[![Dependencies](https://img.shields.io/badge/dependencies-zero-success)](#features)

[Quick start](#quick-start) · [Features](#features) · [Controls](#controls) · [Usage](#usage) · [Development](#development)

</div>

---

`zigb` is a cycle-stepped Nintendo Game Boy (`DMG-01`) emulator with a strictly headless core library (`std` only) and a lightweight native desktop frontend for **macOS** (AppKit) and **Linux** (GTK 4).

## Quick start

Requires **[Zig 0.16.0](https://ziglang.org/download/)** and **[just](https://github.com/casey/just)** (optional). On Linux, GTK 4 (`libgtk-4.so.1`) is loaded dynamically at runtime—no `-dev` headers or `pkg-config` packages are required to build.

```sh
# Open the native 640x576 window running the built-in playable DMG demo
just dev

# Open a Game Boy cartridge directly in the window
just dev path/to/game.gb
```

Once the window is open, hover near the top edge (or press `Esc`) to reveal the menu bar and switch cartridges at any time via **File → Open ROM…** or return to the built-in demo via **File → Run Demo**.

Without `just`:

```sh
zig build -Doptimize=ReleaseFast run -- window
```

## Features

- **Sharp SM83 CPU** — Full base and `0xCB`-prefixed instruction set clocked at 4.194304 MHz (M-cycle accurate), including delayed `EI`, the DMG `HALT` bug, and 5-M-cycle interrupt dispatch.
- **DMG PPU & LCD** — 456-dot × 154-line scanline state machine (Modes 2 → 3 → 0 → 1), Background, Window (`WY`/`WX-7` with internal line counter), 8×8 & 8×16 OAM sprites (10/scanline, DMG X-coordinate & OAM priority, flips, `OBP0`/`OBP1`), variable Mode 3 penalties, Mode 2/3 OAM & VRAM bus locking, rising-edge `STAT` IRQ line, and DMG `STAT`-write quirk.
- **Cartridges & Mappers** — Header parser and checksum verifier (`0x0100..0x014F`) with `ROM ONLY`, `MBC1`, `MBC2`, `MBC3` (including RTC registers & latching), and `MBC5` support, plus optional 256-byte DMG boot ROM overlay (`0xFF50`).
- **Timers, DMA & I/O** — 16-bit falling-edge `DIV`/`TIMA` timer with `TAC` glitch behavior, active-low `JOYP` (`0xFF00`) button matrix, 160-M-cycle OAM DMA (`0xFF46`), and 8192 Hz Serial Link Port (`SB`/`SC`) with output capture for test ROMs.
- **Native macOS & Linux Windowing** — Direct Objective-C runtime / AppKit window on macOS and runtime `dlopen` GTK 4 (`libgtk-4.so.1`) window on Linux, 4× nearest-neighbor upscaling (`160×144` → `640×576`) in the classic olive-green DMG palette, and 59.7275 Hz frame pacing.
- **Embeddable Core** — `src/root.zig` has zero libc or OS windowing dependencies and can be imported into any Zig target.

## Controls

| Game Boy | Keyboard |
| :--- | :--- |
| **D-Pad** | Arrow keys (`↑` `↓` `←` `→`) |
| **A** | `X` |
| **B** | `Z` or `C` |
| **Start** | `Return` (`Enter`) |
| **Select** | `Backspace` (`Delete`) or `Right Shift` |
| **Menu bar** | `Esc` (or hover near the top edge of the window) |

## Usage

```text
Usage:
  zigb window [rom.gb]                 Open native window (runs built-in demo if no ROM given)
  zigb run <rom.gb> [options]          Run a cartridge headlessly or in a window
  zigb info <rom.gb>                   Inspect cartridge header and checksums
  zigb --version, -V                   Print version
  zigb --help, -h                      Show this help

Options:
  --window, -w                         Display output in a native 640x576 window
  --frames, -f <N>                     Stop after N frames (default: 60 headless)
```

### Examples

```sh
# Inspect a cartridge header, mapper type, sizes, and checksums
zig build run -- info path/to/rom.gb

# Run a test ROM headlessly for 300 frames and print captured serial output
zig build run -- run path/to/cpu_instrs.gb --frames 300

# Run a ROM in the native window
zig build -Doptimize=ReleaseFast run -- run path/to/rom.gb --window
```

## Development

| Recipe | Description |
| :--- | :--- |
| `just dev [rom.gb]` | Build (`ReleaseFast`) and open the native Game Boy window |
| `just build` | Build debug binary into `zig-out/bin/zigb` |
| `just release` | Build optimized release binary into `zig-out/bin/zigb` |
| `just test` | Run all library and CLI unit & integration tests |
| `just fmt` | Format all Zig source files |
| `just fmt-check` | Verify formatting without modifying files |
| `just clean` | Remove `.zig-cache` and `zig-out` |

### Project layout

```text
src/
├── root.zig            # Headless library entry point (std only)
├── gb.zig              # Top-level GameBoy orchestrator & built-in DMG demo ROM
├── main.zig            # CLI entry point & windowed session loop
├── cpu/                # Sharp SM83 registers & instruction execution
├── ppu/                # DMG PPU timing, palettes, scanline renderer & STAT IRQs
├── bus/                # 16-bit memory map, Boot ROM overlay & VRAM/OAM locking
├── cartridge/          # Header parser & ROM ONLY / MBC1 / MBC2 / MBC3 / MBC5 mappers
├── io/                 # DIV/TIMA timer, JOYP matrix, OAM DMA & Serial link port
└── host/               # Native window backends (macOS AppKit & Linux GTK 4 via dlopen)
```
