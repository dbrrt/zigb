//! Top-level headless Game Boy (DMG-01) emulator orchestrator and built-in demo ROM.
const std = @import("std");
const types = @import("types.zig");
const Cartridge = @import("cartridge/cartridge.zig").Cartridge;
const LoadError = @import("cartridge/cartridge.zig").LoadError;
const CartridgeHeader = @import("cartridge/header.zig").CartridgeHeader;
const header_mod = @import("cartridge/header.zig");
const Bus = @import("bus/bus.zig").Bus;
const Cpu = @import("cpu/cpu.zig").Cpu;
const Ppu = @import("ppu/ppu.zig").Ppu;
const Timer = @import("io/timer.zig").Timer;

pub const Rgba = extern struct {
    r: u8,
    g: u8,
    b: u8,
    a: u8,
};

/// Classic DMG-01 LCD olive-green 4-shade palette.
pub const dmg_palette = [4]Rgba{
    .{ .r = 0x9B, .g = 0xBC, .b = 0x0F, .a = 0xFF }, // Shade 0 (lightest)
    .{ .r = 0x8B, .g = 0xAC, .b = 0x0F, .a = 0xFF }, // Shade 1
    .{ .r = 0x30, .g = 0x62, .b = 0x30, .a = 0xFF }, // Shade 2
    .{ .r = 0x0F, .g = 0x38, .b = 0x0F, .a = 0xFF }, // Shade 3 (darkest)
};

pub const Buttons = struct {
    a: bool = false,
    b: bool = false,
    select: bool = false,
    start: bool = false,
    up: bool = false,
    down: bool = false,
    left: bool = false,
    right: bool = false,
};

pub const GameBoy = struct {
    cartridge: Cartridge,
    bus: Bus,
    cpu: Cpu,

    pub fn init(allocator: std.mem.Allocator, rom_bytes: []const u8) LoadError!GameBoy {
        const cart = try Cartridge.init(allocator, rom_bytes);
        var bus = Bus.init(null);
        bus.ppu = Ppu.initPostBootDmg();
        bus.timer = Timer.initPostBootDmg();
        bus.interrupts.if_reg = 0xE1;
        return .{
            .cartridge = cart,
            .bus = bus,
            .cpu = Cpu.initPostBootDmg(),
        };
    }

    pub fn initBorrowed(rom_bytes: []const u8, ram_bytes: []u8) LoadError!GameBoy {
        const cart = try Cartridge.initBorrowed(rom_bytes, ram_bytes);
        var bus = Bus.init(null);
        bus.ppu = Ppu.initPostBootDmg();
        bus.timer = Timer.initPostBootDmg();
        bus.interrupts.if_reg = 0xE1;
        return .{
            .cartridge = cart,
            .bus = bus,
            .cpu = Cpu.initPostBootDmg(),
        };
    }

    pub fn deinit(self: *GameBoy) void {
        self.bus.cartridge = null;
        self.cartridge.deinit();
        self.* = undefined;
    }

    inline fn bindBus(self: *GameBoy) void {
        self.bus.cartridge = &self.cartridge;
    }

    pub fn setButtons(self: *GameBoy, buttons: Buttons) void {
        const ic = &self.bus.interrupts;
        self.bus.joypad.setButton(.a, buttons.a, ic);
        self.bus.joypad.setButton(.b, buttons.b, ic);
        self.bus.joypad.setButton(.select, buttons.select, ic);
        self.bus.joypad.setButton(.start, buttons.start, ic);
        self.bus.joypad.setButton(.up, buttons.up, ic);
        self.bus.joypad.setButton(.down, buttons.down, ic);
        self.bus.joypad.setButton(.left, buttons.left, ic);
        self.bus.joypad.setButton(.right, buttons.right, ic);
    }

    pub fn stepInstruction(self: *GameBoy) u32 {
        self.bindBus();
        return self.cpu.step(&self.bus);
    }

    /// Advance emulation until the next VBlank frame completes (or 70,224 T-cycles if LCD is off).
    pub fn stepFrame(self: *GameBoy) void {
        self.bindBus();
        _ = self.bus.ppu.consumeFrameReady();
        var elapsed: u32 = 0;
        const max_t_cycles: u32 = types.dots_per_frame * 2;
        while (elapsed < max_t_cycles) {
            elapsed += self.cpu.step(&self.bus);
            if (self.bus.ppu.consumeFrameReady()) return;
            if (!self.bus.ppu.isLcdEnabled() and elapsed >= types.dots_per_frame) return;
        }
    }

    pub inline fn framebuffer(self: *const GameBoy) *const [types.lcd_pixels]types.Shade {
        return self.bus.ppu.framebuffer();
    }

    pub fn renderRgba(self: *const GameBoy, out_pixels: *[types.lcd_pixels]Rgba) void {
        const shades = self.bus.ppu.framebuffer();
        for (shades, out_pixels) |shade, *dst| {
            dst.* = dmg_palette[shade];
        }
    }
};

