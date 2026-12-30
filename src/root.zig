//! zigb — Cycle-accurate Nintendo Game Boy (DMG-01) emulator library.
const std = @import("std");

pub const types = @import("types.zig");
pub const cpu_registers = @import("cpu/registers.zig");
pub const cpu = @import("cpu/cpu.zig");
pub const cartridge_header = @import("cartridge/header.zig");
pub const cartridge = @import("cartridge/cartridge.zig");
pub const bus = @import("bus/bus.zig");
pub const interrupts = @import("interrupts.zig");
pub const serial = @import("io/serial.zig");
pub const timer = @import("io/timer.zig");
pub const joypad = @import("io/joypad.zig");
pub const dma = @import("io/dma.zig");
pub const ppu_registers = @import("ppu/registers.zig");
pub const ppu = @import("ppu/ppu.zig");
pub const gb = @import("gb.zig");
pub const version = types.version;

pub fn writeBanner(writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.print("zigb {s} - Nintendo Game Boy (DMG-01) Emulator\n", .{version});
}

test {
    std.testing.refAllDecls(@This());
}
