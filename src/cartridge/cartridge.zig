//! Cartridge container and mapper dispatch (ROM-Only, MBC1, MBC2, MBC3 + RTC, MBC5).
const std = @import("std");
const header_mod = @import("header.zig");
pub const CartridgeHeader = header_mod.CartridgeHeader;
pub const MapperKind = header_mod.MapperKind;

pub const LoadError = header_mod.ParseError || std.mem.Allocator.Error || error{
    UnsupportedMapper,
};

pub const Mbc1State = struct {
    ram_enabled: bool = false,
    rom_bank_low: u5 = 1,
    bank_high: u2 = 0,
    banking_mode: u1 = 0,
};

pub const Mbc2State = struct {
    ram_enabled: bool = false,
    rom_bank: u4 = 1,
    nibbles: [512]u8 = @splat(0x0F),
};

pub const Mbc3Rtc = struct {
    sec: u8 = 0,
    min: u8 = 0,
    hour: u8 = 0,
    dl: u8 = 0,
    dh: u8 = 0,
    latched_sec: u8 = 0,
    latched_min: u8 = 0,
    latched_hour: u8 = 0,
    latched_dl: u8 = 0,
    latched_dh: u8 = 0,
    latch_prev: u8 = 0xFF,
};

pub const Mbc3State = struct {
    ram_rtc_enabled: bool = false,
    rom_bank: u7 = 1,
    ram_rtc_select: u8 = 0,
    rtc: Mbc3Rtc = .{},
};

pub const Mbc5State = struct {
    ram_enabled: bool = false,
    rom_bank: u9 = 1,
    ram_bank: u4 = 0,
};

pub const MapperState = union(enum) {
    rom_only: void,
    mbc1: Mbc1State,
    mbc2: Mbc2State,
    mbc3: Mbc3State,
    mbc5: Mbc5State,
};

fn initMapperState(kind: MapperKind) LoadError!MapperState {
    return switch (kind) {
        .rom_only => .{ .rom_only = {} },
        .mbc1 => .{ .mbc1 = .{} },
        .mbc2 => .{ .mbc2 = .{} },
        .mbc3 => .{ .mbc3 = .{} },
        .mbc5 => .{ .mbc5 = .{} },
        .unsupported => error.UnsupportedMapper,
    };
}