/// Build a self-contained 32 KiB playable DMG homebrew demo ROM ("ZIGB DEMO").
pub fn buildDemoRom() [32 * 1024]u8 {
    var rom: [32 * 1024]u8 = @splat(0x00);

    // Entry point 0x0100: NOP; JP 0x0150
    rom[0x0100] = 0x00;
    rom[0x0101] = 0xC3;
    rom[0x0102] = 0x50;
    rom[0x0103] = 0x01;

    @memcpy(rom[0x0104..0x0134], &header_mod.nintendo_logo);
    @memcpy(rom[0x0134..0x013D], "ZIGB DEMO");
    rom[0x0147] = 0x00; // ROM ONLY
    rom[0x0148] = 0x00; // 32 KiB
    rom[0x0149] = 0x00; // No RAM
    rom[0x014D] = CartridgeHeader.computeHeaderChecksum(&rom);

    // 2bpp tile data at 0x0400 (9 tiles * 16 bytes = 144 bytes)
    const tiles = [9][16]u8{
        // Tile 0: solid shade 0
        @splat(0x00),
        // Tile 1: framed border block (shade 3 outline, shade 2 fill)
        .{
            0xFF, 0xFF, 0x81, 0xFF, 0xBD, 0xC3, 0xBD, 0xC3,
            0xBD, 0xC3, 0xBD, 0xC3, 0x81, 0xFF, 0xFF, 0xFF,
        },
        // Tile 2: subtle background grid dot (shade 1 center dot)
        .{
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        },
        // Tile 3: 'Z' (shade 3)
        .{
            0x7E, 0x7E, 0x06, 0x06, 0x0C, 0x0C, 0x18, 0x18,
            0x30, 0x30, 0x60, 0x60, 0x7E, 0x7E, 0x00, 0x00,
        },
        // Tile 4: 'I' (shade 3)
        .{
            0x7E, 0x7E, 0x18, 0x18, 0x18, 0x18, 0x18, 0x18,
            0x18, 0x18, 0x18, 0x18, 0x7E, 0x7E, 0x00, 0x00,
        },
        // Tile 5: 'G' (shade 3)
        .{
            0x3C, 0x3C, 0x66, 0x66, 0x60, 0x60, 0x6E, 0x6E,
            0x66, 0x66, 0x66, 0x66, 0x3E, 0x3E, 0x00, 0x00,
        },
        // Tile 6: 'B' (shade 3)
        .{
            0x7C, 0x7C, 0x66, 0x66, 0x66, 0x66, 0x7C, 0x7C,
            0x66, 0x66, 0x66, 0x66, 0x7C, 0x7C, 0x00, 0x00,
        },
        // Tile 7: Sprite cursor (outlined diamond, shades 2 & 3)
        .{
            0x18, 0x18, 0x24, 0x3C, 0x42, 0x7E, 0x99, 0xE7,
            0x99, 0xE7, 0x42, 0x7E, 0x24, 0x3C, 0x18, 0x18,
        },
        // Tile 8: Sprite cursor active (solid diamond when A is held)
        .{
            0x18, 0x18, 0x3C, 0x3C, 0x7E, 0x7E, 0xFF, 0xFF,
            0xFF, 0xFF, 0x7E, 0x7E, 0x3C, 0x3C, 0x18, 0x18,
        },
    };
    for (tiles, 0..) |tile, ti| {
        @memcpy(rom[0x0400 + ti * 16 ..][0..16], &tile);
    }

    // Precomputed 20x18 visible BG tilemap at 0x0500 (360 bytes)
    var map_idx: usize = 0x0500;
    for (0..18) |ry| {
        for (0..20) |rx| {
            var tid: u8 = 2; // subtle dot
            if (ry == 0 or ry == 17 or rx == 0 or rx == 19) {
                tid = 1; // border
            } else if (ry == 3 and rx >= 8 and rx <= 11) {
                tid = @intCast(3 + (rx - 8)); // "ZIGB"
            }
            rom[map_idx] = tid;
            map_idx += 1;
        }
    }

    // Assemble SM83 code at 0x0150
    var pc: usize = 0x0150;
    const emit = struct {
        fn b(buf: *[32 * 1024]u8, idx: *usize, bytes: []const u8) void {
            @memcpy(buf[idx.*..][0..bytes.len], bytes);
            idx.* += bytes.len;
        }
    }.b;

    // DI; LD SP, 0xFFFE
    emit(&rom, &pc, &.{ 0xF3, 0x31, 0xFE, 0xFF });

    // Wait VBlank (LY >= 144), then turn LCD off
    const wait_vb_init = pc;
    emit(&rom, &pc, &.{ 0xF0, 0x44, 0xFE, 144 }); // LDH A,(0x44); CP 144
    const jr_back1: u8 = @bitCast(@as(i8, @intCast(@as(isize, @intCast(wait_vb_init)) - @as(isize, @intCast(pc + 2)))));
    emit(&rom, &pc, &.{ 0x38, jr_back1 }); // JR C, wait_vb_init
    emit(&rom, &pc, &.{ 0xAF, 0xE0, 0x40 }); // XOR A; LDH (0x40), A

    // Copy 144 bytes from 0x0400 to 0x8000 (HL=0x0400, DE=0x8000, B=144)
    emit(&rom, &pc, &.{ 0x21, 0x00, 0x04, 0x11, 0x00, 0x80, 0x06, 144 });
    const copy_tiles = pc;
    emit(&rom, &pc, &.{ 0x2A, 0x12, 0x13, 0x05 }); // LD A,(HL+); LD (DE),A; INC DE; DEC B
    const jr_tiles: u8 = @bitCast(@as(i8, @intCast(@as(isize, @intCast(copy_tiles)) - @as(isize, @intCast(pc + 2)))));
    emit(&rom, &pc, &.{ 0x20, jr_tiles }); // JR NZ, copy_tiles

    // Clear 0x9800..0x9BFF (1024 bytes = 4 * 256) to 0
    emit(&rom, &pc, &.{ 0x21, 0x00, 0x98, 0x0E, 4, 0x06, 0, 0xAF }); // HL=0x9800, C=4, B=0, A=0
    const clr_map = pc;
    emit(&rom, &pc, &.{ 0x22, 0x05 }); // LD (HL+),A; DEC B
    const jr_clr_b: u8 = @bitCast(@as(i8, @intCast(@as(isize, @intCast(clr_map)) - @as(isize, @intCast(pc + 2)))));
    emit(&rom, &pc, &.{ 0x20, jr_clr_b, 0x0D }); // JR NZ, clr_map; DEC C
    const jr_clr_c: u8 = @bitCast(@as(i8, @intCast(@as(isize, @intCast(clr_map)) - @as(isize, @intCast(pc + 2)))));
    emit(&rom, &pc, &.{ 0x20, jr_clr_c });

    // Copy 18 rows of 20 tiles from 0x0500 (DE) into 0x9800 (HL), advancing HL by 12 after each row
    emit(&rom, &pc, &.{ 0x11, 0x00, 0x05, 0x21, 0x00, 0x98, 0x0E, 18 }); // DE=0x0500, HL=0x9800, C=18
    const row_loop = pc;
    emit(&rom, &pc, &.{ 0x06, 20 }); // LD B, 20
    const col_loop = pc;
    emit(&rom, &pc, &.{ 0x1A, 0x22, 0x13, 0x05 }); // LD A,(DE); LD (HL+),A; INC DE; DEC B
    const jr_col: u8 = @bitCast(@as(i8, @intCast(@as(isize, @intCast(col_loop)) - @as(isize, @intCast(pc + 2)))));
    emit(&rom, &pc, &.{ 0x20, jr_col }); // JR NZ, col_loop
    // HL += 12 (push DE, LD DE,12, ADD HL,DE, pop DE)
    emit(&rom, &pc, &.{ 0xD5, 0x11, 12, 0, 0x19, 0xD1, 0x0D }); // DEC C
    const jr_row: u8 = @bitCast(@as(i8, @intCast(@as(isize, @intCast(row_loop)) - @as(isize, @intCast(pc + 2)))));
    emit(&rom, &pc, &.{ 0x20, jr_row });

    // Clear OAM (0xFE00, 160 bytes)
    emit(&rom, &pc, &.{ 0x21, 0x00, 0xFE, 0x06, 160, 0xAF });
    const clr_oam = pc;
    emit(&rom, &pc, &.{ 0x22, 0x05 });
    const jr_oam: u8 = @bitCast(@as(i8, @intCast(@as(isize, @intCast(clr_oam)) - @as(isize, @intCast(pc + 2)))));
    emit(&rom, &pc, &.{ 0x20, jr_oam });

    // Init player Y=88 (0xFF80), X=84 (0xFF81), Sprite 0 at 0xFE00
    emit(&rom, &pc, &.{
        0x3E, 88, 0xE0, 0x80, 0xEA, 0x00, 0xFE, // Y=88 -> HRAM 0xFF80 & OAM[0]
        0x3E, 84, 0xE0, 0x81, 0xEA, 0x01, 0xFE, // X=84 -> HRAM 0xFF81 & OAM[1]
        0x3E, 7, 0xEA, 0x02, 0xFE, // Tile=7 -> OAM[2]
        0xAF, 0xE0, 0x42, 0xE0, 0x43, // SCY=0, SCX=0
        0x3E, 0xE4, 0xE0, 0x47, 0xE0, 0x48, // BGP=0xE4, OBP0=0xE4
        0x3E, 0x93, 0xE0, 0x40, // LCDC=0x93 (LCD on, 0x8000, OBJ on, BG on)
    });

    // Main loop: wait for LY == 144
    const main_loop = pc;
    emit(&rom, &pc, &.{ 0xF0, 0x44, 0xFE, 144 });
    const jr_wait_vb: u8 = @bitCast(@as(i8, @intCast(@as(isize, @intCast(main_loop)) - @as(isize, @intCast(pc + 2)))));
    emit(&rom, &pc, &.{ 0x20, jr_wait_vb }); // JR NZ, main_loop

    // Select D-pad: LD A, 0x20; LDH (0x00), A; LDH A, (0x00); LDH A, (0x00); LD B, A
    emit(&rom, &pc, &.{ 0x3E, 0x20, 0xE0, 0x00, 0xF0, 0x00, 0xF0, 0x00, 0x47 });

    // Right (bit 0 == 0): if X < 152, X++
    emit(&rom, &pc, &.{ 0xCB, 0x40, 0x20, 0x0A, 0xF0, 0x81, 0xFE, 152, 0x30, 0x04, 0x3C, 0xE0, 0x81 });
    // Left (bit 1 == 0): if X >= 17, X--
    emit(&rom, &pc, &.{ 0xCB, 0x48, 0x20, 0x0A, 0xF0, 0x81, 0xFE, 17, 0x38, 0x04, 0x3D, 0xE0, 0x81 });
    // Up (bit 2 == 0): if Y >= 25, Y--
    emit(&rom, &pc, &.{ 0xCB, 0x50, 0x20, 0x0A, 0xF0, 0x80, 0xFE, 25, 0x38, 0x04, 0x3D, 0xE0, 0x80 });
    // Down (bit 3 == 0): if Y < 144, Y++
    emit(&rom, &pc, &.{ 0xCB, 0x58, 0x20, 0x0A, 0xF0, 0x80, 0xFE, 144, 0x30, 0x04, 0x3C, 0xE0, 0x80 });

    // Select Action buttons: LD A, 0x10; LDH (0x00), A; LDH A, (0x00); LDH A, (0x00); LD B, A
    emit(&rom, &pc, &.{ 0x3E, 0x10, 0xE0, 0x00, 0xF0, 0x00, 0xF0, 0x00, 0x47 });
    // A pressed (bit 0 == 0) -> tile 8 else tile 7
    emit(&rom, &pc, &.{ 0x3E, 7, 0xCB, 0x40, 0x20, 0x02, 0x3E, 8, 0xEA, 0x02, 0xFE });
    // B pressed (bit 1 == 0) -> OBP0 = 0x1B else 0xE4
    emit(&rom, &pc, &.{ 0x3E, 0xE4, 0xCB, 0x48, 0x20, 0x02, 0x3E, 0x1B, 0xE0, 0x48 });

    // Release JOYP lines (0x30) and write Y, X to OAM[0..1]
    emit(&rom, &pc, &.{
        0x3E, 0x30, 0xE0, 0x00,
        0xF0, 0x80, 0xEA, 0x00,
        0xFE, 0xF0, 0x81, 0xEA,
        0x01, 0xFE,
    });

    // Wait until LY != 144 so this runs once per frame
    const wait_leave_144 = pc;
    emit(&rom, &pc, &.{ 0xF0, 0x44, 0xFE, 144 });
    const jr_leave: u8 = @bitCast(@as(i8, @intCast(@as(isize, @intCast(wait_leave_144)) - @as(isize, @intCast(pc + 2)))));
    emit(&rom, &pc, &.{ 0x28, jr_leave }); // JR Z, wait_leave_144

    // JP main_loop
    emit(&rom, &pc, &.{ 0xC3, @truncate(main_loop), @truncate(main_loop >> 8) });

    return rom;
}

test "built-in DMG demo ROM boots, renders ZIGB tilemap + sprite, and responds to joypad input" {
    const rom = buildDemoRom();
    var empty_ram: [0]u8 = .{};
    var gb = try GameBoy.initBorrowed(&rom, &empty_ram);

    // Step 3 frames to complete VRAM load and render full frame
    gb.stepFrame();
    gb.stepFrame();
    gb.stepFrame();

    // Top-left border tile (0,0) has shade 3 outline
    try std.testing.expectEqual(@as(types.Shade, 3), gb.framebuffer()[0]);
    // Initial sprite position X=84, Y=88, Tile=7
    try std.testing.expectEqual(@as(u8, 88), gb.bus.oam[0]);
    try std.testing.expectEqual(@as(u8, 84), gb.bus.oam[1]);
    try std.testing.expectEqual(@as(u8, 7), gb.bus.oam[2]);

    // Hold Right + A for one frame -> sprite moves right and switches to tile 8
    gb.setButtons(.{ .right = true, .a = true });
    gb.stepFrame();
    try std.testing.expectEqual(@as(u8, 85), gb.bus.oam[1]);
    try std.testing.expectEqual(@as(u8, 8), gb.bus.oam[2]);
}
