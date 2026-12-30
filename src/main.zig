const std = @import("std");
const Io = std.Io;
const zigb = @import("zigb");
pub const window = @import("host/window.zig");

const max_rom_file_bytes: usize = 16 * 1024 * 1024;

pub const Command = union(enum) {
    help,
    version,
    window: struct {
        rom_path: ?[]const u8 = null,
        frames: ?u64 = null,
    },
    info: struct {
        rom_path: []const u8,
    },
    run_headless: struct {
        rom_path: []const u8,
        frames: u64 = 60,
    },
};

pub const CliError = error{
    MissingRomPath,
    MissingFrameCount,
    InvalidFrameCount,
    UnknownArgument,
};

pub fn parseArgs(args: []const []const u8) CliError!Command {
    if (args.len <= 1) return .help;

    const cmd = args[1];
    if (std.mem.eql(u8, cmd, "--help") or std.mem.eql(u8, cmd, "-h") or std.mem.eql(u8, cmd, "help")) {
        return .help;
    }
    if (std.mem.eql(u8, cmd, "--version") or std.mem.eql(u8, cmd, "-V") or std.mem.eql(u8, cmd, "version")) {
        return .version;
    }
    if (std.mem.eql(u8, cmd, "window") or std.mem.eql(u8, cmd, "dev")) {
        var rom_path: ?[]const u8 = null;
        var frames: ?u64 = null;
        var i: usize = 2;
        while (i < args.len) : (i += 1) {
            const arg = args[i];
            if (std.mem.eql(u8, arg, "--frames") or std.mem.eql(u8, arg, "-f")) {
                i += 1;
                if (i >= args.len) return error.MissingFrameCount;
                frames = std.fmt.parseInt(u64, args[i], 10) catch return error.InvalidFrameCount;
            } else if (std.mem.startsWith(u8, arg, "-")) {
                return error.UnknownArgument;
            } else if (rom_path == null) {
                rom_path = arg;
            } else {
                return error.UnknownArgument;
            }
        }
        return .{ .window = .{ .rom_path = rom_path, .frames = frames } };
    }
    if (std.mem.eql(u8, cmd, "info")) {
        if (args.len < 3) return error.MissingRomPath;
        if (args.len > 3) return error.UnknownArgument;
        return .{ .info = .{ .rom_path = args[2] } };
    }
    if (std.mem.eql(u8, cmd, "run")) {
        var rom_path: ?[]const u8 = null;
        var frames: ?u64 = null;
        var use_window = false;
        var i: usize = 2;
        while (i < args.len) : (i += 1) {
            const arg = args[i];
            if (std.mem.eql(u8, arg, "--window") or std.mem.eql(u8, arg, "-w")) {
                use_window = true;
            } else if (std.mem.eql(u8, arg, "--frames") or std.mem.eql(u8, arg, "-f")) {
                i += 1;
                if (i >= args.len) return error.MissingFrameCount;
                frames = std.fmt.parseInt(u64, args[i], 10) catch return error.InvalidFrameCount;
            } else if (std.mem.startsWith(u8, arg, "-")) {
                return error.UnknownArgument;
            } else if (rom_path == null) {
                rom_path = arg;
            } else {
                return error.UnknownArgument;
            }
        }
        const path = rom_path orelse return error.MissingRomPath;
        if (use_window) {
            return .{ .window = .{ .rom_path = path, .frames = frames } };
        }
        return .{ .run_headless = .{ .rom_path = path, .frames = frames orelse 60 } };
    }

    if (hasRomExtension(cmd) and args.len == 2) {
        return .{ .window = .{ .rom_path = cmd } };
    }

    return error.UnknownArgument;
}

fn hasRomExtension(path: []const u8) bool {
    return std.ascii.endsWithIgnoreCase(path, ".gb") or std.ascii.endsWithIgnoreCase(path, ".dmg");
}

