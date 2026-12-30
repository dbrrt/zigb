//! DMG Picture Processing Unit (PPU).
const std = @import("std");
const types = @import("../types.zig");
const regs_mod = @import("registers.zig");
const InterruptController = @import("../interrupts.zig").InterruptController;

pub const PpuMode = regs_mod.PpuMode;
pub const Lcdc = regs_mod.Lcdc;
pub const PpuRegisters = regs_mod.PpuRegisters;
pub const Shade = regs_mod.Shade;

pub const oam_scan_dots: u16 = 80;
pub const base_mode3_dots: u16 = 172;
pub const scanline_dots: u16 = @intCast(types.dots_per_scanline); // 456

pub const Ppu = struct {
    regs: PpuRegisters = .{},
    mode: PpuMode = .hblank,
    lyc_equal: bool = true,
    line_dot: u16 = 0,
    mode3_dots: u16 = base_mode3_dots,
    first_line_after_enable: bool = false,
    frame_ready: bool = false,
    frame_count: u64 = 0,

    pub fn initBootRom() Ppu {
        return .{
            .regs = PpuRegisters.initBootRom(),
            .mode = .hblank,
            .lyc_equal = true,
            .line_dot = 0,
        };
    }

    pub fn initPostBootDmg() Ppu {
        return .{
            .regs = PpuRegisters.initPostBootDmg(),
            .mode = .vblank,
            .lyc_equal = true,
            .line_dot = 0,
        };
    }

    pub inline fn isLcdEnabled(self: *const Ppu) bool {
        return (self.regs.lcdc & 0x80) != 0;
    }

    pub fn consumeFrameReady(self: *Ppu) bool {
        const ready = self.frame_ready;
        self.frame_ready = false;
        return ready;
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

    pub fn writeReg(self: *Ppu, addr: u16, val: u8, ic: *InterruptController) void {
        _ = ic;
        switch (addr) {
            0xFF40 => {
                const was_enabled = self.isLcdEnabled();
                self.regs.lcdc = val;
                const now_enabled = self.isLcdEnabled();
                if (was_enabled and !now_enabled) {
                    self.regs.ly = 0;
                    self.line_dot = 0;
                    self.mode = .hblank;
                    self.first_line_after_enable = false;
                } else if (!was_enabled and now_enabled) {
                    self.regs.ly = 0;
                    self.line_dot = 0;
                    self.mode = .hblank;
                    self.first_line_after_enable = true;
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

    pub fn tick(
        self: *Ppu,
        t_cycles: u32,
        vram: *const [0x2000]u8,
        oam: *const [0xA0]u8,
        ic: *InterruptController,
    ) void {
        _ = vram;
        _ = oam;
        if (!self.isLcdEnabled()) return;

        var remaining = t_cycles;
        while (remaining > 0) : (remaining -= 1) {
            self.stepDot(ic);
        }
    }

    fn stepDot(self: *Ppu, ic: *InterruptController) void {
        self.line_dot += 1;

        if (self.line_dot < scanline_dots) {
            if (self.regs.ly < types.visible_scanlines) {
                if (self.line_dot == oam_scan_dots) {
                    self.first_line_after_enable = false;
                    self.mode3_dots = base_mode3_dots;
                    self.mode = .drawing;
                } else if (self.line_dot == oam_scan_dots + self.mode3_dots) {
                    self.mode = .hblank;
                }
            }
            return;
        }

        // Advance to next scanline (line_dot == 456 -> 0)
        self.line_dot = 0;
        self.regs.ly = if (self.regs.ly + 1 >= types.total_scanlines) 0 else self.regs.ly + 1;
        self.lyc_equal = (self.regs.ly == self.regs.lyc);

        if (self.regs.ly < types.visible_scanlines) {
            self.mode = .oam_scan;
        } else if (self.regs.ly == types.visible_scanlines) {
            self.mode = .vblank;
            self.frame_ready = true;
            self.frame_count += 1;
            ic.request(.vblank);
        }
    }
};

test "Ppu STAT masking, LY read-only, LY==LYC coincidence, and LCD disable behavior" {
    var ic: InterruptController = .{};
    var ppu = Ppu.initPostBootDmg();
    try std.testing.expectEqual(@as(u8, 0x91), ppu.readReg(0xFF40));
    try std.testing.expectEqual(@as(u8, 0x85), ppu.readReg(0xFF41));

    ppu.writeReg(0xFF41, 0x7F, &ic);
    try std.testing.expectEqual(@as(u8, 0xFD), ppu.readReg(0xFF41));

    ppu.writeReg(0xFF44, 0x55, &ic);
    try std.testing.expectEqual(@as(u8, 0x00), ppu.readReg(0xFF44));

    ppu.writeReg(0xFF45, 0x10, &ic);
    try std.testing.expectEqual(@as(u8, 0xF9), ppu.readReg(0xFF41));

    ppu.regs.ly = 0x10;
    ppu.lyc_equal = true;
    ppu.writeReg(0xFF40, 0x11, &ic); // LCD off
    try std.testing.expectEqual(@as(u8, 0x00), ppu.readReg(0xFF44));
    try std.testing.expectEqual(@as(u8, 0xFC), ppu.readReg(0xFF41));
}

test "Ppu steps Modes 2 -> 3 -> 0 -> 1 across 70,224 dots and triggers VBlank IRQ at LY=144" {
    var ic: InterruptController = .{};
    var vram: [0x2000]u8 = @splat(0);
    var oam: [0xA0]u8 = @splat(0);
    var ppu = Ppu.initBootRom();

    // Enable LCD: starts at LY=0, Mode 0 (first line after enable)
    ppu.writeReg(0xFF40, 0x80, &ic);
    try std.testing.expectEqual(PpuMode.hblank, ppu.mode);
    try std.testing.expectEqual(@as(u8, 0), ppu.regs.ly);

    // Dot 80 enters Mode 3 (drawing)
    ppu.tick(80, &vram, &oam, &ic);
    try std.testing.expectEqual(PpuMode.drawing, ppu.mode);

    // Dot 80 + 172 = 252 enters Mode 0 (hblank)
    ppu.tick(172, &vram, &oam, &ic);
    try std.testing.expectEqual(PpuMode.hblank, ppu.mode);

    // Remaining 204 dots finish line 0 -> LY=1 enters Mode 2 (oam_scan)
    ppu.tick(204, &vram, &oam, &ic);
    try std.testing.expectEqual(@as(u8, 1), ppu.regs.ly);
    try std.testing.expectEqual(PpuMode.oam_scan, ppu.mode);

    // Step remaining 143 visible lines (143 * 456 = 65,208 dots) -> LY=144 enters Mode 1 + VBlank IRQ
    ppu.tick(143 * 456, &vram, &oam, &ic);
    try std.testing.expectEqual(@as(u8, 144), ppu.regs.ly);
    try std.testing.expectEqual(PpuMode.vblank, ppu.mode);
    try std.testing.expect(ppu.consumeFrameReady());
    try std.testing.expectEqual(@as(u64, 1), ppu.frame_count);
    try std.testing.expect((ic.if_reg & 0x01) != 0);

    // Step 10 VBlank lines (10 * 456 = 4,560 dots) -> wraps to LY=0, Mode 2
    ppu.tick(10 * 456, &vram, &oam, &ic);
    try std.testing.expectEqual(@as(u8, 0), ppu.regs.ly);
    try std.testing.expectEqual(PpuMode.oam_scan, ppu.mode);
}
