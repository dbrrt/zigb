//! Sharp SM83 (Game Boy CPU) register file and flag register definitions.
const std = @import("std");

/// SM83 Flags register (`F`), bits 7..4 = Z, N, H, C; bits 3..0 hardwired to 0.
pub const Flags = packed struct(u8) {
    _pad: u4 = 0,
    c: bool = false, // Carry (bit 4)
    h: bool = false, // Half-carry (bit 5)
    n: bool = false, // Subtract (bit 6)
    z: bool = false, // Zero (bit 7)

    pub inline fn toByte(self: Flags) u8 {
        return @as(u8, @bitCast(self)) & 0xF0;
    }

    pub inline fn fromByte(byte: u8) Flags {
        var f: Flags = @bitCast(byte & 0xF0);
        f._pad = 0;
        return f;
    }
};

pub const Reg8 = enum(u3) {
    b = 0,
    c = 1,
    d = 2,
    e = 3,
    h = 4,
    l = 5,
    hl_ind = 6,
    a = 7,
};

pub const Reg16 = enum(u2) {
    bc = 0,
    de = 1,
    hl = 2,
    sp = 3,
};

pub const Reg16Stack = enum(u2) {
    bc = 0,
    de = 1,
    hl = 2,
    af = 3,
};

pub const Condition = enum(u2) {
    nz = 0,
    z = 1,
    nc = 2,
    c = 3,
};

pub const Registers = struct {
    a: u8 = 0,
    f: Flags = .{},
    b: u8 = 0,
    c: u8 = 0,
    d: u8 = 0,
    e: u8 = 0,
    h: u8 = 0,
    l: u8 = 0,
    sp: u16 = 0,
    pc: u16 = 0,

    /// Power-on state when executing from the 256-byte DMG boot ROM at 0x0000.
    pub fn initBootRom() Registers {
        return .{};
    }

    /// Standard DMG-01 register state immediately after the boot ROM hands off to 0x0100.
    pub fn initPostBootDmg() Registers {
        var regs: Registers = .{
            .a = 0x01,
            .b = 0x00,
            .c = 0x13,
            .d = 0x00,
            .e = 0xD8,
            .h = 0x01,
            .l = 0x4D,
            .sp = 0xFFFE,
            .pc = 0x0100,
        };
        regs.f = Flags.fromByte(0xB0);
        return regs;
    }

    pub inline fn af(self: Registers) u16 {
        return (@as(u16, self.a) << 8) | @as(u16, self.f.toByte());
    }

    pub inline fn setAf(self: *Registers, val: u16) void {
        self.a = @truncate(val >> 8);
        self.f = Flags.fromByte(@truncate(val));
    }

    pub inline fn bc(self: Registers) u16 {
        return (@as(u16, self.b) << 8) | @as(u16, self.c);
    }

    pub inline fn setBc(self: *Registers, val: u16) void {
        self.b = @truncate(val >> 8);
        self.c = @truncate(val);
    }

    pub inline fn de(self: Registers) u16 {
        return (@as(u16, self.d) << 8) | @as(u16, self.e);
    }

    pub inline fn setDe(self: *Registers, val: u16) void {
        self.d = @truncate(val >> 8);
        self.e = @truncate(val);
    }

    pub inline fn hl(self: Registers) u16 {
        return (@as(u16, self.h) << 8) | @as(u16, self.l);
    }

    pub inline fn setHl(self: *Registers, val: u16) void {
        self.h = @truncate(val >> 8);
        self.l = @truncate(val);
    }

    pub inline fn hlInc(self: *Registers) u16 {
        const cur = self.hl();
        self.setHl(cur +% 1);
        return cur;
    }

    pub inline fn hlDec(self: *Registers) u16 {
        const cur = self.hl();
        self.setHl(cur -% 1);
        return cur;
    }

    pub inline fn get16(self: Registers, reg: Reg16) u16 {
        return switch (reg) {
            .bc => self.bc(),
            .de => self.de(),
            .hl => self.hl(),
            .sp => self.sp,
        };
    }

    pub inline fn set16(self: *Registers, reg: Reg16, val: u16) void {
        switch (reg) {
            .bc => self.setBc(val),
            .de => self.setDe(val),
            .hl => self.setHl(val),
            .sp => self.sp = val,
        }
    }

    pub inline fn get16Stack(self: Registers, reg: Reg16Stack) u16 {
        return switch (reg) {
            .bc => self.bc(),
            .de => self.de(),
            .hl => self.hl(),
            .af => self.af(),
        };
    }

    pub inline fn set16Stack(self: *Registers, reg: Reg16Stack, val: u16) void {
        switch (reg) {
            .bc => self.setBc(val),
            .de => self.setDe(val),
            .hl => self.setHl(val),
            .af => self.setAf(val),
        }
    }

    pub inline fn checkCondition(self: Registers, cond: Condition) bool {
        return switch (cond) {
            .nz => !self.f.z,
            .z => self.f.z,
            .nc => !self.f.c,
            .c => self.f.c,
        };
    }
};

test "Flags bit layout and low-nibble masking" {
    const f = Flags.fromByte(0xAF);
    try std.testing.expect(f.z);
    try std.testing.expect(!f.n);
    try std.testing.expect(f.h);
    try std.testing.expect(!f.c);
    try std.testing.expectEqual(@as(u8, 0xA0), f.toByte());
}

test "Registers 16-bit pairs, post-boot DMG preset, and HL+/-" {
    var regs = Registers.initPostBootDmg();
    try std.testing.expectEqual(@as(u16, 0x01B0), regs.af());
    try std.testing.expectEqual(@as(u16, 0x0013), regs.bc());
    try std.testing.expectEqual(@as(u16, 0x00D8), regs.de());
    try std.testing.expectEqual(@as(u16, 0x014D), regs.hl());
    try std.testing.expectEqual(@as(u16, 0xFFFE), regs.sp);
    try std.testing.expectEqual(@as(u16, 0x0100), regs.pc);

    regs.setAf(0x12FF);
    try std.testing.expectEqual(@as(u16, 0x12F0), regs.af());
    try std.testing.expect(regs.checkCondition(.z));
    try std.testing.expect(regs.checkCondition(.c));

    regs.setHl(0xFFFF);
    try std.testing.expectEqual(@as(u16, 0xFFFF), regs.hlInc());
    try std.testing.expectEqual(@as(u16, 0x0000), regs.hl());
    try std.testing.expectEqual(@as(u16, 0x0000), regs.hlDec());
    try std.testing.expectEqual(@as(u16, 0xFFFF), regs.hl());
}
