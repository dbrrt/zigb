//! macOS AppKit window backend for zigb. Linked only into the CLI executable.
const std = @import("std");

const Id = ?*anyopaque;
const Sel = ?*anyopaque;

extern "c" fn objc_getClass(name: [*:0]const u8) Id;
extern "c" fn sel_registerName(name: [*:0]const u8) Sel;
extern "c" fn objc_msgSend() void;
extern "c" fn objc_allocateClassPair(superclass: Id, name: [*:0]const u8, extra: usize) Id;
extern "c" fn objc_registerClassPair(class: Id) void;
extern "c" fn class_addMethod(class: Id, name: Sel, imp: *const anyopaque, types: [*:0]const u8) bool;

const NSPoint = extern struct { x: f64, y: f64 };
const NSSize = extern struct { width: f64, height: f64 };
const NSRect = extern struct { x: f64, y: f64, width: f64, height: f64 };

extern "c" fn CGEventSourceKeyState(state: i32, key: u16) bool;
extern "c" fn CGEventSourceButtonState(state: i32, button: u32) bool;
extern "c" var kCFRunLoopDefaultMode: ?*anyopaque;
extern "c" fn CFRunLoopRunInMode(mode: ?*anyopaque, seconds: f64, return_after_source: u8) i32;
extern "c" fn CGColorSpaceCreateDeviceRGB() ?*anyopaque;
extern "c" fn CGColorSpaceRelease(space: ?*anyopaque) void;
extern "c" fn CGDataProviderCreateWithData(
    info: ?*anyopaque,
    data: [*]const u8,
    size: usize,
    release: ?*const anyopaque,
) ?*anyopaque;
extern "c" fn CGDataProviderRelease(provider: ?*anyopaque) void;
extern "c" fn CGImageCreate(
    width: usize,
    height: usize,
    bits_per_component: usize,
    bits_per_pixel: usize,
    bytes_per_row: usize,
    space: ?*anyopaque,
    bitmap_info: u32,
    provider: ?*anyopaque,
    decode: ?*const f64,
    interpolate: u8,
    intent: i32,
) ?*anyopaque;
extern "c" fn CGImageRelease(image: ?*anyopaque) void;

const timespec = extern struct { tv_sec: i64, tv_nsec: i64 };
extern "c" fn clock_gettime(clk_id: c_int, tp: *timespec) c_int;
const clock_monotonic: c_int = 6;

const Pixel = extern struct { r: u8, g: u8, b: u8, a: u8 };

const Session = struct {
    app: Id = null,
    window: Id = null,
    view: Id = null,
    menu: Id = null,
    rgba: []u8 = &.{},
    pix_w: u32 = 0,
    pix_h: u32 = 0,
    shown: bool = false,
    idle: bool = false,
    menu_on: bool = false,
    latched: bool = false,
    escape_was: bool = false,
    due: i64 = 0,
};

var session: Session = .{};
var rom_ready: bool = false;
var rom_path: [1024]u8 = undefined;
var rom_len: usize = 0;
var demo_requested: bool = false;
/// DMG refresh period (~59.7275 Hz = 16,743 us).
var period_us: i64 = 16_743;

const menu_bar_h: f64 = 22;

pub fn alive() bool {
    return session.window != null;
}

pub fn takeRom() ?[]const u8 {
    if (!rom_ready) return null;
    rom_ready = false;
    return rom_path[0..rom_len];
}

pub fn takeDemoRequest() bool {
    const req = demo_requested;
    demo_requested = false;
    return req;
}

pub fn keyDown(code: u16) bool {
    return CGEventSourceKeyState(1, code);
}

pub fn setPeriodUs(us: i64) void {
    period_us = @max(us, 1000);
}

