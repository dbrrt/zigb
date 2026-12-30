//! Cross-platform host window interface for zigb (macOS AppKit and Linux GTK 4).
//! The core `zigb` library never imports this module.
const std = @import("std");
const builtin = @import("builtin");
const zigb = @import("zigb");

const hosted = builtin.os.tag == .macos or builtin.os.tag == .linux;
const backend = switch (builtin.os.tag) {
    .macos => @import("window_mac.zig"),
    .linux => @import("window_gtk.zig"),
    else => struct {},
};

pub const Pixel = zigb.gb.Rgba;
pub const Buttons = zigb.gb.Buttons;
pub const OpenError = error{ Unsupported, Empty, Failed };
pub const unsupported_line = "cannot open a window";

pub fn scaleOf(width: u32) u32 {
    return @max(@as(u32, 1), 640 / @max(width, 1));
}

pub fn shownSize(width: u32, height: u32) struct { width: u32, height: u32 } {
    const scale = scaleOf(width);
    return .{ .width = width * scale, .height = height * scale };
}

pub fn shownPixel(pixels: []const Pixel, width: u32, x: u32, y: u32) Pixel {
    const scale = scaleOf(width);
    return pixels[(y / scale) * width + (x / scale)];
}

var upscaled_buf: [640 * 576]Pixel = undefined;

fn upscaleNearest(pixels: []const Pixel, width: u32, height: u32) ?struct { bytes: []const u8, w: u32, h: u32 } {
    const scale = scaleOf(width);
    const out_w = width * scale;
    const out_h = height * scale;
    const total: usize = @as(usize, out_w) * out_h;
    if (total > upscaled_buf.len) {
        return .{ .bytes = std.mem.sliceAsBytes(pixels[0 .. @as(usize, width) * height]), .w = width, .h = height };
    }
    var y: u32 = 0;
    while (y < out_h) : (y += 1) {
        const src_row = (y / scale) * width;
        const dst_row = y * out_w;
        var x: u32 = 0;
        while (x < out_w) : (x += 1) {
            upscaled_buf[dst_row + x] = pixels[src_row + (x / scale)];
        }
    }
    return .{ .bytes = std.mem.sliceAsBytes(upscaled_buf[0..total]), .w = out_w, .h = out_h };
}

pub fn isOpen() bool {
    if (!hosted) return false;
    return backend.alive();
}

pub fn takeRom() ?[]const u8 {
    if (!hosted) return null;
    return backend.takeRom();
}

pub fn takeDemoRequest() bool {
    if (!hosted) return false;
    return backend.takeDemoRequest();
}

pub fn inform(title: [*:0]const u8, body: [*:0]const u8) void {
    if (!hosted) return;
    backend.inform(title, body);
}

/// Keep an idle DMG-tinted window open until the user picks a cartridge or closes it.
pub fn idle() bool {
    if (!hosted) return false;
    if (!backend.alive()) {
        var blank: [zigb.types.lcd_pixels]Pixel = @splat(zigb.gb.dmg_palette[0]);
        const size = shownSize(zigb.types.lcd_width, zigb.types.lcd_height);
        const scaled = upscaleNearest(&blank, zigb.types.lcd_width, zigb.types.lcd_height) orelse return false;
        backend.paint(scaled.bytes, scaled.w, scaled.h, size.width, size.height) catch return false;
    }
    return backend.pumpFor(0.05);
}

/// Present one live frame and pump the window event loop.
pub fn showLive(pixels: []const Pixel, width: u32, height: u32) bool {
    if (width == 0 or height == 0 or pixels.len < @as(usize, width) * height) return false;
    if (!hosted) return false;
    const size = shownSize(width, height);
    const scaled = upscaleNearest(pixels, width, height) orelse return false;
    backend.paint(scaled.bytes, scaled.w, scaled.h, size.width, size.height) catch return false;
    return backend.pump();
}

/// Present a static frame and wait until the window closes.
pub fn openStatic(pixels: []const Pixel, width: u32, height: u32) OpenError!void {
    if (width == 0 or height == 0 or pixels.len < @as(usize, width) * height) return error.Empty;
    if (!hosted) return error.Unsupported;
    const size = shownSize(width, height);
    const scaled = upscaleNearest(pixels, width, height) orelse return error.Failed;
    try backend.showStatic(scaled.bytes, scaled.w, scaled.h, size.width, size.height);
}

const Codes = struct {
    a: u16,
    b: u16,
    b_alt: u16,
    start: u16,
    select: u16,
    select_alt: u16,
    up: u16,
    down: u16,
    left: u16,
    right: u16,
};

/// macOS virtual key codes.
const mac_codes = Codes{
    .a = 7, // X
    .b = 6, // Z
    .b_alt = 8, // C
    .start = 36, // Return
    .select = 51, // Delete / Backspace
    .select_alt = 60, // Right Shift
    .left = 123,
    .right = 124,
    .down = 125,
    .up = 126,
};

/// Linux X11 & Wayland hardware keycodes (evdev + 8).
const linux_codes = Codes{
    .a = 53, // X
    .b = 52, // Z
    .b_alt = 54, // C
    .start = 36, // Return
    .select = 22, // BackSpace
    .select_alt = 62, // Right Shift
    .left = 113,
    .right = 114,
    .down = 116,
    .up = 111,
};

pub fn liveButtons() Buttons {
    if (!hosted) return .{};
    const codes = if (builtin.os.tag == .macos) mac_codes else linux_codes;
    return .{
        .a = backend.keyDown(codes.a),
        .b = backend.keyDown(codes.b) or backend.keyDown(codes.b_alt),
        .start = backend.keyDown(codes.start),
        .select = backend.keyDown(codes.select) or backend.keyDown(codes.select_alt),
        .up = backend.keyDown(codes.up),
        .down = backend.keyDown(codes.down),
        .left = backend.keyDown(codes.left),
        .right = backend.keyDown(codes.right),
    };
}

test "160x144 Game Boy frame scales 4x to 640x576 with crisp nearest-neighbor sampling" {
    const size = shownSize(160, 144);
    try std.testing.expectEqual(@as(u32, 640), size.width);
    try std.testing.expectEqual(@as(u32, 576), size.height);

    var frame: [160 * 144]Pixel = @splat(zigb.gb.dmg_palette[0]);
    frame[0] = zigb.gb.dmg_palette[3];
    frame[1] = zigb.gb.dmg_palette[1];

    try std.testing.expectEqual(zigb.gb.dmg_palette[3], shownPixel(&frame, 160, 0, 0));
    try std.testing.expectEqual(zigb.gb.dmg_palette[3], shownPixel(&frame, 160, 3, 3));
    try std.testing.expectEqual(zigb.gb.dmg_palette[1], shownPixel(&frame, 160, 4, 0));
    try std.testing.expectError(error.Empty, openStatic(&frame, 0, 0));
}
