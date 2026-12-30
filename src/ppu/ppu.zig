//! DMG Picture Processing Unit (PPU) with timing, STAT IRQ, and BG/Window/OBJ scanline rendering.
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

const SpriteEntry = struct {
    y: i16,
    x: i16,
    tile: u8,
    flags: u8,
    oam_index: u8,
};

pub const Ppu = struct {
    regs: PpuRegisters = .{},
    mode: PpuMode = .hblank,
    lyc_equal: bool = true,
    stat_irq_line: bool = false,
    line_dot: u16 = 0,
    mode3_dots: u16 = base_mode3_dots,
    first_line_after_enable: bool = false,
    window_line: u8 = 0,
    wy_triggered: bool = false,
    frame_ready: bool = false,
    frame_count: u64 = 0,
    front_buffer: [types.lcd_pixels]Shade = @splat(0),
    back_buffer: [types.lcd_pixels]Shade = @splat(0),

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

    pub inline fn isVramBlocked(self: *const Ppu) bool {
        return self.isLcdEnabled() and self.mode == .drawing;
    }

    pub inline fn isOamBlocked(self: *const Ppu) bool {
        return self.isLcdEnabled() and (self.mode == .oam_scan or self.mode == .drawing);
    }

    pub inline fn framebuffer(self: *const Ppu) *const [types.lcd_pixels]Shade {
        return &self.front_buffer;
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
                    self.window_line = 0;
                    self.wy_triggered = false;
                    self.stat_irq_line = false;
                    @memset(&self.front_buffer, 0);
                    @memset(&self.back_buffer, 0);
                } else if (!was_enabled and now_enabled) {
                    self.regs.ly = 0;
                    self.line_dot = 0;
                    self.mode = .hblank;
                    self.first_line_after_enable = true;
                    self.window_line = 0;
                    self.wy_triggered = (self.regs.wy == 0);
                    self.lyc_equal = (self.regs.ly == self.regs.lyc);
                    self.updateStatIrq(false, ic);
                }
            },
            0xFF41 => {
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
        if (!self.isLcdEnabled()) return;

        var remaining = t_cycles;
        while (remaining > 0) : (remaining -= 1) {
            self.stepDot(vram, oam, ic);
        }
    }

    fn computeMode3Duration(self: *const Ppu, oam: *const [0xA0]u8) u16 {
        const lcdc = self.regs.decodedLcdc();
        var dots: u16 = base_mode3_dots + @as(u16, self.regs.scx & 0x07);
        if (lcdc.bg_window_enable and lcdc.window_enable and self.wy_triggered and self.regs.wx <= 166) {
            dots += 6;
        }
        if (lcdc.obj_enable) {
            const obj_h: i16 = lcdc.objHeight();
            const ly: i16 = self.regs.ly;
            var count: u8 = 0;
            var idx: usize = 0;
            while (idx < 40 and count < 10) : (idx += 1) {
                const base = idx * 4;
                const sy: i16 = @as(i16, oam[base]) - 16;
                if (ly >= sy and ly < sy + obj_h) {
                    count += 1;
                    const sx: i16 = @as(i16, oam[base + 1]) - 8;
                    if (sx > -8 and sx < 160) {
                        dots += 6;
                    }
                }
            }
        }
        return @min(dots, @as(u16, 289));
    }

    fn stepDot(
        self: *Ppu,
        vram: *const [0x2000]u8,
        oam: *const [0xA0]u8,
        ic: *InterruptController,
    ) void {
        if (self.line_dot == 0 and self.regs.ly < types.visible_scanlines) {
            if (self.regs.ly == self.regs.wy) {
                self.wy_triggered = true;
            }
        }

        self.line_dot += 1;

        if (self.line_dot < scanline_dots) {
            if (self.regs.ly < types.visible_scanlines) {
                if (self.line_dot == oam_scan_dots) {
                    if (self.regs.ly == self.regs.wy) {
                        self.wy_triggered = true;
                    }
                    self.first_line_after_enable = false;
                    self.mode3_dots = self.computeMode3Duration(oam);
                    self.mode = .drawing;
                    self.updateStatIrq(false, ic);
                } else if (self.line_dot == oam_scan_dots + self.mode3_dots) {
                    self.renderScanline(vram, oam);
                    self.mode = .hblank;
                    self.updateStatIrq(false, ic);
                }
            } else if (self.regs.ly == types.visible_scanlines and self.line_dot == 1) {
                self.updateStatIrq(false, ic);
            }
            return;
        }

        // Advance to next scanline (line_dot == 456 -> 0)
        self.line_dot = 0;
        self.regs.ly = if (self.regs.ly + 1 >= types.total_scanlines) 0 else self.regs.ly + 1;
        self.lyc_equal = (self.regs.ly == self.regs.lyc);

        if (self.regs.ly == 0) {
            self.window_line = 0;
            self.wy_triggered = false;
        }

        if (self.regs.ly < types.visible_scanlines) {
            self.mode = .oam_scan;
            self.updateStatIrq(false, ic);
        } else if (self.regs.ly == types.visible_scanlines) {
            self.mode = .vblank;
            self.front_buffer = self.back_buffer;
            self.frame_ready = true;
            self.frame_count += 1;
            ic.request(.vblank);
            self.updateStatIrq(true, ic);
        } else {
            self.updateStatIrq(false, ic);
        }
    }

    fn decodeTilePixel(
        vram: *const [0x2000]u8,
        tile_id: u8,
        unsigned_mode: bool,
        row: u4,
        col: u3,
    ) u2 {
        const tile_offset: usize = if (unsigned_mode)
            @as(usize, tile_id) * 16
        else blk: {
            const signed_id: i16 = @as(i8, @bitCast(tile_id));
            const addr: i32 = 0x1000 + @as(i32, signed_id) * 16;
            break :blk @intCast(addr);
        };
        const byte_addr = tile_offset + @as(usize, row) * 2;
        const lo = vram[byte_addr];
        const hi = vram[byte_addr + 1];
        const bit: u3 = 7 - col;
        const b0: u2 = @intCast((lo >> bit) & 1);
        const b1: u2 = @intCast((hi >> bit) & 1);
        return (b1 << 1) | b0;
    }

    fn renderScanline(self: *Ppu, vram: *const [0x2000]u8, oam: *const [0xA0]u8) void {
        const ly: usize = self.regs.ly;
        if (ly >= types.lcd_height) return;

        const lcdc = self.regs.decodedLcdc();
        const row_start = ly * types.lcd_width;
        var bg_color_ids: [types.lcd_width]u2 = @splat(0);

        if (lcdc.bg_window_enable) {
            const bg_map_base: usize = lcdc.bgTileMapBase() - 0x8000;
            const bg_y: u8 = self.regs.ly +% self.regs.scy;
            const bg_tile_row: usize = @as(usize, bg_y >> 3) * 32;
            const bg_fine_y: u4 = @intCast(bg_y & 7);

            const win_active = lcdc.window_enable and self.wy_triggered and self.regs.wx <= 166;
            const win_x_start: i16 = @as(i16, self.regs.wx) - 7;
            const win_map_base: usize = lcdc.windowTileMapBase() - 0x8000;
            const win_tile_row: usize = @as(usize, self.window_line >> 3) * 32;
            const win_fine_y: u4 = @intCast(self.window_line & 7);
            var rendered_window = false;

            for (0..types.lcd_width) |x| {
                const screen_x: i16 = @intCast(x);
                var color_id: u2 = 0;
                if (win_active and screen_x >= win_x_start) {
                    rendered_window = true;
                    const wx_offset: usize = @intCast(screen_x - win_x_start);
                    const tile_col = (wx_offset >> 3) & 31;
                    const fine_x: u3 = @intCast(wx_offset & 7);
                    const tile_id = vram[win_map_base + win_tile_row + tile_col];
                    color_id = decodeTilePixel(vram, tile_id, lcdc.tile_data_unsigned, win_fine_y, fine_x);
                } else {
                    const bg_x: u8 = @as(u8, @intCast(x)) +% self.regs.scx;
                    const tile_col: usize = bg_x >> 3;
                    const fine_x: u3 = @intCast(bg_x & 7);
                    const tile_id = vram[bg_map_base + bg_tile_row + tile_col];
                    color_id = decodeTilePixel(vram, tile_id, lcdc.tile_data_unsigned, bg_fine_y, fine_x);
                }
                bg_color_ids[x] = color_id;
                self.back_buffer[row_start + x] = regs_mod.mapPaletteShade(self.regs.bgp, color_id);
            }

            if (rendered_window) {
                self.window_line +%= 1;
            }
        } else {
            const shade0 = regs_mod.mapPaletteShade(self.regs.bgp, 0);
            for (0..types.lcd_width) |x| {
                self.back_buffer[row_start + x] = shade0;
            }
        }

        if (!lcdc.obj_enable) return;

        // OAM scan: collect up to 10 sprites on this scanline
        const obj_h: i16 = lcdc.objHeight();
        const ly_i16: i16 = @intCast(ly);
        var sprites: [10]SpriteEntry = undefined;
        var sprite_count: usize = 0;

        for (0..40) |idx| {
            if (sprite_count >= 10) break;
            const base = idx * 4;
            const sy: i16 = @as(i16, oam[base]) - 16;
            if (ly_i16 >= sy and ly_i16 < sy + obj_h) {
                sprites[sprite_count] = .{
                    .y = sy,
                    .x = @as(i16, oam[base + 1]) - 8,
                    .tile = oam[base + 2],
                    .flags = oam[base + 3],
                    .oam_index = @intCast(idx),
                };
                sprite_count += 1;
            }
        }

        // DMG priority: smaller X wins; ties broken by smaller OAM index
        for (0..types.lcd_width) |x| {
            const sx_pos: i16 = @intCast(x);
            var best_color: u2 = 0;
            var best_flags: u8 = 0;
            var best_x: i16 = std.math.maxInt(i16);
            var best_oam: u8 = std.math.maxInt(u8);

            for (sprites[0..sprite_count]) |sp| {
                if (sx_pos < sp.x or sx_pos >= sp.x + 8) continue;
                if (sp.x > best_x or (sp.x == best_x and sp.oam_index >= best_oam)) continue;

                const x_flip = (sp.flags & 0x20) != 0;
                const y_flip = (sp.flags & 0x40) != 0;
                const col: u3 = if (x_flip)
                    @intCast(7 - (sx_pos - sp.x))
                else
                    @intCast(sx_pos - sp.x);
                var row: u4 = @intCast(ly_i16 - sp.y);
                if (y_flip) {
                    row = @intCast((obj_h - 1) - (ly_i16 - sp.y));
                }

                const tile_id: u8 = if (lcdc.obj_size_16)
                    (sp.tile & 0xFE) | @as(u8, @intFromBool(row >= 8))
                else
                    sp.tile;
                const tile_row: u4 = row & 7;
                const cid = decodeTilePixel(vram, tile_id, true, tile_row, col);
                if (cid != 0) {
                    best_color = cid;
                    best_flags = sp.flags;
                    best_x = sp.x;
                    best_oam = sp.oam_index;
                }
            }

            if (best_color != 0) {
                const bg_over_obj = (best_flags & 0x80) != 0;
                if (!bg_over_obj or bg_color_ids[x] == 0) {
                    const pal = if ((best_flags & 0x10) != 0) self.regs.obp1 else self.regs.obp0;
                    self.back_buffer[row_start + x] = regs_mod.mapPaletteShade(pal, best_color);
                }
            }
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

    ppu.writeReg(0xFF45, 1, &ic);
    ppu.writeReg(0xFF41, 0x68, &ic);
    ppu.writeReg(0xFF40, 0x80, &ic);
    ic.if_reg = 0;

    ppu.tick(80, &vram, &oam, &ic);
    try std.testing.expectEqual(@as(u8, 0), ic.if_reg & 0x02);

    ppu.tick(172, &vram, &oam, &ic);
    try std.testing.expectEqual(@as(u8, 0x02), ic.if_reg & 0x02);
    ic.if_reg = 0;

    ppu.tick(204, &vram, &oam, &ic);
    try std.testing.expectEqual(@as(u8, 1), ppu.regs.ly);
    try std.testing.expect(ppu.stat_irq_line);
    try std.testing.expectEqual(@as(u8, 0x00), ic.if_reg & 0x02);

    ppu.tick(456 + 80, &vram, &oam, &ic);
    try std.testing.expectEqual(@as(u8, 2), ppu.regs.ly);
    try std.testing.expectEqual(PpuMode.drawing, ppu.mode);
    try std.testing.expect(!ppu.stat_irq_line);

    ic.if_reg = 0;
    ppu.writeReg(0xFF41, 0x00, &ic);
    try std.testing.expectEqual(@as(u8, 0x00), ic.if_reg & 0x02);

    ppu.tick(172, &vram, &oam, &ic);
    try std.testing.expectEqual(PpuMode.hblank, ppu.mode);
    ppu.writeReg(0xFF41, 0x00, &ic);
    try std.testing.expectEqual(@as(u8, 0x02), ic.if_reg & 0x02);
}

test "Ppu renders BG, Window, and prioritized OBJ sprites to 160x144 framebuffer" {
    var ic: InterruptController = .{};
    var vram: [0x2000]u8 = @splat(0);
    var oam: [0xA0]u8 = @splat(0);
    var ppu = Ppu.initBootRom();

    // Tile 1: row 0 all color 1 (lo=0xFF, hi=0x00)
    vram[0x0010] = 0xFF;
    vram[0x0011] = 0x00;
    // Tile 2: row 0 all color 2 (lo=0x00, hi=0xFF)
    vram[0x0020] = 0x00;
    vram[0x0021] = 0xFF;
    // Tile 3 (sprite): row 0 all color 3 (lo=0xFF, hi=0xFF)
    vram[0x0030] = 0xFF;
    vram[0x0031] = 0xFF;

    // BG map 0x9800[0] = tile 1; Window map 0x9C00[0] = tile 2
    vram[0x1800] = 1;
    vram[0x1C00] = 2;

    // Sprite 0 at screen (0, 0) -> Y=16, X=8, tile=3, flags=0
    oam[0] = 16;
    oam[1] = 8;
    oam[2] = 3;
    oam[3] = 0;

    // Identity palettes 0xE4 (0->0, 1->1, 2->2, 3->3), Window at WX=15 (screen X=8), WY=0
    ppu.writeReg(0xFF47, 0xE4, &ic);
    ppu.writeReg(0xFF48, 0xE4, &ic);
    ppu.writeReg(0xFF4A, 0, &ic);
    ppu.writeReg(0xFF4B, 15, &ic);
    // LCDC: LCD on (0x80) | Win 0x9C00 (0x40) | Win on (0x20) | Unsigned 0x8000 (0x10) | OBJ on (0x02) | BG on (0x01) = 0xF3
    ppu.writeReg(0xFF40, 0xF3, &ic);

    // Run full frame
    ppu.tick(types.dots_per_frame, &vram, &oam, &ic);
    const fb = ppu.framebuffer();
    // X=0..7 covered by Sprite 0 (color 3 -> shade 3)
    try std.testing.expectEqual(@as(Shade, 3), fb[0]);
    // X=8..15 covered by Window tile 2 (color 2 -> shade 2)
    try std.testing.expectEqual(@as(Shade, 2), fb[8]);
}