pub fn paint(pixels: []const u8, width: u32, height: u32, win_w: u32, win_h: u32) error{Failed}!void {
    if (width == 0 or height == 0 or pixels.len < @as(usize, width) * height * 4) return error.Failed;
    if (session.window == null or session.pix_w != width or session.pix_h != height) {
        try ensure(width, height, win_w, win_h);
    }
    fillRgba(session.rgba, pixels);
    try showRgba(session.rgba, width, height);
    if (!session.shown) {
        _ = msg1(session.window, "makeKeyAndOrderFront:", null);
        _ = msg1u8(session.app, "activateIgnoringOtherApps:", 1);
        session.shown = true;
    }
}

pub fn showStatic(pixels: []const u8, width: u32, height: u32, win_w: u32, win_h: u32) error{Failed}!void {
    try paint(pixels, width, height, win_w, win_h);
    while (session.window != null and msgBool(session.window, "isVisible") != 0) {
        _ = pumpFor(0.05);
    }
}

fn ensure(width: u32, height: u32, win_w: u32, win_h: u32) error{Failed}!void {
    if (session.window == null) try openShell(win_w, win_h);
    const bytes = @as(usize, width) * height * 4;
    if (session.rgba.len != 0) std.heap.page_allocator.free(session.rgba);
    session.rgba = std.heap.page_allocator.alloc(u8, bytes) catch return error.Failed;
    session.pix_w = width;
    session.pix_h = height;
}

fn fillRgba(dst: []u8, pixels: []const u8) void {
    const src = std.mem.bytesAsSlice(Pixel, pixels);
    const out = std.mem.bytesAsSlice(Pixel, dst);
    for (src, out) |pixel, *slot| {
        slot.* = .{ .r = pixel.r, .g = pixel.g, .b = pixel.b, .a = 255 };
    }
}

fn showRgba(rgba: []u8, width: u32, height: u32) error{Failed}!void {
    const held = autorelease();
    defer drain(held);
    const space = CGColorSpaceCreateDeviceRGB() orelse return error.Failed;
    defer CGColorSpaceRelease(space);
    const provider = CGDataProviderCreateWithData(null, rgba.ptr, rgba.len, null) orelse return error.Failed;
    defer CGDataProviderRelease(provider);
    const cg = CGImageCreate(width, height, 8, 32, @as(usize, width) * 4, space, 3, provider, null, 0, 0) orelse return error.Failed;
    defer CGImageRelease(cg);
    const size = NSSize{ .width = @floatFromInt(width), .height = @floatFromInt(height) };
    const image = msgImage(msg0(class("NSImage"), "alloc"), "initWithCGImage:size:", cg, size) orelse return error.Failed;
    _ = msg1(session.view, "setImage:", image);
    _ = msg0(image, "release");
    drawNow();
}

fn openShell(win_w: u32, win_h: u32) error{Failed}!void {
    const held = autorelease();
    defer drain(held);
    const app = msg0(class("NSApplication"), "sharedApplication") orelse return error.Failed;
    _ = msg1u64(app, "setActivationPolicy:", 0);
    const picture = NSRect{ .x = 0, .y = 0, .width = @floatFromInt(win_w), .height = @floatFromInt(win_h) };
    const window = msgRectMask(msg0(class("NSWindow"), "alloc"), "initWithContentRect:styleMask:backing:defer:", picture, 15, 2, 0) orelse return error.Failed;
    _ = msg1u8(window, "setReleasedWhenClosed:", 0);
    const title = msgStr(class("NSString"), "stringWithUTF8String:", "zigb") orelse return error.Failed;
    _ = msg1(window, "setTitle:", title);
    const root = msgRect(msg0(class("NSView"), "alloc"), "initWithFrame:", picture) orelse return error.Failed;
    const view = msgRect(msg0(class("NSImageView"), "alloc"), "initWithFrame:", picture) orelse return error.Failed;
    _ = msg1u64(view, "setImageScaling:", 3); // NSImageScaleProportionallyUpOrDown
    _ = msg1u8(view, "setWantsLayer:", 0);
    _ = msg1u64(view, "setAutoresizingMask:", 2 | 16);
    _ = msg1(root, "addSubview:", view);
    _ = msg1(window, "setContentView:", root);
    _ = msg0(window, "center");
    _ = msg0(app, "finishLaunching");
    session = .{ .app = app, .window = window, .view = view };
    addMenus(root, picture.width, picture.height);
}

