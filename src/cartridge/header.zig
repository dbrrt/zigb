//! Game Boy cartridge header (`0x0100..0x014F`) parser and checksum utilities.
const std = @import("std");

pub const min_rom_size: usize = 0x0150;

pub const nintendo_logo = [48]u8{
    0xCE, 0xED, 0x66, 0x66, 0xCC, 0x0D, 0x00, 0x0B, 0x03, 0x73, 0x00, 0x83,
    0x00, 0x0C, 0x00, 0x0D, 0x00, 0x08, 0x11, 0x1F, 0x88, 0x89, 0x00, 0x0E,
    0xDC, 0xCC, 0x6E, 0xE6, 0xDD, 0xDD, 0xD9, 0x99, 0xBB, 0xBB, 0x67, 0x63,
    0x6E, 0x0E, 0xEC, 0xCC, 0xDD, 0xDC, 0x99, 0x9F, 0xBB, 0xB9, 0x33, 0x3E,
};

pub const MapperKind = enum {
    rom_only,
    mbc1,
    mbc2,
    mbc3,
    mbc5,
    unsupported,
};

pub const CgbSupport = enum {
    dmg_only,
    cgb_compatible,
    cgb_only,
};

pub const ParseError = error{
    RomTooSmall,
    UnsupportedRomSize,
    UnsupportedRamSize,
};

pub const CartridgeHeader = struct {
    title_buf: [16]u8,
    title_len: u8,
    cgb_flag: u8,
    cgb_support: CgbSupport,
    sgb_flag: u8,
    cartridge_type_code: u8,
    mapper: MapperKind,
    has_ram: bool,
    has_battery: bool,
    has_timer: bool,
    has_rumble: bool,
    rom_size_code: u8,
    rom_bytes: usize,
    rom_banks: u16,
    ram_size_code: u8,
    ram_bytes: usize,
    destination_code: u8,
    mask_rom_version: u8,
    logo_valid: bool,
    header_checksum: u8,
    computed_header_checksum: u8,
    header_checksum_valid: bool,
    global_checksum: u16,
    computed_global_checksum: u16,
    global_checksum_valid: bool,

    pub fn title(self: *const CartridgeHeader) []const u8 {
        return self.title_buf[0..self.title_len];
    }

    pub fn computeHeaderChecksum(rom: []const u8) u8 {
        var checksum: u8 = 0;
        for (rom[0x0134..0x014D]) |b| {
            checksum = checksum -% b -% 1;
        }
        return checksum;
    }

    pub fn computeGlobalChecksum(rom: []const u8) u16 {
        var sum: u16 = 0;
        for (rom, 0..) |b, idx| {
            if (idx == 0x014E or idx == 0x014F) continue;
            sum +%= b;
        }
        return sum;
    }

    pub fn decodeRomBytes(code: u8) ParseError!usize {
        return switch (code) {
            0x00...0x08 => (@as(usize, 32 * 1024) << @intCast(code)),
            0x52 => 72 * 16 * 1024,
            0x53 => 80 * 16 * 1024,
            0x54 => 96 * 16 * 1024,
            else => error.UnsupportedRomSize,
        };
    }

    pub fn decodeRamBytes(code: u8, mapper: MapperKind) ParseError!usize {
        if (mapper == .mbc2) return 512;
        return switch (code) {
            0x00 => 0,
            0x01 => 2 * 1024,
            0x02 => 8 * 1024,
            0x03 => 32 * 1024,
            0x04 => 128 * 1024,
            0x05 => 64 * 1024,
            else => error.UnsupportedRamSize,
        };
    }

    pub fn parse(rom: []const u8) ParseError!CartridgeHeader {
        if (rom.len < min_rom_size) return error.RomTooSmall;

        const cgb_flag = rom[0x0143];
        const cgb_support: CgbSupport = if (cgb_flag == 0xC0)
            .cgb_only
        else if ((cgb_flag & 0x80) != 0)
            .cgb_compatible
        else
            .dmg_only;

        const max_title_len: usize = if (cgb_support == .dmg_only) 16 else 15;
        var title_buf: [16]u8 = @splat(0);
        var title_len: u8 = 0;
        for (rom[0x0134 .. 0x0134 + max_title_len]) |ch| {
            if (ch == 0) break;
            title_buf[title_len] = if (ch >= 0x20 and ch <= 0x7E) ch else '?';
            title_len += 1;
        }

        const type_code = rom[0x0147];
        const mapper: MapperKind = switch (type_code) {
            0x00, 0x08, 0x09 => .rom_only,
            0x01, 0x02, 0x03 => .mbc1,
            0x05, 0x06 => .mbc2,
            0x0F, 0x10, 0x11, 0x12, 0x13 => .mbc3,
            0x19, 0x1A, 0x1B, 0x1C, 0x1D, 0x1E => .mbc5,
            else => .unsupported,
        };

        const has_ram = switch (type_code) {
            0x02, 0x03, 0x05, 0x06, 0x08, 0x09, 0x10, 0x12, 0x13, 0x1A, 0x1B, 0x1D, 0x1E => true,
            else => false,
        };
        const has_battery = switch (type_code) {
            0x03, 0x06, 0x09, 0x0F, 0x10, 0x13, 0x1B, 0x1E => true,
            else => false,
        };
        const has_timer = switch (type_code) {
            0x0F, 0x10 => true,
            else => false,
        };
        const has_rumble = switch (type_code) {
            0x1C, 0x1D, 0x1E => true,
            else => false,
        };

        const rom_size_code = rom[0x0148];
        const rom_bytes = try decodeRomBytes(rom_size_code);
        const rom_banks: u16 = @intCast(rom_bytes / (16 * 1024));

        const ram_size_code = rom[0x0149];
        const ram_bytes = try decodeRamBytes(ram_size_code, mapper);

        const logo_valid = std.mem.eql(u8, rom[0x0104..0x0134], &nintendo_logo);
        const header_checksum = rom[0x014D];
        const computed_header = computeHeaderChecksum(rom);
        const global_checksum = (@as(u16, rom[0x014E]) << 8) | @as(u16, rom[0x014F]);
        const computed_global = computeGlobalChecksum(rom);

        return .{
            .title_buf = title_buf,
            .title_len = title_len,
            .cgb_flag = cgb_flag,
            .cgb_support = cgb_support,
            .sgb_flag = rom[0x0146],
            .cartridge_type_code = type_code,
            .mapper = mapper,
            .has_ram = has_ram,
            .has_battery = has_battery,
            .has_timer = has_timer,
            .has_rumble = has_rumble,
            .rom_size_code = rom_size_code,
            .rom_bytes = rom_bytes,
            .rom_banks = rom_banks,
            .ram_size_code = ram_size_code,
            .ram_bytes = ram_bytes,
            .destination_code = rom[0x014A],
            .mask_rom_version = rom[0x014C],
            .logo_valid = logo_valid,
            .header_checksum = header_checksum,
            .computed_header_checksum = computed_header,
            .header_checksum_valid = header_checksum == computed_header,
            .global_checksum = global_checksum,
            .computed_global_checksum = computed_global,
            .global_checksum_valid = global_checksum == computed_global,
        };
    }
};