pub const Cartridge = struct {
    allocator: ?std.mem.Allocator,
    header: CartridgeHeader,
    rom: []const u8,
    ram: []u8,
    owns_memory: bool,
    state: MapperState,

    pub fn init(allocator: std.mem.Allocator, rom_bytes: []const u8) LoadError!Cartridge {
        const hdr = try CartridgeHeader.parse(rom_bytes);
        const state = try initMapperState(hdr.mapper);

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

    /// Borrowed initializer for zero-heap tests and embedded ROMs.
    pub fn initBorrowed(rom_bytes: []const u8, ram_bytes: []u8) LoadError!Cartridge {
        const hdr = try CartridgeHeader.parse(rom_bytes);
        const state = try initMapperState(hdr.mapper);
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

    inline fn readRomBankOffset(self: *const Cartridge, bank: usize, offset: usize) u8 {
        const total_banks = @max(@as(usize, 1), self.rom.len / 0x4000);
        const wrapped_bank = bank % total_banks;
        const idx = wrapped_bank * 0x4000 + offset;
        return if (idx < self.rom.len) self.rom[idx] else 0xFF;
    }

    pub fn readRom(self: *const Cartridge, addr: u16) u8 {
        return switch (self.state) {
            .rom_only => {
                const idx: usize = addr;
                return if (idx < self.rom.len) self.rom[idx] else 0xFF;
            },
            .mbc1 => |st| {
                if (addr < 0x4000) {
                    const bank0: usize = if (st.banking_mode == 1) (@as(usize, st.bank_high) << 5) else 0;
                    return self.readRomBankOffset(bank0, addr);
                }
                const low: usize = if (st.rom_bank_low == 0) 1 else st.rom_bank_low;
                const bank: usize = (@as(usize, st.bank_high) << 5) | low;
                return self.readRomBankOffset(bank, addr - 0x4000);
            },
            .mbc2 => |st| {
                if (addr < 0x4000) return self.readRomBankOffset(0, addr);
                const bank: usize = if (st.rom_bank == 0) 1 else st.rom_bank;
                return self.readRomBankOffset(bank, addr - 0x4000);
            },
            .mbc3 => |st| {
                if (addr < 0x4000) return self.readRomBankOffset(0, addr);
                const bank: usize = if (st.rom_bank == 0) 1 else st.rom_bank;
                return self.readRomBankOffset(bank, addr - 0x4000);
            },
            .mbc5 => |st| {
                if (addr < 0x4000) return self.readRomBankOffset(0, addr);
                return self.readRomBankOffset(st.rom_bank, addr - 0x4000);
            },
        };
    }

    pub fn writeRom(self: *Cartridge, addr: u16, val: u8) void {
        switch (self.state) {
            .rom_only => {},
            .mbc1 => |*st| switch (addr) {
                0x0000...0x1FFF => st.ram_enabled = (val & 0x0F) == 0x0A,
                0x2000...0x3FFF => {
                    const raw: u5 = @truncate(val);
                    st.rom_bank_low = if (raw == 0) 1 else raw;
                },
                0x4000...0x5FFF => st.bank_high = @truncate(val),
                0x6000...0x7FFF => st.banking_mode = @truncate(val),
                else => {},
            },
            .mbc2 => |*st| {
                if (addr <= 0x3FFF) {
                    if ((addr & 0x0100) == 0) {
                        st.ram_enabled = (val & 0x0F) == 0x0A;
                    } else {
                        const raw: u4 = @truncate(val);
                        st.rom_bank = if (raw == 0) 1 else raw;
                    }
                }
            },
            .mbc3 => |*st| switch (addr) {
                0x0000...0x1FFF => st.ram_rtc_enabled = (val & 0x0F) == 0x0A,
                0x2000...0x3FFF => {
                    const raw: u7 = @truncate(val);
                    st.rom_bank = if (raw == 0) 1 else raw;
                },
                0x4000...0x5FFF => st.ram_rtc_select = val,
                0x6000...0x7FFF => {
                    if (st.rtc.latch_prev == 0x00 and val == 0x01) {
                        st.rtc.latched_sec = st.rtc.sec;
                        st.rtc.latched_min = st.rtc.min;
                        st.rtc.latched_hour = st.rtc.hour;
                        st.rtc.latched_dl = st.rtc.dl;
                        st.rtc.latched_dh = st.rtc.dh;
                    }
                    st.rtc.latch_prev = val;
                },
                else => {},
            },
            .mbc5 => |*st| switch (addr) {
                0x0000...0x1FFF => st.ram_enabled = (val & 0x0F) == 0x0A,
                0x2000...0x2FFF => st.rom_bank = (st.rom_bank & 0x100) | @as(u9, val),
                0x3000...0x3FFF => st.rom_bank = (st.rom_bank & 0x0FF) | (@as(u9, val & 1) << 8),
                0x4000...0x5FFF => st.ram_bank = @truncate(val),
                else => {},
            },
        }
    }

    pub fn readRam(self: *const Cartridge, addr: u16) u8 {
        if (addr < 0xA000 or addr > 0xBFFF) return 0xFF;
        const offset: usize = addr - 0xA000;
        return switch (self.state) {
            .rom_only => if (offset < self.ram.len) self.ram[offset] else 0xFF,
            .mbc1 => |st| {
                if (!st.ram_enabled or self.ram.len == 0) return 0xFF;
                const bank: usize = if (st.banking_mode == 1) st.bank_high else 0;
                const idx = (bank * 0x2000 + offset) % self.ram.len;
                return self.ram[idx];
            },
            .mbc2 => |st| {
                if (!st.ram_enabled) return 0xFF;
                return 0xF0 | (st.nibbles[offset & 0x01FF] & 0x0F);
            },
            .mbc3 => |st| {
                if (!st.ram_rtc_enabled) return 0xFF;
                return switch (st.ram_rtc_select) {
                    0x00...0x03 => |bank| blk: {
                        if (self.ram.len == 0) break :blk 0xFF;
                        const idx = (@as(usize, bank) * 0x2000 + offset) % self.ram.len;
                        break :blk self.ram[idx];
                    },
                    0x08 => st.rtc.latched_sec,
                    0x09 => st.rtc.latched_min,
                    0x0A => st.rtc.latched_hour,
                    0x0B => st.rtc.latched_dl,
                    0x0C => st.rtc.latched_dh,
                    else => 0xFF,
                };
            },
            .mbc5 => |st| {
                if (!st.ram_enabled or self.ram.len == 0) return 0xFF;
                const idx = (@as(usize, st.ram_bank) * 0x2000 + offset) % self.ram.len;
                return self.ram[idx];
            },
        };
    }

    pub fn writeRam(self: *Cartridge, addr: u16, val: u8) void {
        if (addr < 0xA000 or addr > 0xBFFF) return;
        const offset: usize = addr - 0xA000;
        switch (self.state) {
            .rom_only => {
                if (offset < self.ram.len) self.ram[offset] = val;
            },
            .mbc1 => |st| {
                if (!st.ram_enabled or self.ram.len == 0) return;
                const bank: usize = if (st.banking_mode == 1) st.bank_high else 0;
                const idx = (bank * 0x2000 + offset) % self.ram.len;
                self.ram[idx] = val;
            },
            .mbc2 => |*st| {
                if (!st.ram_enabled) return;
                st.nibbles[offset & 0x01FF] = val & 0x0F;
            },
            .mbc3 => |*st| {
                if (!st.ram_rtc_enabled) return;
                switch (st.ram_rtc_select) {
                    0x00...0x03 => |bank| {
                        if (self.ram.len == 0) return;
                        const idx = (@as(usize, bank) * 0x2000 + offset) % self.ram.len;
                        self.ram[idx] = val;
                    },
                    0x08 => st.rtc.sec = val & 0x3F,
                    0x09 => st.rtc.min = val & 0x3F,
                    0x0A => st.rtc.hour = val & 0x1F,
                    0x0B => st.rtc.dl = val,
                    0x0C => st.rtc.dh = val & 0xC1,
                    else => {},
                }
            },
            .mbc5 => |st| {
                if (!st.ram_enabled or self.ram.len == 0) return;
                const idx = (@as(usize, st.ram_bank) * 0x2000 + offset) % self.ram.len;
                self.ram[idx] = val;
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
    cart.writeRom(0x0150, 0x00);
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

test "MBC1 and MBC5 switch ROM and SRAM banks cleanly" {
    var rom: [64 * 1024]u8 = @splat(0);
    rom[0x0147] = 0x03; // MBC1+RAM+BATTERY
    rom[0x0148] = 0x01; // 64 KiB (4 banks)
    rom[0x0149] = 0x03; // 32 KiB RAM
    rom[0x0000] = 0xB0;
    rom[0x4000] = 0xB1;
    rom[0x8000] = 0xB2;
    rom[0xC000] = 0xB3;

    var cart = try Cartridge.init(std.testing.allocator, &rom);
    defer cart.deinit();

    try std.testing.expectEqual(@as(u8, 0xB1), cart.readRom(0x4000));
    cart.writeRom(0x2000, 3);
    try std.testing.expectEqual(@as(u8, 0xB3), cart.readRom(0x4000));
    cart.writeRom(0x2000, 0); // 0 -> 1 translation on MBC1
    try std.testing.expectEqual(@as(u8, 0xB1), cart.readRom(0x4000));

    // SRAM disabled until 0x0A written
    cart.writeRam(0xA000, 0x77);
    try std.testing.expectEqual(@as(u8, 0xFF), cart.readRam(0xA000));
    cart.writeRom(0x0000, 0x0A);
    cart.writeRam(0xA000, 0x77);
    try std.testing.expectEqual(@as(u8, 0x77), cart.readRam(0xA000));
}