pub fn writeUsage(writer: *Io.Writer) Io.Writer.Error!void {
    try zigb.writeBanner(writer);
    try writer.writeAll(
        \\
        \\Usage:
        \\  zigb window [rom.gb]                 Open native window (runs built-in demo if no ROM given)
        \\  zigb run <rom.gb> [options]          Run a cartridge headlessly or in a window
        \\  zigb info <rom.gb>                   Inspect cartridge header and checksums
        \\  zigb --version, -V                   Print version
        \\  zigb --help, -h                      Show this help
        \\
        \\Options:
        \\  --window, -w                         Display output in a native 640x576 window
        \\  --frames, -f <N>                     Stop after N frames (default: 60 headless)
        \\
    );
}

pub fn writeRomInfo(writer: *Io.Writer, rom_bytes: []const u8) !void {
    const hdr = try zigb.cartridge_header.CartridgeHeader.parse(rom_bytes);
    const title = if (hdr.title().len > 0) hdr.title() else "(untitled)";
    try writer.print("Title:           {s}\n", .{title});
    try writer.print("Mapper:          {s} (0x{X:0>2})\n", .{ @tagName(hdr.mapper), hdr.cartridge_type_code });
    try writer.print("CGB Support:     {s} (0x{X:0>2})\n", .{ @tagName(hdr.cgb_support), hdr.cgb_flag });
    try writer.print("ROM Size:        {d} KiB ({d} banks)\n", .{ hdr.rom_bytes / 1024, hdr.rom_banks });
    try writer.print("RAM Size:        {d} bytes\n", .{hdr.ram_bytes});
    try writer.print("Features:        RAM={s} Battery={s} Timer={s} Rumble={s}\n", .{
        if (hdr.has_ram) "yes" else "no",
        if (hdr.has_battery) "yes" else "no",
        if (hdr.has_timer) "yes" else "no",
        if (hdr.has_rumble) "yes" else "no",
    });
    try writer.print("Nintendo Logo:   {s}\n", .{if (hdr.logo_valid) "valid" else "invalid"});
    try writer.print("Header Checksum: 0x{X:0>2} ({s})\n", .{
        hdr.header_checksum,
        if (hdr.header_checksum_valid) "valid" else "mismatch",
    });
    try writer.print("Global Checksum: 0x{X:0>4} ({s})\n", .{
        hdr.global_checksum,
        if (hdr.global_checksum_valid) "valid" else "mismatch",
    });
}

fn readRomFile(allocator: std.mem.Allocator, io: Io, path: []const u8) ![]u8 {
    return Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(max_rom_file_bytes));
}

fn resetToDemo(
    allocator: std.mem.Allocator,
    gb_slot: *?zigb.gb.GameBoy,
    rom_slot: *?[]u8,
    demo_rom: *const [32 * 1024]u8,
) !void {
    if (gb_slot.*) |*existing| {
        existing.deinit();
        gb_slot.* = null;
    }
    if (rom_slot.*) |buf| {
        allocator.free(buf);
        rom_slot.* = null;
    }
    gb_slot.* = try zigb.gb.GameBoy.init(allocator, demo_rom);
}

fn loadPickedRom(
    allocator: std.mem.Allocator,
    io: Io,
    gb_slot: *?zigb.gb.GameBoy,
    rom_slot: *?[]u8,
    path: []const u8,
) void {
    const new_bytes = readRomFile(allocator, io, path) catch |err| {
        var msg_buf: [256]u8 = undefined;
        const msg = std.fmt.bufPrintZ(&msg_buf, "Failed to read ROM file ({s}).", .{@errorName(err)}) catch "Failed to read ROM file.";
        window.inform("Could not open ROM", msg.ptr);
        return;
    };

    const next_gb = zigb.gb.GameBoy.init(allocator, new_bytes) catch |err| {
        allocator.free(new_bytes);
        var msg_buf: [256]u8 = undefined;
        const msg = std.fmt.bufPrintZ(&msg_buf, "Unsupported or invalid Game Boy cartridge ({s}).", .{@errorName(err)}) catch "Unsupported or invalid Game Boy cartridge.";
        window.inform("Could not open ROM", msg.ptr);
        return;
    };

    if (gb_slot.*) |*existing| existing.deinit();
    if (rom_slot.*) |old_buf| allocator.free(old_buf);
    rom_slot.* = new_bytes;
    gb_slot.* = next_gb;
}