test "CartridgeHeader parses title, mapper traits, sizes, and checksums" {
    var rom: [32 * 1024]u8 = @splat(0);
    @memcpy(rom[0x0104..0x0134], &nintendo_logo);
    @memcpy(rom[0x0134..0x013A], "ZIGBOY");
    rom[0x0143] = 0x80; // CGB compatible
    rom[0x0147] = 0x13; // MBC3+RAM+BATTERY
    rom[0x0148] = 0x02; // 128 KiB (8 banks)
    rom[0x0149] = 0x03; // 32 KiB RAM
    rom[0x014D] = CartridgeHeader.computeHeaderChecksum(&rom);
    const gsum = CartridgeHeader.computeGlobalChecksum(&rom);
    rom[0x014E] = @truncate(gsum >> 8);
    rom[0x014F] = @truncate(gsum);

    const hdr = try CartridgeHeader.parse(&rom);
    try std.testing.expectEqualStrings("ZIGBOY", hdr.title());
    try std.testing.expectEqual(CgbSupport.cgb_compatible, hdr.cgb_support);
    try std.testing.expectEqual(MapperKind.mbc3, hdr.mapper);
    try std.testing.expect(hdr.has_ram);
    try std.testing.expect(hdr.has_battery);
    try std.testing.expect(!hdr.has_timer);
    try std.testing.expectEqual(@as(usize, 128 * 1024), hdr.rom_bytes);
    try std.testing.expectEqual(@as(u16, 8), hdr.rom_banks);
    try std.testing.expectEqual(@as(usize, 32 * 1024), hdr.ram_bytes);
    try std.testing.expect(hdr.logo_valid);
    try std.testing.expect(hdr.header_checksum_valid);
    try std.testing.expect(hdr.global_checksum_valid);
}

test "CartridgeHeader rejects truncated buffers" {
    const tiny = [_]u8{0} ** 16;
    try std.testing.expectError(error.RomTooSmall, CartridgeHeader.parse(&tiny));
}
