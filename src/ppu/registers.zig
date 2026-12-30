//! DMG PPU control/status registers and 2-bit palette mapping.
const std = @import("std");
const types = @import("../types.zig");
pub const Shade = types.Shade;

pub const PpuMode = enum(u2) {
    hblank = 0,
    vblank = 1,
    oam_scan = 2,
    drawing = 3,
};

pub const Lcdc = packed struct(u8) {
    bg_window_enable: bool = false,
    obj_enable: bool = false,
    obj_size_16: bool = false,
    bg_tile_map_high: bool = false,
    tile_data_unsigned: bool = false,
    window_enable: bool = false,
    window_tile_map_high: bool = false,
    lcd_enable: bool = false,

    pub inline fn fromByte(val: u8) Lcdc {
        return @bitCast(val);
    }

    pub inline fn toByte(self: Lcdc) u8 {
        return @bitCast(self);
    }

    pub inline fn bgTileMapBase(self: Lcdc) u16 {
        return if (self.bg_tile_map_high) 0x9C00 else 0x9800;
    }

    pub inline fn windowTileMapBase(self: Lcdc) u16 {
        return if (self.window_tile_map_high) 0x9C00 else 0x9800;
    }

    pub inline fn objHeight(self: Lcdc) u8 {
        return if (self.obj_size_16) 16 else 8;
    }
};

/// Map a 2-bit DMG color ID (0..3) through a palette register (BGP/OBP0/OBP1).
pub inline fn mapPaletteShade(palette_reg: u8, color_id: u2) Shade {
    const shift: u3 = @as(u3, color_id) * 2;
    return @truncate(palette_reg >> shift);
}

/// Map a 2-bit OBJ color ID (0..3), returning null when color_id == 0 (transparent).
pub inline fn mapObjPaletteShade(palette_reg: u8, color_id: u2) ?Shade {
    if (color_id == 0) return null;
    return mapPaletteShade(palette_reg, color_id);
}

pub const PpuRegisters = struct {
    lcdc: u8 = 0x00,
    /// Writable interrupt-enable bits of STAT (bits 6..3; mask 0x78).
    stat_enable: u8 = 0x00,
    scy: u8 = 0x00,
    scx: u8 = 0x00,
    ly: u8 = 0x00,
    lyc: u8 = 0x00,
    bgp: u8 = 0x00,
    obp0: u8 = 0xFF,
    obp1: u8 = 0xFF,
    wy: u8 = 0x00,
    wx: u8 = 0x00,

    pub fn initBootRom() PpuRegisters {
        return .{};
    }

    pub fn initPostBootDmg() PpuRegisters {
        return .{
            .lcdc = 0x91,
            .stat_enable = 0x00,
            .scy = 0x00,
            .scx = 0x00,
            .ly = 0x00,
            .lyc = 0x00,
            .bgp = 0xFC,
            .obp0 = 0xFF,
            .obp1 = 0xFF,
            .wy = 0x00,
            .wx = 0x00,
        };
    }

    pub inline fn decodedLcdc(self: PpuRegisters) Lcdc {
        return Lcdc.fromByte(self.lcdc);
    }
};

test "Lcdc bit decoding and DMG 2-bit palette mapping" {
    const lcdc = Lcdc.fromByte(0x91);
    try std.testing.expect(lcdc.lcd_enable);
    try std.testing.expect(lcdc.tile_data_unsigned);
    try std.testing.expect(lcdc.bg_window_enable);
    try std.testing.expect(!lcdc.obj_enable);
    try std.testing.expectEqual(@as(u16, 0x9800), lcdc.bgTileMapBase());
    try std.testing.expectEqual(@as(u8, 8), lcdc.objHeight());

    // Post-boot BGP = 0xFC -> 11_11_11_00 (id 0 -> 0, id 1..3 -> 3)
    try std.testing.expectEqual(@as(Shade, 0), mapPaletteShade(0xFC, 0));
    try std.testing.expectEqual(@as(Shade, 3), mapPaletteShade(0xFC, 1));
    try std.testing.expectEqual(@as(Shade, 3), mapPaletteShade(0xFC, 2));
    try std.testing.expectEqual(@as(Shade, 3), mapPaletteShade(0xFC, 3));

    // Standard identity palette 0xE4 -> 11_10_01_00
    try std.testing.expectEqual(@as(Shade, 0), mapPaletteShade(0xE4, 0));
    try std.testing.expectEqual(@as(Shade, 1), mapPaletteShade(0xE4, 1));
    try std.testing.expectEqual(@as(Shade, 2), mapPaletteShade(0xE4, 2));
    try std.testing.expectEqual(@as(Shade, 3), mapPaletteShade(0xE4, 3));

    // OBJ color 0 is transparent
    try std.testing.expectEqual(@as(?Shade, null), mapObjPaletteShade(0xE4, 0));
    try std.testing.expectEqual(@as(?Shade, 2), mapObjPaletteShade(0xE4, 2));
}