const MenuAction = struct { title: [*:0]const u8, action: [*:0]const u8 };

fn addMenus(root: Id, picture_w: f64, picture_h: f64) void {
    const strip = menuStrip(picture_w, picture_h) orelse return;
    const target = menuTarget() orelse return;
    const file = pullDown(NSRect{ .x = 4, .y = 2, .width = 52, .height = 18 }, "File", target, &.{
        .{ .title = "Open ROM…", .action = "openRom:" },
        .{ .title = "Run Demo", .action = "runDemo:" },
        .{ .title = "Close", .action = "closeWindow:" },
    }) orelse return;
    const help = pullDown(NSRect{ .x = 58, .y = 2, .width = 54, .height = 18 }, "Help", target, &.{
        .{ .title = "Controls", .action = "showControls:" },
        .{ .title = "About", .action = "showAbout:" },
    }) orelse return;
    _ = msg1(strip, "addSubview:", file);
    _ = msg1(strip, "addSubview:", help);
    _ = msg1u8(strip, "setHidden:", 1);
    _ = msg1(root, "addSubview:", strip);
    session.menu = strip;
}

fn menuStrip(picture_w: f64, picture_h: f64) ?Id {
    const rect = NSRect{ .x = 0, .y = picture_h - menu_bar_h, .width = picture_w, .height = menu_bar_h };
    const strip = msgRect(msg0(class("NSBox"), "alloc"), "initWithFrame:", rect) orelse return null;
    _ = msg1u64(strip, "setBoxType:", 4);
    _ = msg1u64(strip, "setBorderType:", 0);
    _ = msg1u64(strip, "setTitlePosition:", 0);
    msgSize(strip, "setContentViewMargins:", 0, 0);
    if (grayColor(0.12, 0.94)) |fill| _ = msg1(strip, "setFillColor:", fill);
    _ = msg1u64(strip, "setAutoresizingMask:", 2 | 8);
    return strip;
}

fn pullDown(rect: NSRect, name: [*:0]const u8, target: Id, actions: []const MenuAction) ?Id {
    const button = msgRect(msg0(class("NSPopUpButton"), "alloc"), "initWithFrame:", rect) orelse return null;
    _ = msg1u8(button, "setPullsDown:", 1);
    _ = msg1u8(button, "setBordered:", 0);
    _ = msg1u64(button, "setControlSize:", 1);
    if (msg0(button, "cell")) |cell| _ = msg1u64(cell, "setControlSize:", 1);
    _ = msg1u64(button, "setAutoresizingMask:", 8);
    const font = msgF64(class("NSFont"), "menuBarFontOfSize:", 11);
    if (font != null) _ = msg1(button, "setFont:", font);
    const title = msgStr(class("NSString"), "stringWithUTF8String:", name) orelse return null;
    _ = msg1(button, "addItemWithTitle:", title);
    const menu = msg0(button, "menu") orelse return null;
    if (font != null) _ = msg1(menu, "setFont:", font);
    for (actions) |action| {
        const item = menuItem(menu, action.title, action.action) orelse continue;
        _ = msg1(item, "setTarget:", target);
    }
    return button;
}

fn menuItem(menu: Id, title: [*:0]const u8, action: [*:0]const u8) ?Id {
    const label = msgStr(class("NSString"), "stringWithUTF8String:", title) orelse return null;
    const keys = msgStr(class("NSString"), "stringWithUTF8String:", "") orelse return null;
    const F = *const fn (Id, Sel, Id, Sel, Id) callconv(.c) Id;
    const f: F = @ptrCast(&objc_msgSend);
    return f(menu, selector("addItemWithTitle:action:keyEquivalent:"), label, selector(action), keys);
}