fn runWindowSession(
    allocator: std.mem.Allocator,
    io: Io,
    err_out: *Io.Writer,
    initial_rom_path: ?[]const u8,
    max_frames: ?u64,
) !u8 {
    const demo_rom = zigb.gb.buildDemoRom();
    var rom_buf: ?[]u8 = null;
    defer if (rom_buf) |b| allocator.free(b);

    var gb: ?zigb.gb.GameBoy = null;
    defer if (gb) |*machine| machine.deinit();

    if (initial_rom_path) |path| {
        const bytes = readRomFile(allocator, io, path) catch |err| {
            try err_out.print("error: failed to read '{s}': {s}\n", .{ path, @errorName(err) });
            try err_out.flush();
            return 1;
        };
        rom_buf = bytes;
        gb = zigb.gb.GameBoy.init(allocator, bytes) catch |err| {
            try err_out.print("error: invalid or unsupported cartridge '{s}': {s}\n", .{ path, @errorName(err) });
            try err_out.flush();
            return 1;
        };
    } else {
        try resetToDemo(allocator, &gb, &rom_buf, &demo_rom);
    }

    var pixels: [zigb.types.lcd_pixels]zigb.gb.Rgba = undefined;
    var frames_run: u64 = 0;

    while (true) {
        if (window.takeRom()) |picked_path| {
            loadPickedRom(allocator, io, &gb, &rom_buf, picked_path);
        }
        if (window.takeDemoRequest()) {
            resetToDemo(allocator, &gb, &rom_buf, &demo_rom) catch {};
        }

        if (gb) |*machine| {
            machine.setButtons(window.liveButtons());
            machine.stepFrame();
            machine.renderRgba(&pixels);
            if (!window.showLive(&pixels, zigb.types.lcd_width, zigb.types.lcd_height)) {
                if (!window.isOpen()) {
                    try err_out.writeAll("error: cannot open a native window (display server or GTK 4 unavailable)\n");
                    try err_out.flush();
                    return 1;
                }
                break;
            }
            frames_run += 1;
            if (max_frames) |limit| {
                if (frames_run >= limit) break;
            }
        } else {
            if (!window.idle()) break;
        }
    }

    return 0;
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.gpa;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const io = init.io;

    var stdout_buf: [2048]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), io, &stdout_buf);
    const out = &stdout_file_writer.interface;

    var stderr_buf: [1024]u8 = undefined;
    var stderr_file_writer: Io.File.Writer = .init(.stderr(), io, &stderr_buf);
    const err_out = &stderr_file_writer.interface;

    const cmd = parseArgs(args) catch |err| {
        try err_out.print("error: {s}\n\n", .{@errorName(err)});
        try writeUsage(err_out);
        try err_out.flush();
        return 1;
    };

    switch (cmd) {
        .help => {
            try writeUsage(out);
            try out.flush();
            return 0;
        },
        .version => {
            try out.print("zigb {s}\n", .{zigb.version});
            try out.flush();
            return 0;
        },
        .info => |opts| {
            const rom = readRomFile(gpa, io, opts.rom_path) catch |err| {
                try err_out.print("error: failed to read '{s}': {s}\n", .{ opts.rom_path, @errorName(err) });
                try err_out.flush();
                return 1;
            };
            defer gpa.free(rom);

            writeRomInfo(out, rom) catch |err| {
                try err_out.print("error: invalid cartridge header in '{s}': {s}\n", .{ opts.rom_path, @errorName(err) });
                try err_out.flush();
                return 1;
            };
            try out.flush();
            return 0;
        },
        .run_headless => |opts| {
            const rom = readRomFile(gpa, io, opts.rom_path) catch |err| {
                try err_out.print("error: failed to read '{s}': {s}\n", .{ opts.rom_path, @errorName(err) });
                try err_out.flush();
                return 1;
            };
            defer gpa.free(rom);

            var gb = zigb.gb.GameBoy.init(gpa, rom) catch |err| {
                try err_out.print("error: failed to load '{s}': {s}\n", .{ opts.rom_path, @errorName(err) });
                try err_out.flush();
                return 1;
            };
            defer gb.deinit();

            var frame: u64 = 0;
            while (frame < opts.frames) : (frame += 1) {
                gb.stepFrame();
            }

            const title = if (gb.cartridge.header.title().len > 0) gb.cartridge.header.title() else "(untitled)";
            try out.print("Ran '{s}' for {d} frames (PC=0x{X:0>4}, T-cycles={d})\n", .{
                title,
                opts.frames,
                gb.cpu.regs.pc,
                gb.bus.total_t_cycles,
            });
            const serial_out = gb.bus.serial.outputSlice();
            if (serial_out.len > 0) {
                try out.print("Serial: {s}\n", .{serial_out});
            }
            try out.flush();
            return 0;
        },
        .window => |opts| {
            return runWindowSession(gpa, io, err_out, opts.rom_path, opts.frames);
        },
    }
}

