//! DMG 16-bit memory bus routing ROM, Boot ROM overlay, VRAM, SRAM, WRAM, Echo RAM, OAM, I/O, HRAM, and IE.
const std = @import("std");
const Cartridge = @import("../cartridge/cartridge.zig").Cartridge;
const InterruptController = @import("../interrupts.zig").InterruptController;
const Serial = @import("../io/serial.zig").Serial;
const Timer = @import("../io/timer.zig").Timer;
const Joypad = @import("../io/joypad.zig").Joypad;
const OamDma = @import("../io/dma.zig").OamDma;
const Ppu = @import("../ppu/ppu.zig").Ppu;

pub const boot_rom_size: usize = 256;

pub const Bus = struct {
    cartridge: ?*Cartridge = null,
    boot_rom: [boot_rom_size]u8 = @splat(0),
    has_boot_rom: bool = false,
    boot_rom_mapped: bool = false,
    vram: [0x2000]u8 = @splat(0),
    wram: [0x2000]u8 = @splat(0),
    oam: [0xA0]u8 = @splat(0),
    io: [0x80]u8 = @splat(0xFF),
    hram: [0x7F]u8 = @splat(0),
    interrupts: InterruptController = .{},
    serial: Serial = .{},
    timer: Timer = .{},
    joypad: Joypad = .{},
    dma: OamDma = .{},
    ppu: Ppu = .{},
    total_m_cycles: u64 = 0,
    total_t_cycles: u64 = 0,

    pub fn init(cart: ?*Cartridge) Bus {
        return .{ .cartridge = cart };
    }

    pub fn tickMCycle(self: *Bus) void {
        self.total_m_cycles += 1;
        self.total_t_cycles += 4;
        self.timer.tickMCycle(&self.interrupts);
        self.serial.tick(4, &self.interrupts);
        if (self.dma.nextTransfer()) |xfer| {
            self.oam[xfer.oam_idx] = self.peek(xfer.src);
        }
        self.ppu.tick(4, &self.vram, &self.oam, &self.interrupts);
    }

    pub fn attachCartridge(self: *Bus, cart: *Cartridge) void {
        self.cartridge = cart;
    }

    pub fn loadBootRom(self: *Bus, bytes: *const [boot_rom_size]u8) void {
        self.boot_rom = bytes.*;
        self.has_boot_rom = true;
        self.boot_rom_mapped = true;
    }

    /// Side-effect-free read for debuggers, disassemblers, and memory inspection.
    pub fn peek(self: *const Bus, addr: u16) u8 {
        return switch (addr) {
            0x0000...0x00FF => if (self.boot_rom_mapped)
                self.boot_rom[addr]
            else if (self.cartridge) |c|
                c.readRom(addr)
            else
                0xFF,
            0x0100...0x7FFF => if (self.cartridge) |c| c.readRom(addr) else 0xFF,
            0x8000...0x9FFF => self.vram[addr - 0x8000],
            0xA000...0xBFFF => if (self.cartridge) |c| c.readRam(addr) else 0xFF,
            0xC000...0xDFFF => self.wram[addr - 0xC000],
            0xE000...0xFDFF => self.wram[addr - 0xE000],
            0xFE00...0xFE9F => self.oam[addr - 0xFE00],
            0xFEA0...0xFEFF => 0x00,
            0xFF00...0xFF7F => switch (addr) {
                0xFF00 => self.joypad.read(),
                0xFF01 => self.serial.readSb(),
                0xFF02 => self.serial.readSc(),
                0xFF04 => self.timer.readDiv(),
                0xFF05 => self.timer.readTima(),
                0xFF06 => self.timer.readTma(),
                0xFF07 => self.timer.readTac(),
                0xFF0F => self.interrupts.readIf(),
                0xFF40...0xFF45, 0xFF47...0xFF4B => self.ppu.readReg(addr),
                0xFF46 => self.dma.read(),
                0xFF50 => if (self.boot_rom_mapped) 0xFE else 0xFF,
                else => self.io[addr - 0xFF00],
            },
            0xFF80...0xFFFE => self.hram[addr - 0xFF80],
            0xFFFF => self.interrupts.readIe(),
        };
    }

    pub fn read(self: *Bus, addr: u16) u8 {
        if (addr >= 0x8000 and addr <= 0x9FFF and self.ppu.isVramBlocked()) {
            return 0xFF;
        }
        if (addr >= 0xFE00 and addr <= 0xFE9F and (self.dma.isOamBlocked() or self.ppu.isOamBlocked())) {
            return 0xFF;
        }
        return self.peek(addr);
    }

    pub fn write(self: *Bus, addr: u16, val: u8) void {
        switch (addr) {
            0x0000...0x7FFF => if (self.cartridge) |c| c.writeRom(addr, val),
            0x8000...0x9FFF => {
                if (!self.ppu.isVramBlocked()) {
                    self.vram[addr - 0x8000] = val;
                }
            },
            0xA000...0xBFFF => if (self.cartridge) |c| c.writeRam(addr, val),
            0xC000...0xDFFF => self.wram[addr - 0xC000] = val,
            0xE000...0xFDFF => self.wram[addr - 0xE000] = val,
            0xFE00...0xFE9F => {
                if (!self.dma.isOamBlocked() and !self.ppu.isOamBlocked()) {
                    self.oam[addr - 0xFE00] = val;
                }
            },
            0xFEA0...0xFEFF => {},
            0xFF00...0xFF7F => switch (addr) {
                0xFF00 => self.joypad.write(val, &self.interrupts),
                0xFF01 => self.serial.writeSb(val),
                0xFF02 => self.serial.writeSc(val),
                0xFF04 => self.timer.writeDiv(),
                0xFF05 => self.timer.writeTima(val),
                0xFF06 => self.timer.writeTma(val),
                0xFF07 => self.timer.writeTac(val),
                0xFF0F => self.interrupts.writeIf(val),
                0xFF40...0xFF45, 0xFF47...0xFF4B => self.ppu.writeReg(addr, val, &self.interrupts),
                0xFF46 => self.dma.write(val),
                0xFF50 => {
                    if (self.boot_rom_mapped and (val & 0x01) != 0) {
                        self.boot_rom_mapped = false;
                    }
                },
                else => self.io[addr - 0xFF00] = val,
            },
            0xFF80...0xFFFE => self.hram[addr - 0xFF80] = val,
            0xFFFF => self.interrupts.writeIe(val),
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
    bus.write(0xFEA5, 0xFF);
    try std.testing.expectEqual(@as(u8, 0x00), bus.read(0xFEA5));
    bus.write16(0xFF80, 0xBEEF);
    try std.testing.expectEqual(@as(u16, 0xBEEF), bus.read16(0xFF80));
    bus.write(0xFFFF, 0x1F);
    try std.testing.expectEqual(@as(u8, 0x1F), bus.read(0xFFFF));
    bus.write(0xA010, 0x5A);
    try std.testing.expectEqual(@as(u8, 0x5A), bus.read(0xA010));
}

test "Boot ROM overlays 0x0000..0x00FF and unmaps permanently on 0xFF50 bit 0 write" {
    var rom: [32 * 1024]u8 = @splat(0x11);
    rom[0x0147] = 0x00;
    rom[0x0148] = 0x00;
    rom[0x0149] = 0x00;
    rom[0x0000] = 0xC3;
    rom[0x0100] = 0xAF;
    var empty_ram: [0]u8 = .{};
    var cart = try Cartridge.initBorrowed(&rom, &empty_ram);

    var bus = Bus.init(&cart);
    var boot: [256]u8 = @splat(0x00);
    boot[0x00] = 0x31;
    boot[0xFF] = 0xE0;
    bus.loadBootRom(&boot);

    try std.testing.expectEqual(@as(u8, 0x31), bus.read(0x0000));
    try std.testing.expectEqual(@as(u8, 0xE0), bus.read(0x00FF));
    try std.testing.expectEqual(@as(u8, 0xAF), bus.read(0x0100));
    try std.testing.expectEqual(@as(u8, 0xFE), bus.read(0xFF50));

    // Writing 0x00 keeps boot ROM mapped
    bus.write(0xFF50, 0x00);
    try std.testing.expectEqual(@as(u8, 0x31), bus.read(0x0000));

    // Writing 0x01 permanently unmaps boot ROM
    bus.write(0xFF50, 0x01);
    try std.testing.expectEqual(@as(u8, 0xC3), bus.read(0x0000));
    try std.testing.expectEqual(@as(u8, 0xFF), bus.read(0xFF50));

    // Writing 0x00 afterwards MUST NOT re-enable boot ROM
    bus.write(0xFF50, 0x00);
    try std.testing.expectEqual(@as(u8, 0xC3), bus.read(0x0000));
}
