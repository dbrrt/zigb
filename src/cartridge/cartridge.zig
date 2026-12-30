//! Cartridge container and mapper dispatch (starting with ROM-Only / No-MBC).
const std = @import("std");
const header_mod = @import("header.zig");
pub const CartridgeHeader = header_mod.CartridgeHeader;
pub const MapperKind = header_mod.MapperKind;

pub const LoadError = header_mod.ParseError || std.mem.Allocator.Error || error{
    UnsupportedMapper,
};

pub const MapperState = union(enum) {
    rom_only: void,
};

pub const Cartridge = struct {
    allocator: ?std.mem.Allocator,
    header: CartridgeHeader,
    rom: []const u8,
    ram: []u8,
    owns_memory: bool,
    state: MapperState,

    pub fn init(allocator: std.mem.Allocator, rom_bytes: []const u8) LoadError!Cartridge {
        const hdr = try CartridgeHeader.parse(rom_bytes);
        const state: MapperState = switch (hdr.mapper) {
            .rom_only => .{ .rom_only = {} },
            else => return error.UnsupportedMapper,
        };

        const rom_copy = try allocator.dupe(u8, rom_bytes);
        errdefer allocator.free(rom_copy);

        const ram_buf: []u8 = if (hdr.ram_bytes > 0) try allocator.alloc(u8, hdr.ram_bytes) else &.{};
        if (ram_buf.len > 0) @memset(ram_buf, 0);

        return .{
            .allocator = allocator,
            .header = hdr,
            .rom = rom_copy,
            .ram = ram_buf,
            .owns_memory = true,
            .state = state,
        };
    }

    /// Borrowed initializer for zero-heap tests with ROM-Only images.
    pub fn initBorrowed(rom_bytes: []const u8, ram_bytes: []u8) LoadError!Cartridge {
        const hdr = try CartridgeHeader.parse(rom_bytes);
        const state: MapperState = switch (hdr.mapper) {
            .rom_only => .{ .rom_only = {} },
            else => return error.UnsupportedMapper,
        };
        return .{
            .allocator = null,
            .header = hdr,
            .rom = rom_bytes,
            .ram = ram_bytes,
            .owns_memory = false,
            .state = state,
        };
    }

    pub fn deinit(self: *Cartridge) void {
        if (self.owns_memory) {
            if (self.allocator) |alloc| {
                alloc.free(self.rom);
                if (self.ram.len > 0) alloc.free(self.ram);
            }
        }
        self.* = undefined;
    }

    pub fn readRom(self: *const Cartridge, addr: u16) u8 {
        return switch (self.state) {
            .rom_only => {
                const idx: usize = addr;
                return if (idx < self.rom.len) self.rom[idx] else 0xFF;
            },
        };
    }

    pub fn writeRom(self: *Cartridge, addr: u16, val: u8) void {
        _ = addr;
        _ = val;
        switch (self.state) {
            .rom_only => {},
        }
    }

    pub fn readRam(self: *const Cartridge, addr: u16) u8 {
        if (addr < 0xA000 or addr > 0xBFFF) return 0xFF;
        const offset: usize = addr - 0xA000;
        return switch (self.state) {
            .rom_only => if (offset < self.ram.len) self.ram[offset] else 0xFF,
        };
    }

    pub fn writeRam(self: *Cartridge, addr: u16, val: u8) void {
        if (addr < 0xA000 or addr > 0xBFFF) return;
        const offset: usize = addr - 0xA000;
        switch (self.state) {
            .rom_only => {
                if (offset < self.ram.len) self.ram[offset] = val;
            },
        }
    }
};

test "ROM-only cartridge maps 32 KiB ROM and optional 8 KiB SRAM without leaks" {
    var rom: [32 * 1024]u8 = @splat(0);
    @memcpy(rom[0x0104..0x0134], &header_mod.nintendo_logo);
    @memcpy(rom[0x0134..0x013A], "TETRIS");
    rom[0x0147] = 0x08; // ROM+RAM
    rom[0x0148] = 0x00; // 32 KiB
    rom[0x0149] = 0x02; // 8 KiB RAM
    rom[0x0150] = 0x3E;
    rom[0x7FFF] = 0xC9;
    rom[0x014D] = CartridgeHeader.computeHeaderChecksum(&rom);

    var cart = try Cartridge.init(std.testing.allocator, &rom);
    defer cart.deinit();

    try std.testing.expectEqual(@as(u8, 0x3E), cart.readRom(0x0150));
    try std.testing.expectEqual(@as(u8, 0xC9), cart.readRom(0x7FFF));
    cart.writeRom(0x0150, 0x00); // Ignored on ROM-only
    try std.testing.expectEqual(@as(u8, 0x3E), cart.readRom(0x0150));

    cart.writeRam(0xA000, 0x42);
    cart.writeRam(0xBFFF, 0x99);
    try std.testing.expectEqual(@as(u8, 0x42), cart.readRam(0xA000));
    try std.testing.expectEqual(@as(u8, 0x99), cart.readRam(0xBFFF));
}

test "ROM-only cartridge without SRAM returns open-bus 0xFF on 0xA000..0xBFFF" {
    var rom: [32 * 1024]u8 = @splat(0);
    rom[0x0147] = 0x00;
    rom[0x0148] = 0x00;
    rom[0x0149] = 0x00;

    var cart = try Cartridge.init(std.testing.allocator, &rom);
    defer cart.deinit();

    cart.writeRam(0xA123, 0x55);
    try std.testing.expectEqual(@as(u8, 0xFF), cart.readRam(0xA123));
}
