//! DMG Joypad matrix (JOYP / P1 at 0xFF00) with active-low multiplexing and falling-edge IRQ.
const std = @import("std");
const InterruptController = @import("../interrupts.zig").InterruptController;

pub const Button = enum {
    right,
    left,
    up,
    down,
    a,
    b,
    select,
    start,
};

pub const Joypad = struct {
    select_bits: u8 = 0x30, // bits 5 (P15 action) and 4 (P14 dpad), active-low
    dpad_pressed: u4 = 0, // 1 = pressed: bit0=Right, bit1=Left, bit2=Up, bit3=Down
    action_pressed: u4 = 0, // 1 = pressed: bit0=A, bit1=B, bit2=Select, bit3=Start

    inline fn lowNibble(self: *const Joypad) u4 {
        var low: u4 = 0xF;
        if ((self.select_bits & 0x10) == 0) {
            low &= ~self.dpad_pressed;
        }
        if ((self.select_bits & 0x20) == 0) {
            low &= ~self.action_pressed;
        }
        return low;
    }

    pub fn read(self: *const Joypad) u8 {
        return 0xC0 | (self.select_bits & 0x30) | @as(u8, self.lowNibble());
    }

    pub fn write(self: *Joypad, val: u8, interrupts: *InterruptController) void {
        const prev_low = self.lowNibble();
        self.select_bits = val & 0x30;
        const next_low = self.lowNibble();
        if ((prev_low & ~next_low) != 0) {
            interrupts.request(.joypad);
        }
    }

    pub fn setButton(self: *Joypad, btn: Button, pressed: bool, interrupts: *InterruptController) void {
        const prev_low = self.lowNibble();
        switch (btn) {
            .right, .left, .up, .down => {
                const bit: u2 = switch (btn) {
                    .right => 0,
                    .left => 1,
                    .up => 2,
                    .down => 3,
                    else => unreachable,
                };
                const mask = @as(u4, 1) << bit;
                if (pressed) self.dpad_pressed |= mask else self.dpad_pressed &= ~mask;
            },
            .a, .b, .select, .start => {
                const bit: u2 = switch (btn) {
                    .a => 0,
                    .b => 1,
                    .select => 2,
                    .start => 3,
                    else => unreachable,
                };
                const mask = @as(u4, 1) << bit;
                if (pressed) self.action_pressed |= mask else self.action_pressed &= ~mask;
            },
        }
        const next_low = self.lowNibble();
        if ((prev_low & ~next_low) != 0) {
            interrupts.request(.joypad);
        }
    }
};

test "Joypad multiplexes P14/P15 active-low lines and triggers Joypad IRQ on falling edges" {
    var ic: InterruptController = .{};
    var jp: Joypad = .{};

    // Unselected: 0xFF
    try std.testing.expectEqual(@as(u8, 0xFF), jp.read());

    // Select action buttons (P15 = 0 -> write 0x10)
    jp.write(0x10, &ic);
    try std.testing.expectEqual(@as(u8, 0xDF), jp.read());

    // Press Start (bit 3) -> line 3 drops 1 -> 0 => 0xD7 and Joypad IRQ requested!
    jp.setButton(.start, true, &ic);
    try std.testing.expectEqual(@as(u8, 0xD7), jp.read());
    try std.testing.expect((ic.if_reg & 0x10) != 0);

    // Switch to direction buttons (P14 = 0 -> write 0x20): Start not visible on P14
    ic.acknowledge(.joypad);
    jp.write(0x20, &ic);
    try std.testing.expectEqual(@as(u8, 0xEF), jp.read());
    try std.testing.expectEqual(@as(u8, 0), ic.if_reg & 0x10);

    // Switching back to P15 while Start is still held creates a falling edge -> IRQ!
    jp.write(0x10, &ic);
    try std.testing.expect((ic.if_reg & 0x10) != 0);
}
