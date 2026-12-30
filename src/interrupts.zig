//! DMG Interrupt Controller managing IF (0xFF0F), IE (0xFFFF), priority resolution, and vectors.
const std = @import("std");

pub const Interrupt = enum(u3) {
    vblank = 0,
    lcd_stat = 1,
    timer = 2,
    serial = 3,
    joypad = 4,

    pub inline fn mask(self: Interrupt) u8 {
        return @as(u8, 1) << @intFromEnum(self);
    }

    pub inline fn vector(self: Interrupt) u16 {
        return switch (self) {
            .vblank => 0x0040,
            .lcd_stat => 0x0048,
            .timer => 0x0050,
            .serial => 0x0058,
            .joypad => 0x0060,
        };
    }
};

pub const InterruptController = struct {
    if_reg: u8 = 0x00,
    ie_reg: u8 = 0x00,

    pub fn initPostBootDmg() InterruptController {
        return .{ .if_reg = 0x01, .ie_reg = 0x00 };
    }

    pub inline fn readIf(self: InterruptController) u8 {
        return 0xE0 | (self.if_reg & 0x1F);
    }

    pub inline fn writeIf(self: *InterruptController, val: u8) void {
        self.if_reg = val & 0x1F;
    }

    pub inline fn readIe(self: InterruptController) u8 {
        return self.ie_reg;
    }

    pub inline fn writeIe(self: *InterruptController, val: u8) void {
        self.ie_reg = val;
    }

    pub inline fn request(self: *InterruptController, irq: Interrupt) void {
        self.if_reg |= irq.mask();
    }

    pub inline fn acknowledge(self: *InterruptController, irq: Interrupt) void {
        self.if_reg &= ~irq.mask();
    }

    pub inline fn pendingMask(self: InterruptController) u8 {
        return (self.ie_reg & self.if_reg) & 0x1F;
    }

    pub inline fn hasPending(self: InterruptController) bool {
        return self.pendingMask() != 0;
    }

    pub inline fn highestFromMask(mask_bits: u8) ?Interrupt {
        const m = mask_bits & 0x1F;
        if (m == 0) return null;
        const bit: u3 = @intCast(@ctz(m));
        return @enumFromInt(bit);
    }

    pub inline fn highestPending(self: InterruptController) ?Interrupt {
        return highestFromMask(self.pendingMask());
    }
};

test "InterruptController IF upper bits, IE 8-bit retention, and priority order" {
    var ic: InterruptController = .{};
    try std.testing.expectEqual(@as(u8, 0xE0), ic.readIf());

    ic.writeIe(0xFF);
    try std.testing.expectEqual(@as(u8, 0xFF), ic.readIe());

    ic.request(.joypad);
    ic.request(.timer);
    try std.testing.expectEqual(Interrupt.timer, ic.highestPending().?);
    try std.testing.expectEqual(@as(u16, 0x0050), ic.highestPending().?.vector());

    ic.request(.vblank);
    try std.testing.expectEqual(Interrupt.vblank, ic.highestPending().?);
    ic.acknowledge(.vblank);
    try std.testing.expectEqual(Interrupt.timer, ic.highestPending().?);
    ic.acknowledge(.timer);
    try std.testing.expectEqual(Interrupt.joypad, ic.highestPending().?);
}
