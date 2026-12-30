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
    stat_irq_line: bool = false,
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
            .stat_irq_line = false,
            .line_dot = 0,
        };
    }

    pub fn initPostBootDmg() Ppu {
        return .{
            .regs = PpuRegisters.initPostBootDmg(),
            .mode = .vblank,
            .lyc_equal = true,
            .stat_irq_line = false,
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

    fn evaluateStatLine(
        self: *Ppu,
        enable_mask: u8,
        vblank_entry_oam_pulse: bool,
        ic: *InterruptController,
    ) void {
        if (!self.isLcdEnabled()) {
            self.stat_irq_line = false;
            return;
        }

        const lyc_src = ((enable_mask & 0x40) != 0) and self.lyc_equal;
        const mode2_src = ((enable_mask & 0x20) != 0) and (self.mode == .oam_scan or vblank_entry_oam_pulse);
        const mode1_src = ((enable_mask & 0x10) != 0) and (self.mode == .vblank);
        const mode0_src = ((enable_mask & 0x08) != 0) and (self.mode == .hblank and !self.first_line_after_enable);

        const new_line = lyc_src or mode2_src or mode1_src or mode0_src;
        if (!self.stat_irq_line and new_line) {
            ic.request(.lcd_stat);
        }
        self.stat_irq_line = new_line;
    }

    inline fn updateStatIrq(self: *Ppu, vblank_entry_oam_pulse: bool, ic: *InterruptController) void {
        self.evaluateStatLine(self.regs.stat_enable, vblank_entry_oam_pulse, ic);
    }

    pub fn writeReg(self: *Ppu, addr: u16, val: u8, ic: *InterruptController) void {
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
                    self.stat_irq_line = false;
                } else if (!was_enabled and now_enabled) {
                    self.regs.ly = 0;
                    self.line_dot = 0;
                    self.mode = .hblank;
                    self.first_line_after_enable = true;
                    self.lyc_equal = (self.regs.ly == self.regs.lyc);
                    self.updateStatIrq(false, ic);
                }
            },
            0xFF41 => {
                // DMG STAT-write quirk: writing STAT while LCD is on briefly enables all 4 STAT sources
                if (self.isLcdEnabled()) {
                    self.evaluateStatLine(0x78, false, ic);
                }
                self.regs.stat_enable = val & 0x78;
                self.updateStatIrq(false, ic);
            },
            0xFF42 => self.regs.scy = val,
            0xFF43 => self.regs.scx = val,
            0xFF44 => {}, // LY is read-only
            0xFF45 => {
                self.regs.lyc = val;
                if (self.isLcdEnabled()) {
                    self.lyc_equal = (self.regs.ly == self.regs.lyc);
                    self.updateStatIrq(false, ic);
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
                    self.updateStatIrq(false, ic);
                } else if (self.line_dot == oam_scan_dots + self.mode3_dots) {
                    self.mode = .hblank;
                    self.updateStatIrq(false, ic);
                }
            } else if (self.regs.ly == types.visible_scanlines and self.line_dot == 1) {
                // Clear any transient Mode 2 pulse on LY=144 dot 0 if Mode 1/LYC aren't holding line
                self.updateStatIrq(false, ic);
            }
            return;
        }

        // Advance to next scanline (line_dot == 456 -> 0)
        self.line_dot = 0;
        self.regs.ly = if (self.regs.ly + 1 >= types.total_scanlines) 0 else self.regs.ly + 1;
        self.lyc_equal = (self.regs.ly == self.regs.lyc);

        if (self.regs.ly < types.visible_scanlines) {
            self.mode = .oam_scan;
            self.updateStatIrq(false, ic);
        } else if (self.regs.ly == types.visible_scanlines) {
            self.mode = .vblank;
            self.frame_ready = true;
            self.frame_count += 1;
            ic.request(.vblank);
            self.updateStatIrq(true, ic);
        } else {
            self.updateStatIrq(false, ic);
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

    ppu.writeReg(0xFF40, 0x80, &ic);
    try std.testing.expectEqual(PpuMode.hblank, ppu.mode);
    try std.testing.expectEqual(@as(u8, 0), ppu.regs.ly);

    ppu.tick(80, &vram, &oam, &ic);
    try std.testing.expectEqual(PpuMode.drawing, ppu.mode);

    ppu.tick(172, &vram, &oam, &ic);
    try std.testing.expectEqual(PpuMode.hblank, ppu.mode);

    ppu.tick(204, &vram, &oam, &ic);
    try std.testing.expectEqual(@as(u8, 1), ppu.regs.ly);
    try std.testing.expectEqual(PpuMode.oam_scan, ppu.mode);

    ppu.tick(143 * 456, &vram, &oam, &ic);
    try std.testing.expectEqual(@as(u8, 144), ppu.regs.ly);
    try std.testing.expectEqual(PpuMode.vblank, ppu.mode);
    try std.testing.expect(ppu.consumeFrameReady());
    try std.testing.expectEqual(@as(u64, 1), ppu.frame_count);
    try std.testing.expect((ic.if_reg & 0x01) != 0);

    ppu.tick(10 * 456, &vram, &oam, &ic);
    try std.testing.expectEqual(@as(u8, 0), ppu.regs.ly);
    try std.testing.expectEqual(PpuMode.oam_scan, ppu.mode);
}