fn menuTarget() ?Id {
    const holder = struct {
        var target: Id = null;
    };
    if (holder.target != null) return holder.target;
    const fresh = objc_allocateClassPair(class("NSObject"), "ZigbMenuTarget", 0);
    const cls = fresh orelse class("ZigbMenuTarget");
    if (cls == null) return null;
    if (fresh != null) {
        _ = class_addMethod(cls, selector("openRom:"), @ptrCast(&onOpenRom), "v@:@");
        _ = class_addMethod(cls, selector("runDemo:"), @ptrCast(&onRunDemo), "v@:@");
        _ = class_addMethod(cls, selector("closeWindow:"), @ptrCast(&onClose), "v@:@");
        _ = class_addMethod(cls, selector("showControls:"), @ptrCast(&onControls), "v@:@");
        _ = class_addMethod(cls, selector("showAbout:"), @ptrCast(&onAbout), "v@:@");
        objc_registerClassPair(cls);
    }
    holder.target = msg0(msg0(cls, "alloc"), "init");
    return holder.target;
}

fn fileTypes() ?Id {
    const list = msg0(class("NSMutableArray"), "array") orelse return null;
    const names = [_][*:0]const u8{ "gb", "dmg", "GB", "DMG" };
    for (names) |name| {
        const ext = msgStr(class("NSString"), "stringWithUTF8String:", name) orelse continue;
        _ = msg1(list, "addObject:", ext);
    }
    return list;
}

fn onOpenRom(_: Id, _: Sel, _: Id) callconv(.c) void {
    const held = autorelease();
    defer drain(held);
    const panel = msg0(class("NSOpenPanel"), "openPanel") orelse return;
    _ = msg1u8(panel, "setCanChooseFiles:", 1);
    _ = msg1u8(panel, "setCanChooseDirectories:", 0);
    _ = msg1u8(panel, "setAllowsMultipleSelection:", 0);
    if (fileTypes()) |types| _ = msg1(panel, "setAllowedFileTypes:", types);
    if (msgI64(panel, "runModal") != 1) return;
    const url = msg0(panel, "URL") orelse return;
    const path = msg0(url, "path") orelse return;
    const text = msgCstr(path, "UTF8String") orelse return;
    const bytes = std.mem.span(text);
    if (bytes.len == 0 or bytes.len > rom_path.len) return;
    @memcpy(rom_path[0..bytes.len], bytes);
    rom_len = bytes.len;
    rom_ready = true;
}

fn onRunDemo(_: Id, _: Sel, _: Id) callconv(.c) void {
    demo_requested = true;
}

fn onClose(_: Id, _: Sel, _: Id) callconv(.c) void {
    if (session.window) |win| _ = msg0(win, "close");
}

fn onControls(_: Id, _: Sel, _: Id) callconv(.c) void {
    inform(
        "Controls",
        "Arrows are the D-Pad. X is A, Z or C is B, Return is Start, and Backspace or Right Shift is Select. Escape toggles the menu bar.",
    );
}

fn onAbout(_: Id, _: Sel, _: Id) callconv(.c) void {
    inform("zigb 0.1.0", "A Nintendo Game Boy (DMG-01) emulator in pure Zig.");
}

pub fn inform(title_text: [*:0]const u8, body_text: [*:0]const u8) void {
    const held = autorelease();
    defer drain(held);
    const alert = msg0(msg0(class("NSAlert"), "alloc"), "init") orelse return;
    const title = msgStr(class("NSString"), "stringWithUTF8String:", title_text) orelse return;
    const body = msgStr(class("NSString"), "stringWithUTF8String:", body_text) orelse return;
    const ok = msgStr(class("NSString"), "stringWithUTF8String:", "OK") orelse return;
    _ = msg1(alert, "setMessageText:", title);
    _ = msg1(alert, "setInformativeText:", body);
    _ = msg1(alert, "addButtonWithTitle:", ok);
    _ = msgI64(alert, "runModal");
}

