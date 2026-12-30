<!--
Sync Impact Report
- Version change: template → 1.0.0
- Added principles:
  - I. Modular Hardware Architecture
  - II. Hardware & Timing Accuracy
  - III. Test-First & Hardware ROM Verification (NON-NEGOTIABLE)
  - IV. Idiomatic, Explicit Zig
  - V. Simplicity, Observability & Incremental Delivery
- Added sections:
  - Technical Stack & Constraints
  - Development Workflow & Quality Gates
- Removed sections: None
- Follow-up TODOs: None
-->
# zigb Constitution

## Core Principles

### I. Modular Hardware Architecture
Core Game Boy subsystems (SM83 CPU, MMU/Bus, PPU, APU, Timer, Joypad, Interrupt Controller, and
Cartridge/MBC mappers) MUST be implemented as decoupled, deterministic Zig modules with zero direct
dependency on windowing, audio output, or OS I/O libraries. Host platform frontends (rendering,
audio sink, input polling, CLI) MUST interact with the emulator core strictly through explicit frame,
cycle, framebuffer, audio buffer, and input interfaces so the core can run headlessly in tests and
tooling.

### II. Hardware & Timing Accuracy
Emulation MUST be driven by deterministic cycle-accurate or M-cycle/T-cycle stepping derived from
the Game Boy `4.194304 MHz` master clock rather than untimed scanline approximations where hardware
timing is software-observable. Implementation MUST target original Game Boy (DMG-01) hardware
behavior first as a complete, accurate baseline before introducing optional Game Boy Color (CGB) or
Super Game Boy extensions.

### III. Test-First & Hardware ROM Verification (NON-NEGOTIABLE)
Every subsystem, memory map region, and CPU instruction group MUST be accompanied by automated unit
tests executed via `zig build test` written before or alongside implementation. Behavioral accuracy
MUST be continuously verified through headless test harnesses running established community hardware
test ROM suites (such as Blargg's `cpu_instrs` and `instr_timing`, Mooneye Test Suite, and
`dmg-acid2`). Once a test suite passes, regressions MUST block completion of subsequent changes.

### IV. Idiomatic, Explicit Zig
All code MUST target the project's Zig toolchain (`0.16.0`) using `build.zig` as the single source
of build and test orchestration. Any dynamic memory allocation MUST accept an explicit
`std.mem.Allocator`, and the per-cycle / per-frame emulation hot path MUST perform zero heap
allocations. Fixed-width integer types (`u8`, `u16`, `u4`, `packed struct`) MUST be used to model
hardware registers and bus widths clearly; `comptime` generation SHOULD be used where it eliminates
error-prone opcode boilerplate without obscuring control flow or debugging.

### V. Simplicity, Observability & Incremental Delivery
Development MUST proceed in small, independently verifiable milestones (cartridge header & ROM
loading → CPU & memory bus → serial output & timers/interrupts → PPU scanline/FIFO rendering →
joypad & MBC mappers → APU channels → host frontend). The emulator core MUST expose deterministic
inspection hooks (CPU register snapshots, memory reads free of unintended side effects, serial link
output capture, and optional instruction tracing) so defects can be diagnosed headlessly.

## Technical Stack & Constraints

- **Language & Build System**: Zig `0.16.0` built and tested exclusively via `zig build` and
  `zig build test` without external build wrappers.
- **Target Hardware Scope**: Nintendo Game Boy (DMG-01) primary target; cross-platform host execution
  on macOS, Linux, and Windows.
- **Repository & Asset Hygiene**: Feature specifications under `/specs/` MUST remain excluded from
  the Git working tree via `.gitignore`. Proprietary Nintendo boot ROMs and copyrighted commercial
  ROM images MUST NOT be committed to the repository; automated tests MUST rely on synthetic byte
  sequences or redistributable open-source test ROMs.

## Development Workflow & Quality Gates

- **Spec-Driven Workflow**: Every feature MUST progress through Spec Kit phases (`specify` → `plan`
  → `tasks` → `implement`) with artifacts stored locally under `specs/<feature>/`.
- **Compile & Test Gate**: Every completed task MUST compile cleanly via `zig build` and pass all
  unit and integration suites via `zig build test`.
- **Accuracy Gate**: Hardware behavior assumptions MUST cite authoritative technical references
  (e.g., Pan Docs, GBCTR) in plans/research when implementing subtle timing, flag, or PPU edge cases.

## Governance

This constitution supersedes ad-hoc conventions across specifications, implementation plans, tasks,
and code reviews for `zigb`. Amendments require updating `.specify/memory/constitution.md` with a
documented rationale and incrementing the semantic version:

- **MAJOR**: Removal or backward-incompatible redefinition of an existing core principle or
  governance rule.
- **MINOR**: Addition of a new principle or section, or materially expanded technical constraints.
- **PATCH**: Wording clarifications, formatting fixes, or non-semantic refinements.

All specifications, plans, and task lists generated by Spec Kit workflows MUST verify alignment with
these principles before implementation begins.

**Version**: 1.0.0 | **Ratified**: 2026-12-30 | **Last Amended**: 2026-12-30