test "STAT rising-edge IRQ blocking and DMG spurious STAT-write quirk" {
    var ic: InterruptController = .{};
    var vram: [0x2000]u8 = @splat(0);
    var oam: [0xA0]u8 = @splat(0);
    var ppu = Ppu.initBootRom();

    // Configure LYC = 1, enable LYC (0x40) + Mode 2 (0x20) + Mode 0 (0x08) before turning LCD on
    ppu.writeReg(0xFF45, 1, &ic);
    ppu.writeReg(0xFF41, 0x68, &ic);
    ppu.writeReg(0xFF40, 0x80, &ic);
    ic.if_reg = 0;

    // Step line 0 into Mode 3 (80 dots), no STAT yet
    ppu.tick(80, &vram, &oam, &ic);
    try std.testing.expectEqual(@as(u8, 0), ic.if_reg & 0x02);

    // Step 172 dots into Mode 0 -> rising edge fires STAT IRQ!
    ppu.tick(172, &vram, &oam, &ic);
    try std.testing.expectEqual(@as(u8, 0x02), ic.if_reg & 0x02);
    ic.if_reg = 0;

    // Finish line 0 (204 dots) -> enters LY=1 Mode 2 AND LY==LYC=1 simultaneously.
    // Because Mode 0 was ALREADY holding stat_irq_line high continuously into LY=1 Mode 2 / LY==LYC,
    // STAT blocking suppresses a new rising edge!
    ppu.tick(204, &vram, &oam, &ic);
    try std.testing.expectEqual(@as(u8, 1), ppu.regs.ly);
    try std.testing.expect(ppu.stat_irq_line);
    try std.testing.expectEqual(@as(u8, 0x00), ic.if_reg & 0x02);

    // Advance to LY=2 Mode 3 (LY != LYC, Mode 3 has no STAT source) -> stat_irq_line drops low
    ppu.tick(456 + 80, &vram, &oam, &ic);
    try std.testing.expectEqual(@as(u8, 2), ppu.regs.ly);
    try std.testing.expectEqual(PpuMode.drawing, ppu.mode);
    try std.testing.expect(!ppu.stat_irq_line);

    // Disable all STAT sources (write 0x00 in Mode 3 while LY != LYC -> no spurious IRQ)
    ic.if_reg = 0;
    ppu.writeReg(0xFF41, 0x00, &ic);
    try std.testing.expectEqual(@as(u8, 0x00), ic.if_reg & 0x02);

    // Step into Mode 0 with STAT=0x00 (stat_irq_line is false).
    // Writing 0x00 to STAT in Mode 0 on DMG triggers spurious STAT IRQ!
    ppu.tick(172, &vram, &oam, &ic);
    try std.testing.expectEqual(PpuMode.hblank, ppu.mode);
    ppu.writeReg(0xFF41, 0x00, &ic);
    try std.testing.expectEqual(@as(u8, 0x02), ic.if_reg & 0x02);
}
