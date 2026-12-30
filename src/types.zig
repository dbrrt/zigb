//! Core hardware constants and timing types for the Nintendo Game Boy (DMG-01).
const std = @import("std");

pub const version = "0.1.0";

/// Master DMG clock frequency in T-cycles (dots) per second (4.194304 MHz).
pub const master_clock_hz: u32 = 4_194_304;

/// Machine cycle frequency in M-cycles per second (1.048576 MHz).
pub const machine_clock_hz: u32 = master_clock_hz / 4;

/// Number of T-cycles per M-cycle on DMG.
pub const t_cycles_per_m_cycle: u32 = 4;

/// LCD visible dimensions and scanline parameters.
pub const lcd_width: usize = 160;
pub const lcd_height: usize = 144;
pub const lcd_pixels: usize = lcd_width * lcd_height;
pub const dots_per_scanline: u32 = 456;
pub const visible_scanlines: u32 = 144;
pub const vblank_scanlines: u32 = 10;
pub const total_scanlines: u32 = visible_scanlines + vblank_scanlines; // 154
pub const dots_per_frame: u32 = dots_per_scanline * total_scanlines; // 70,224
pub const m_cycles_per_frame: u32 = dots_per_frame / t_cycles_per_m_cycle; // 17,556

/// Approximate DMG refresh rate (~59.727500569606 Hz).
pub const frame_rate_hz: f64 = @as(f64, @floatFromInt(master_clock_hz)) / @as(f64, @floatFromInt(dots_per_frame));

/// 2-bit DMG shade value (0 = lightest, 3 = darkest).
pub const Shade = u2;

/// Convert M-cycles to T-cycles.
pub inline fn mToTCycles(m_cycles: u32) u32 {
    return m_cycles * t_cycles_per_m_cycle;
}

/// Convert T-cycles to whole M-cycles.
pub inline fn tToMCycles(t_cycles: u32) u32 {
    return t_cycles / t_cycles_per_m_cycle;
}

test "DMG hardware timing and LCD invariants" {
    try std.testing.expectEqual(@as(u32, 1_048_576), machine_clock_hz);
    try std.testing.expectEqual(@as(u32, 154), total_scanlines);
    try std.testing.expectEqual(@as(u32, 70_224), dots_per_frame);
    try std.testing.expectEqual(@as(u32, 17_556), m_cycles_per_frame);
    try std.testing.expectEqual(@as(usize, 23_040), lcd_pixels);
    try std.testing.expectApproxEqAbs(@as(f64, 59.7275), frame_rate_hz, 0.0001);
    try std.testing.expectEqual(@as(u32, 16), mToTCycles(4));
    try std.testing.expectEqual(@as(u32, 4), tToMCycles(16));
}