fn drawNow() void {
    if (session.view != null) {
        _ = msg1u8(session.view, "setNeedsDisplay:", 1);
        _ = msg0(session.view, "display");
    }
    if (session.window != null) _ = msg0(session.window, "display");
}

pub fn pump() bool {
    if (session.window == null) return false;
    session.idle = false;
    drainEvents();
    pace();
    syncMenu();
    return msgBool(session.window, "isVisible") != 0;
}

pub fn pumpFor(seconds: f64) bool {
    if (session.window == null) return false;
    session.idle = true;
    session.due = 0;
    _ = CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, 1);
    drainEvents();
    syncMenu();
    return msgBool(session.window, "isVisible") != 0;
}

fn nowUs() i64 {
    var ts: timespec = .{ .tv_sec = 0, .tv_nsec = 0 };
    _ = clock_gettime(clock_monotonic, &ts);
    return ts.tv_sec * 1_000_000 + @divTrunc(ts.tv_nsec, 1000);
}

fn pace() void {
    const now = nowUs();
    if (session.due == 0 or now - session.due > 4 * period_us) session.due = now;
    session.due += period_us;
    while (session.window != null and msgBool(session.window, "isVisible") != 0) {
        const left = session.due - nowUs();
        if (left <= 0) return;
        const seconds = @as(f64, @floatFromInt(left)) / 1_000_000.0;
        _ = CFRunLoopRunInMode(kCFRunLoopDefaultMode, @min(seconds, 0.05), 1);
        drainEvents();
    }
}

fn syncMenu() void {
    const window = session.window orelse return;
    const escape = CGEventSourceKeyState(1, 53);
    if (escape and !session.escape_was) session.latched = !session.latched;
    session.escape_was = escape;
    var reveal = session.latched or session.idle;
    if (!reveal) {
        const at = mousePoint(window);
        const bounds = viewBounds(msg0(window, "contentView") orelse return);
        const from_top = bounds.height - at.y;
        const zone: f64 = if (session.menu_on) 220 else 14;
        const hovering = at.x >= 0 and at.x <= bounds.width and from_top >= 0 and from_top <= zone;
        reveal = hovering or (session.menu_on and CGEventSourceButtonState(1, 0));
    }
    if (reveal == session.menu_on) return;
    session.menu_on = reveal;
    if (session.menu) |strip| _ = msg1u8(strip, "setHidden:", if (reveal) 0 else 1);
}

fn drainEvents() void {
    const app = session.app orelse return;
    const past = msg0(class("NSDate"), "distantPast");
    const mode = msgStr(class("NSString"), "stringWithUTF8String:", "kCFRunLoopDefaultMode");
    var left: u8 = 32;
    while (left > 0) : (left -= 1) {
        const event = msgNext(app, std.math.maxInt(u64), past, mode, 1) orelse break;
        _ = msg1(app, "sendEvent:", event);
    }
}

fn autorelease() Id {
    return msg0(msg0(class("NSAutoreleasePool"), "alloc"), "init");
}

fn drain(pool: Id) void {
    _ = msg0(pool, "drain");
}

fn class(name: [*:0]const u8) Id {
    return objc_getClass(name);
}

fn selector(name: [*:0]const u8) Sel {
    return sel_registerName(name);
}

fn mousePoint(window: Id) NSPoint {
    const F = *const fn (Id, Sel) callconv(.c) NSPoint;
    const f: F = @ptrCast(&objc_msgSend);
    return f(window, selector("mouseLocationOutsideOfEventStream"));
}

fn viewBounds(view: Id) NSRect {
    const F = *const fn (Id, Sel) callconv(.c) NSRect;
    const f: F = @ptrCast(&objc_msgSend);
    return f(view, selector("bounds"));
}

fn msgSize(recv: Id, name: [*:0]const u8, width: f64, height: f64) void {
    const F = *const fn (Id, Sel, f64, f64) callconv(.c) void;
    const f: F = @ptrCast(&objc_msgSend);
    f(recv, selector(name), width, height);
}

