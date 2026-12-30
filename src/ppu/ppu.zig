//! DMG Picture Processing Unit (PPU).
const std = @import("std");
const regs_mod = @import("registers.zig");
pub const PpuMode = regs_mod.PpuMode;
pub const Lcdc = regs_mod.Lcdc;
pub const PpuRegisters = regs_mod.PpuRegisters;
pub const Shade = regs_mod.Shade;

pub const Ppu = struct {
    regs: PpuRegisters = .{},
    mode: PpuMode = .hblank,
    lyc_equal: bool = true,

    pub fn initBootRom() Ppu {
        return .{
            .regs = PpuRegisters.initBootRom(),
            .mode = .hblank,
            .lyc_equal = true,
        };
    }

    pub fn initPostBootDmg() Ppu {
        return .{
            .regs = PpuRegisters.initPostBootDmg(),
            .mode = .vblank,
            .lyc_equal = true,
        };
    }

    pub inline fn isLcdEnabled(self: *const Ppu) bool {
        return (self.regs.lcdc & 0x80) != 0;
    }

    pub fn readStat(self: *const Ppu) u8 {
        const mode_bits: u8 = if (self.isLcdEnabled()) @intFromEnum(self.mode) else 0;
        const coin_bit: u8 = if (self.lyc_equal) 0x04 else 0x00;
        return 0x80 | (self.regs.stat_enable & 0x78) | coin_bit | mode_bits;
    }

    pub fn readReg(self: *const Ppu, addr: u16) u8 {
        return switch (addr) {
            0xFF40 => self.regs.lcdc,
            0xFF41 => self.readStat(),
            0xFF42 => self.regs.scy,
            0xFF43 => self.regs.scx,
            0xFF44 => self.regs.ly,
            0xFF45 => self.regs.lyc,
            0xFF47 => self.regs.bgp,
            0xFF48 => self.regs.obp0,
            0xFF49 => self.regs.obp1,
            0xFF4A => self.regs.wy,
            0xFF4B => self.regs.wx,
            else => 0xFF,
        };
    }

    pub fn writeReg(self: *Ppu, addr: u16, val: u8) void {
        switch (addr) {
            0xFF40 => {
                const was_enabled = self.isLcdEnabled();
                self.regs.lcdc = val;
                const now_enabled = self.isLcdEnabled();
                if (was_enabled and !now_enabled) {
                    self.regs.ly = 0;
                    self.mode = .hblank;
                } else if (!was_enabled and now_enabled) {
                    self.lyc_equal = (self.regs.ly == self.regs.lyc);
                }
            },
            0xFF41 => {
                self.regs.stat_enable = val & 0x78;
            },
            0xFF42 => self.regs.scy = val,
            0xFF43 => self.regs.scx = val,
            0xFF44 => {}, // LY is read-only
            0xFF45 => {
                self.regs.lyc = val;
                if (self.isLcdEnabled()) {
                    self.lyc_equal = (self.regs.ly == self.regs.lyc);
                }
            },
            0xFF47 => self.regs.bgp = val,
            0xFF48 => self.regs.obp0 = val,
            0xFF49 => self.regs.obp1 = val,
            0xFF4A => self.regs.wy = val,
            0xFF4B => self.regs.wx = val,
            else => {},
        }
    }
};

test "Ppu STAT masking, LY read-only, LY==LYC coincidence, and LCD disable behavior" {
    var ppu = Ppu.initPostBootDmg();
    try std.testing.expectEqual(@as(u8, 0x91), ppu.readReg(0xFF40));
    // Post-boot: bit 7=1, coincidence=1 (LY=0==LYC=0), mode=1 -> 0x85
    try std.testing.expectEqual(@as(u8, 0x85), ppu.readReg(0xFF41));

    // Writing STAT updates only bits 6..3, leaving bit 7=1, bit 2, bits 1..0 intact
    ppu.writeReg(0xFF41, 0x7F);
    try std.testing.expectEqual(@as(u8, 0xFD), ppu.readReg(0xFF41));

    // Writing LY is ignored
    ppu.writeReg(0xFF44, 0x55);
    try std.testing.expectEqual(@as(u8, 0x00), ppu.readReg(0xFF44));

    // Changing LYC updates coincidence flag when LCD is on
    ppu.writeReg(0xFF45, 0x10);
    try std.testing.expectEqual(@as(u8, 0xF9), ppu.readReg(0xFF41)); // coincidence cleared

    // Disabling LCD resets LY=0 and reports mode 0 in STAT
    ppu.regs.ly = 0x10;
    ppu.lyc_equal = true;
    ppu.writeReg(0xFF40, 0x11); // LCD off
    try std.testing.expectEqual(@as(u8, 0x00), ppu.readReg(0xFF44));
    try std.testing.expectEqual(@as(u8, 0xFC), ppu.readReg(0xFF41)); // mode bits 00, lyc_equal preserved while off
}