test "banner writes version string" {
    var buf: [128]u8 = undefined;
    var writer: Io.Writer = .fixed(&buf);
    try zigb.writeBanner(&writer);
    try std.testing.expect(std.mem.startsWith(u8, writer.buffered(), "zigb 0.1.0"));
}

test "parseArgs handles help, version, window, info, run, and direct ROM paths" {
    try std.testing.expectEqual(Command.help, try parseArgs(&.{"zigb"}));
    try std.testing.expectEqual(Command.help, try parseArgs(&.{ "zigb", "--help" }));
    try std.testing.expectEqual(Command.version, try parseArgs(&.{ "zigb", "--version" }));
    try std.testing.expectEqual(Command.version, try parseArgs(&.{ "zigb", "-V" }));

    const win_default = try parseArgs(&.{ "zigb", "window" });
    try std.testing.expect(win_default == .window);
    try std.testing.expect(win_default.window.rom_path == null);

    const win_rom = try parseArgs(&.{ "zigb", "window", "tetris.gb" });
    try std.testing.expectEqualStrings("tetris.gb", win_rom.window.rom_path.?);

    const direct_rom = try parseArgs(&.{ "zigb", "zelda.GB" });
    try std.testing.expectEqualStrings("zelda.GB", direct_rom.window.rom_path.?);

    const headless = try parseArgs(&.{ "zigb", "run", "cpu_instrs.gb", "--frames", "120" });
    try std.testing.expectEqualStrings("cpu_instrs.gb", headless.run_headless.rom_path);
    try std.testing.expectEqual(@as(u64, 120), headless.run_headless.frames);

    const run_win = try parseArgs(&.{ "zigb", "run", "mario.gb", "--window" });
    try std.testing.expectEqualStrings("mario.gb", run_win.window.rom_path.?);

    const info_cmd = try parseArgs(&.{ "zigb", "info", "demo.dmg" });
    try std.testing.expectEqualStrings("demo.dmg", info_cmd.info.rom_path);

    try std.testing.expectError(error.MissingRomPath, parseArgs(&.{ "zigb", "info" }));
    try std.testing.expectError(error.InvalidFrameCount, parseArgs(&.{ "zigb", "run", "a.gb", "--frames", "abc" }));
}

test "writeRomInfo formats built-in demo ROM header" {
    const demo = zigb.gb.buildDemoRom();
    var buf: [1024]u8 = undefined;
    var writer: Io.Writer = .fixed(&buf);
    try writeRomInfo(&writer, &demo);
    const text = writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, text, "ZIGB DEMO") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "rom_only") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "valid") != null);
}

test {
    _ = window;
}