fn grayColor(white: f64, alpha: f64) ?Id {
    const F = *const fn (Id, Sel, f64, f64) callconv(.c) Id;
    const f: F = @ptrCast(&objc_msgSend);
    return f(class("NSColor"), selector("colorWithWhite:alpha:"), white, alpha);
}

fn msg0(recv: Id, name: [*:0]const u8) Id {
    const F = *const fn (Id, Sel) callconv(.c) Id;
    const f: F = @ptrCast(&objc_msgSend);
    return f(recv, selector(name));
}

fn msg1(recv: Id, name: [*:0]const u8, arg: Id) Id {
    const F = *const fn (Id, Sel, Id) callconv(.c) Id;
    const f: F = @ptrCast(&objc_msgSend);
    return f(recv, selector(name), arg);
}

fn msgImage(recv: Id, name: [*:0]const u8, image: ?*anyopaque, size: NSSize) Id {
    const F = *const fn (Id, Sel, ?*anyopaque, NSSize) callconv(.c) Id;
    const f: F = @ptrCast(&objc_msgSend);
    return f(recv, selector(name), image, size);
}

fn msg1u64(recv: Id, name: [*:0]const u8, arg: u64) Id {
    const F = *const fn (Id, Sel, u64) callconv(.c) Id;
    const f: F = @ptrCast(&objc_msgSend);
    return f(recv, selector(name), arg);
}

fn msg1u8(recv: Id, name: [*:0]const u8, arg: u8) u8 {
    const F = *const fn (Id, Sel, u8) callconv(.c) u8;
    const f: F = @ptrCast(&objc_msgSend);
    return f(recv, selector(name), arg);
}

fn msgBool(recv: Id, name: [*:0]const u8) u8 {
    const F = *const fn (Id, Sel) callconv(.c) u8;
    const f: F = @ptrCast(&objc_msgSend);
    return f(recv, selector(name));
}

fn msgStr(recv: Id, name: [*:0]const u8, text: [*:0]const u8) Id {
    const F = *const fn (Id, Sel, [*:0]const u8) callconv(.c) Id;
    const f: F = @ptrCast(&objc_msgSend);
    return f(recv, selector(name), text);
}

fn msgF64(recv: Id, name: [*:0]const u8, value: f64) Id {
    const F = *const fn (Id, Sel, f64) callconv(.c) Id;
    const f: F = @ptrCast(&objc_msgSend);
    return f(recv, selector(name), value);
}

fn msgI64(recv: Id, name: [*:0]const u8) i64 {
    const F = *const fn (Id, Sel) callconv(.c) i64;
    const f: F = @ptrCast(&objc_msgSend);
    return f(recv, selector(name));
}

fn msgCstr(recv: Id, name: [*:0]const u8) ?[*:0]const u8 {
    const F = *const fn (Id, Sel) callconv(.c) ?[*:0]const u8;
    const f: F = @ptrCast(&objc_msgSend);
    return f(recv, selector(name));
}

fn msgRect(recv: Id, name: [*:0]const u8, rect: NSRect) Id {
    const F = *const fn (Id, Sel, NSRect) callconv(.c) Id;
    const f: F = @ptrCast(&objc_msgSend);
    return f(recv, selector(name), rect);
}

fn msgRectMask(recv: Id, name: [*:0]const u8, rect: NSRect, style: u64, backing: u64, defer_window: u8) Id {
    const F = *const fn (Id, Sel, NSRect, u64, u64, u8) callconv(.c) Id;
    const f: F = @ptrCast(&objc_msgSend);
    return f(recv, selector(name), rect, style, backing, defer_window);
}

fn msgNext(recv: Id, mask: u64, until: Id, mode: Id, dequeue: u8) ?Id {
    const F = *const fn (Id, Sel, u64, Id, Id, u8) callconv(.c) Id;
    const f: F = @ptrCast(&objc_msgSend);
    return f(recv, selector("nextEventMatchingMask:untilDate:inMode:dequeue:"), mask, until, mode, dequeue);
}
