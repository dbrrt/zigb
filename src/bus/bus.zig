//! DMG 16-bit memory bus routing ROM, VRAM, SRAM, WRAM, Echo RAM, OAM, I/O, HRAM, and IE.
const std = @import("std");
const Cartridge = @import("../cartridge/cartridge.zig").Cartridge;

pub const Bus = struct {
    cartridge: ?*Cartridge = null,
    vram: [0x2000]u8 = @splat(0),
    wram: [0x2000]u8 = @splat(0),
    oam: [0xA0]u8 = @splat(0),
    io: [0x80]u8 = @splat(0xFF),
    hram: [0x7F]u8 = @splat(0),
    ie: u8 = 0,

    pub fn init(cart: ?*Cartridge) Bus {
        return .{ .cartridge = cart };
    }

    pub fn attachCartridge(self: *Bus, cart: *Cartridge) void {
        self.cartridge = cart;
    }

    /// Side-effect-free read for debuggers, disassemblers, and memory inspection.
    pub fn peek(self: *const Bus, addr: u16) u8 {
        return switch (addr) {
            0x0000...0x7FFF => if (self.cartridge) |c| c.readRom(addr) else 0xFF,
            0x8000...0x9FFF => self.vram[addr - 0x8000],
            0xA000...0xBFFF => if (self.cartridge) |c| c.readRam(addr) else 0xFF,
            0xC000...0xDFFF => self.wram[addr - 0xC000],
            0xE000...0xFDFF => self.wram[addr - 0xE000],
            0xFE00...0xFE9F => self.oam[addr - 0xFE00],
            0xFEA0...0xFEFF => 0x00, // DMG unusable memory region returns 0x00 when OAM unlocked
            0xFF00...0xFF7F => self.io[addr - 0xFF00],
            0xFF80...0xFFFE => self.hram[addr - 0xFF80],
            0xFFFF => self.ie,
        };
    }

    pub fn read(self: *Bus, addr: u16) u8 {
        return self.peek(addr);
    }

    pub fn write(self: *Bus, addr: u16, val: u8) void {
        switch (addr) {
            0x0000...0x7FFF => if (self.cartridge) |c| c.writeRom(addr, val),
            0x8000...0x9FFF => self.vram[addr - 0x8000] = val,
            0xA000...0xBFFF => if (self.cartridge) |c| c.writeRam(addr, val),
            0xC000...0xDFFF => self.wram[addr - 0xC000] = val,
            0xE000...0xFDFF => self.wram[addr - 0xE000] = val,
            0xFE00...0xFE9F => self.oam[addr - 0xFE00] = val,
            0xFEA0...0xFEFF => {}, // Unusable area ignores writes
            0xFF00...0xFF7F => self.io[addr - 0xFF00] = val,
            0xFF80...0xFFFE => self.hram[addr - 0xFF80] = val,
            0xFFFF => self.ie = val,
        }
    }

    pub fn read16(self: *Bus, addr: u16) u16 {
        const lo: u16 = self.read(addr);
        const hi: u16 = self.read(addr +% 1);
        return (hi << 8) | lo;
    }

    pub fn write16(self: *Bus, addr: u16, val: u16) void {
        self.write(addr, @truncate(val));
        self.write(addr +% 1, @truncate(val >> 8));
    }
};

test "Bus routes WRAM, Echo RAM, HRAM, IE, unusable memory, and Cartridge" {
    var rom: [32 * 1024]u8 = @splat(0);
    rom[0x0147] = 0x08;
    rom[0x0148] = 0x00;
    rom[0x0149] = 0x02;
    rom[0x0200] = 0xAB;
    var sram: [8 * 1024]u8 = @splat(0);

    var cart = try Cartridge.initBorrowed(&rom, &sram);
    var bus = Bus.init(&cart);

    try std.testing.expectEqual(@as(u8, 0xAB), bus.read(0x0200));

    bus.write(0xC123, 0x77);
    try std.testing.expectEqual(@as(u8, 0x77), bus.read(0xE123));
    bus.write(0xFDFF, 0x88);
    try std.testing.expectEqual(@as(u8, 0x88), bus.read(0xDDFF));

    bus.write(0xFEA5, 0xFF);
    try std.testing.expectEqual(@as(u8, 0x00), bus.read(0xFEA5));

    bus.write16(0xFF80, 0xBEEF);
    try std.testing.expectEqual(@as(u16, 0xBEEF), bus.read16(0xFF80));

    bus.write(0xFFFF, 0x1F);
    try std.testing.expectEqual(@as(u8, 0x1F), bus.read(0xFFFF));

    bus.write(0xA010, 0x5A);
    try std.testing.expectEqual(@as(u8, 0x5A), bus.read(0xA010));
}
