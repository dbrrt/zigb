//! Linux GTK 4 window backend for zigb.
//! `libgtk-4.so.1` is loaded dynamically via `dlopen` when a window opens, so builds need no GTK development headers.
const std = @import("std");
const dl = @import("dl.zig");

const Obj = ?*anyopaque;

const Api = struct {
    g_main_context_iteration: *const fn (Obj, c_int) callconv(.c) c_int,
    g_main_context_pending: *const fn (Obj) callconv(.c) c_int,
    g_get_monotonic_time: *const fn () callconv(.c) i64,
    g_timeout_add: *const fn (c_uint, *const fn (?*anyopaque) callconv(.c) c_int, ?*anyopaque) callconv(.c) c_uint,
    g_source_remove: *const fn (c_uint) callconv(.c) c_int,
    g_usleep: *const fn (c_ulong) callconv(.c) void,
    g_set_prgname: *const fn ([*:0]const u8) callconv(.c) void,
    g_set_application_name: *const fn ([*:0]const u8) callconv(.c) void,
    g_malloc: *const fn (usize) callconv(.c) ?[*]u8,
    g_free: *const fn (?*anyopaque) callconv(.c) void,
    g_bytes_new_take: *const fn (?*anyopaque, usize) callconv(.c) Obj,
    g_bytes_unref: *const fn (Obj) callconv(.c) void,
    g_signal_connect_data: *const fn (Obj, [*:0]const u8, *const anyopaque, ?*anyopaque, ?*anyopaque, c_int) callconv(.c) c_ulong,
    g_object_unref: *const fn (Obj) callconv(.c) void,
    g_file_get_path: *const fn (Obj) callconv(.c) ?[*:0]u8,
    g_simple_action_group_new: *const fn () callconv(.c) Obj,
    g_simple_action_new: *const fn ([*:0]const u8, ?*const anyopaque) callconv(.c) Obj,
    g_action_map_add_action: *const fn (Obj, Obj) callconv(.c) void,
    g_menu_new: *const fn () callconv(.c) Obj,
    g_menu_append: *const fn (Obj, [*:0]const u8, [*:0]const u8) callconv(.c) void,
    gdk_memory_texture_new: *const fn (c_int, c_int, c_int, Obj, usize) callconv(.c) Obj,
    gtk_init_check: *const fn () callconv(.c) c_int,
    gtk_window_new: *const fn () callconv(.c) Obj,
    gtk_window_set_title: *const fn (Obj, [*:0]const u8) callconv(.c) void,
    gtk_window_set_resizable: *const fn (Obj, c_int) callconv(.c) void,
    gtk_window_set_child: *const fn (Obj, Obj) callconv(.c) void,
    gtk_window_set_modal: *const fn (Obj, c_int) callconv(.c) void,
    gtk_window_set_transient_for: *const fn (Obj, Obj) callconv(.c) void,
    gtk_window_present: *const fn (Obj) callconv(.c) void,
    gtk_window_close: *const fn (Obj) callconv(.c) void,
    gtk_window_is_active: *const fn (Obj) callconv(.c) c_int,
    gtk_widget_set_visible: *const fn (Obj, c_int) callconv(.c) void,
    gtk_widget_get_mapped: *const fn (Obj) callconv(.c) c_int,
    gtk_widget_get_height: *const fn (Obj) callconv(.c) c_int,
    gtk_widget_set_halign: *const fn (Obj, c_int) callconv(.c) void,
    gtk_widget_set_valign: *const fn (Obj, c_int) callconv(.c) void,
    gtk_widget_set_margin_top: *const fn (Obj, c_int) callconv(.c) void,
    gtk_widget_set_margin_bottom: *const fn (Obj, c_int) callconv(.c) void,
    gtk_widget_set_margin_start: *const fn (Obj, c_int) callconv(.c) void,
    gtk_widget_set_margin_end: *const fn (Obj, c_int) callconv(.c) void,
    gtk_widget_set_size_request: *const fn (Obj, c_int, c_int) callconv(.c) void,
    gtk_widget_add_css_class: *const fn (Obj, [*:0]const u8) callconv(.c) void,
    gtk_widget_add_controller: *const fn (Obj, Obj) callconv(.c) void,
    gtk_widget_insert_action_group: *const fn (Obj, [*:0]const u8, Obj) callconv(.c) void,
    gtk_event_controller_key_new: *const fn () callconv(.c) Obj,
    gtk_event_controller_motion_new: *const fn () callconv(.c) Obj,
    gtk_event_controller_set_propagation_phase: *const fn (Obj, c_int) callconv(.c) void,
    gtk_overlay_new: *const fn () callconv(.c) Obj,
    gtk_overlay_set_child: *const fn (Obj, Obj) callconv(.c) void,
    gtk_overlay_add_overlay: *const fn (Obj, Obj) callconv(.c) void,
    gtk_picture_new: *const fn () callconv(.c) Obj,
    gtk_picture_set_paintable: *const fn (Obj, Obj) callconv(.c) void,
    gtk_picture_set_keep_aspect_ratio: *const fn (Obj, c_int) callconv(.c) void,
    gtk_picture_set_can_shrink: *const fn (Obj, c_int) callconv(.c) void,
    gtk_box_new: *const fn (c_int, c_int) callconv(.c) Obj,
    gtk_box_append: *const fn (Obj, Obj) callconv(.c) void,
    gtk_label_new: *const fn ([*:0]const u8) callconv(.c) Obj,
    gtk_label_set_wrap: *const fn (Obj, c_int) callconv(.c) void,
    gtk_label_set_max_width_chars: *const fn (Obj, c_int) callconv(.c) void,
    gtk_label_set_xalign: *const fn (Obj, f32) callconv(.c) void,
    gtk_button_new_with_label: *const fn ([*:0]const u8) callconv(.c) Obj,
    gtk_menu_button_new: *const fn () callconv(.c) Obj,
    gtk_menu_button_set_label: *const fn (Obj, [*:0]const u8) callconv(.c) void,
    gtk_menu_button_set_has_frame: *const fn (Obj, c_int) callconv(.c) void,
    gtk_menu_button_set_menu_model: *const fn (Obj, Obj) callconv(.c) void,
    gtk_menu_button_get_popover: *const fn (Obj) callconv(.c) Obj,
    gtk_file_chooser_native_new: *const fn ([*:0]const u8, Obj, c_int, ?[*:0]const u8, ?[*:0]const u8) callconv(.c) Obj,
    gtk_file_chooser_add_filter: *const fn (Obj, Obj) callconv(.c) void,
    gtk_file_chooser_get_file: *const fn (Obj) callconv(.c) Obj,
    gtk_file_filter_new: *const fn () callconv(.c) Obj,
    gtk_file_filter_set_name: *const fn (Obj, [*:0]const u8) callconv(.c) void,
    gtk_file_filter_add_pattern: *const fn (Obj, [*:0]const u8) callconv(.c) void,
    gtk_native_dialog_set_modal: *const fn (Obj, c_int) callconv(.c) void,
    gtk_native_dialog_show: *const fn (Obj) callconv(.c) void,
};

const horizontal: c_int = 0;
const vertical: c_int = 1;
const align_fill: c_int = 0;
const align_start: c_int = 1;
const align_end: c_int = 2;
const phase_capture: c_int = 1;
const connect_swapped: c_int = 2;
const action_open: c_int = 0;
const response_accept: c_int = -3;
const rgba_premultiplied: c_int = 2;
const key_escape: c_uint = 0xff1b;

const Session = struct {
    window: Obj = null,
    picture: Obj = null,
    strip: Obj = null,
    buttons: [2]Obj = @splat(null),
    open: bool = false,
    sized: bool = false,
    modal: bool = false,
    idle: bool = false,
    menu_on: bool = false,
    latched: bool = false,
    inside: bool = false,
    pointer_y: f64 = 0,
    due: i64 = 0,
};

var gtk: Api = undefined;
var loaded: enum { untried, ready, missing } = .untried;
var session: Session = .{};
var keys: [256]bool = @splat(false);
var period_us: i64 = 16_743;
var rom_ready: bool = false;
var rom_path: [1024]u8 = undefined;
var rom_len: usize = 0;
var demo_requested: bool = false;

fn ready() bool {
    if (loaded == .untried) {
        loaded = .missing;
        if (dl.load(Api, "libgtk-4.so.1")) |api| {
            gtk = api;
            gtk.g_set_prgname("zigb");
            gtk.g_set_application_name("zigb");
            if (gtk.gtk_init_check() != 0) loaded = .ready;
        }
    }
    return loaded == .ready;
}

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
    return code < keys.len and keys[code];
}

pub fn setPeriodUs(us: i64) void {
    period_us = @max(us, 1000);
}

pub fn paint(pixels: []const u8, width: u32, height: u32, win_w: u32, win_h: u32) error{Failed}!void {
    if (width == 0 or height == 0 or pixels.len < @as(usize, width) * height * 4) return error.Failed;
    if (!ready()) return error.Failed;
    if (session.window == null) try openShell(win_w, win_h, true);
    try showFrame(pixels, width, height);
}

pub fn showStatic(pixels: []const u8, width: u32, height: u32, win_w: u32, win_h: u32) error{ Unsupported, Failed }!void {
    if (width == 0 or height == 0 or pixels.len < @as(usize, width) * height * 4) return error.Failed;
    if (!ready()) return error.Unsupported;
    if (session.window == null) try openShell(win_w, win_h, false);
    try showFrame(pixels, width, height);
    while (session.open) {
        _ = gtk.g_main_context_iteration(null, 1);
        relax();
    }
}

fn showFrame(pixels: []const u8, width: u32, height: u32) error{Failed}!void {
    const len = @as(usize, width) * height * 4;
    const copy = gtk.g_malloc(len) orelse return error.Failed;
    @memcpy(copy[0..len], pixels[0..len]);
    var at: usize = 3;
    while (at < len) : (at += 4) copy[at] = 255;
    const bytes = gtk.g_bytes_new_take(copy, len) orelse return error.Failed;
    defer gtk.g_bytes_unref(bytes);
    const texture = gtk.gdk_memory_texture_new(@intCast(width), @intCast(height), rgba_premultiplied, bytes, @as(usize, width) * 4) orelse return error.Failed;
    defer gtk.g_object_unref(texture);
    gtk.gtk_picture_set_paintable(session.picture, texture);
}

fn openShell(win_w: u32, win_h: u32, menus: bool) error{Failed}!void {
    const window = gtk.gtk_window_new() orelse return error.Failed;
    gtk.gtk_window_set_title(window, "zigb");
    const picture = gtk.gtk_picture_new();
    gtk.gtk_picture_set_keep_aspect_ratio(picture, 1);
    gtk.gtk_picture_set_can_shrink(picture, 1);
    gtk.gtk_widget_set_size_request(picture, @intCast(win_w), @intCast(win_h));
    const overlay = gtk.gtk_overlay_new();
    gtk.gtk_overlay_set_child(overlay, picture);
    gtk.gtk_window_set_child(window, overlay);
    session = .{ .window = window, .picture = picture, .open = true };
    connect(window, "close-request", &onCloseRequest, null);

    const typed = gtk.gtk_event_controller_key_new();
    gtk.gtk_event_controller_set_propagation_phase(typed, phase_capture);
    connect(typed, "key-pressed", &onKeyPressed, null);
    connect(typed, "key-released", &onKeyReleased, null);
    gtk.gtk_widget_add_controller(window, typed);

    if (menus) addMenus(overlay);
    gtk.gtk_window_present(window);
}

fn connect(instance: Obj, signal: [*:0]const u8, handler: *const anyopaque, data: ?*anyopaque) void {
    _ = gtk.g_signal_connect_data(instance, signal, handler, data, null, 0);
}

const MenuItem = struct { title: [*:0]const u8, action: [*:0]const u8 };

fn addMenus(overlay: Obj) void {
    const group = gtk.g_simple_action_group_new();
    defer gtk.g_object_unref(group);
    addAction(group, "open", &onOpenRom);
    addAction(group, "demo", &onRunDemo);
    addAction(group, "close", &onClose);
    addAction(group, "controls", &onControls);
    addAction(group, "about", &onAbout);
    gtk.gtk_widget_insert_action_group(session.window, "win", group);

    const strip = gtk.gtk_box_new(horizontal, 0);
    gtk.gtk_widget_add_css_class(strip, "background");
    gtk.gtk_widget_set_halign(strip, align_fill);
    gtk.gtk_widget_set_valign(strip, align_start);

    const file = menuOf(&.{
        .{ .title = "Open ROM…", .action = "win.open" },
        .{ .title = "Run Demo", .action = "win.demo" },
        .{ .title = "Close", .action = "win.close" },
    });
    defer gtk.g_object_unref(file);
    const help = menuOf(&.{
        .{ .title = "Controls", .action = "win.controls" },
        .{ .title = "About", .action = "win.about" },
    });
    defer gtk.g_object_unref(help);

    session.buttons = .{
        pullDown(strip, "File", file),
        pullDown(strip, "Help", help),
    };
    gtk.gtk_widget_set_visible(strip, 0);
    gtk.gtk_overlay_add_overlay(overlay, strip);
    session.strip = strip;

    const pointer = gtk.gtk_event_controller_motion_new();
    connect(pointer, "enter", &onMotion, null);
    connect(pointer, "motion", &onMotion, null);
    connect(pointer, "leave", &onLeave, null);
    gtk.gtk_widget_add_controller(overlay, pointer);
}

fn addAction(group: Obj, name: [*:0]const u8, handler: *const anyopaque) void {
    const action = gtk.g_simple_action_new(name, null);
    connect(action, "activate", handler, null);
    gtk.g_action_map_add_action(group, action);
    gtk.g_object_unref(action);
}

fn menuOf(items: []const MenuItem) Obj {
    const menu = gtk.g_menu_new();
    for (items) |item| gtk.g_menu_append(menu, item.title, item.action);
    return menu;
}

fn pullDown(strip: Obj, name: [*:0]const u8, menu: Obj) Obj {
    const button = gtk.gtk_menu_button_new();
    gtk.gtk_menu_button_set_label(button, name);
    gtk.gtk_menu_button_set_has_frame(button, 0);
    gtk.gtk_menu_button_set_menu_model(button, menu);
    gtk.gtk_box_append(strip, button);
    return button;
}

fn menuOpen() bool {
    for (session.buttons) |button| {
        const popover = gtk.gtk_menu_button_get_popover(button orelse continue) orelse continue;
        if (gtk.gtk_widget_get_mapped(popover) != 0) return true;
    }
    return false;
}

fn onCloseRequest(_: Obj, _: ?*anyopaque) callconv(.c) c_int {
    if (!session.modal) close();
    return 1;
}

fn onClose(_: Obj, _: Obj, _: ?*anyopaque) callconv(.c) void {
    close();
}

fn close() void {
    session.open = false;
    gtk.gtk_widget_set_visible(session.window, 0);
}

fn onKeyPressed(_: Obj, keyval: c_uint, keycode: c_uint, _: c_uint, _: ?*anyopaque) callconv(.c) c_int {
    if (menuOpen()) return 0;
    if (keycode >= keys.len) return 1;
    if (keyval == key_escape and !keys[keycode]) session.latched = !session.latched;
    keys[keycode] = true;
    return 1;
}

fn onKeyReleased(_: Obj, _: c_uint, keycode: c_uint, _: c_uint, _: ?*anyopaque) callconv(.c) void {
    if (keycode < keys.len) keys[keycode] = false;
}

fn onMotion(_: Obj, _: f64, y: f64, _: ?*anyopaque) callconv(.c) void {
    session.inside = true;
    session.pointer_y = y;
}

fn onLeave(_: Obj, _: ?*anyopaque) callconv(.c) void {
    session.inside = false;
}

fn onOpenRom(_: Obj, _: Obj, _: ?*anyopaque) callconv(.c) void {
    const chooser = gtk.gtk_file_chooser_native_new("Open ROM", session.window, action_open, null, null) orelse return;
    defer gtk.g_object_unref(chooser);
    const filter = gtk.gtk_file_filter_new();
    gtk.gtk_file_filter_set_name(filter, "Game Boy cartridges");
    const patterns = [_][*:0]const u8{ "*.gb", "*.dmg", "*.GB", "*.DMG" };
    for (patterns) |pattern| gtk.gtk_file_filter_add_pattern(filter, pattern);
    gtk.gtk_file_chooser_add_filter(chooser, filter);
    gtk.g_object_unref(filter);

    var response: c_int = 0;
    connect(chooser, "response", &onResponse, &response);
    gtk.gtk_native_dialog_set_modal(chooser, 1);
    gtk.gtk_native_dialog_show(chooser);
    session.modal = true;
    while (response == 0) _ = gtk.g_main_context_iteration(null, 1);
    session.modal = false;
    if (response != response_accept) return;

    const picked = gtk.gtk_file_chooser_get_file(chooser) orelse return;
    defer gtk.g_object_unref(picked);
    const path = gtk.g_file_get_path(picked) orelse return;
    defer gtk.g_free(path);
    const bytes = std.mem.span(path);
    if (bytes.len == 0 or bytes.len > rom_path.len) return;
    @memcpy(rom_path[0..bytes.len], bytes);
    rom_len = bytes.len;
    rom_ready = true;
}

fn onResponse(_: Obj, response: c_int, data: ?*anyopaque) callconv(.c) void {
    const slot: *c_int = @ptrCast(@alignCast(data));
    slot.* = response;
}

fn onRunDemo(_: Obj, _: Obj, _: ?*anyopaque) callconv(.c) void {
    demo_requested = true;
}

fn onControls(_: Obj, _: Obj, _: ?*anyopaque) callconv(.c) void {
    inform(
        "Controls",
        "Arrows are the D-Pad. X is A, Z or C is B, Return is Start, and Backspace or Right Shift is Select. Escape toggles the menu bar.",
    );
}

fn onAbout(_: Obj, _: Obj, _: ?*anyopaque) callconv(.c) void {
    inform("zigb 0.1.0", "A Nintendo Game Boy (DMG-01) emulator in pure Zig.");
}

pub fn inform(title: [*:0]const u8, body: [*:0]const u8) void {
    if (!ready()) return;
    const dialog = gtk.gtk_window_new() orelse return;
    gtk.gtk_window_set_title(dialog, title);
    gtk.gtk_window_set_resizable(dialog, 0);
    const box = gtk.gtk_box_new(vertical, 18);
    gtk.gtk_widget_set_margin_top(box, 18);
    gtk.gtk_widget_set_margin_bottom(box, 18);
    gtk.gtk_widget_set_margin_start(box, 18);
    gtk.gtk_widget_set_margin_end(box, 18);
    gtk.gtk_widget_set_size_request(box, 280, -1);
    const text = gtk.gtk_label_new(body);
    gtk.gtk_label_set_wrap(text, 1);
    gtk.gtk_label_set_max_width_chars(text, 44);
    gtk.gtk_label_set_xalign(text, 0);
    gtk.gtk_box_append(box, text);
    const ok = gtk.gtk_button_new_with_label("OK");
    gtk.gtk_widget_set_halign(ok, align_end);
    _ = gtk.g_signal_connect_data(ok, "clicked", @ptrCast(gtk.gtk_window_close), dialog, null, connect_swapped);
    gtk.gtk_box_append(box, ok);
    gtk.gtk_window_set_child(dialog, box);
    const typed = gtk.gtk_event_controller_key_new();
    connect(typed, "key-pressed", &onDialogKey, dialog);
    gtk.gtk_widget_add_controller(dialog, typed);
    runModal(dialog);
}

fn onDialogKey(_: Obj, keyval: c_uint, _: c_uint, _: c_uint, dialog: ?*anyopaque) callconv(.c) c_int {
    if (keyval != key_escape) return 0;
    gtk.gtk_window_close(dialog);
    return 1;
}

fn runModal(dialog: Obj) void {
    var closed = false;
    connect(dialog, "close-request", &onDialogClosed, &closed);
    gtk.gtk_window_set_modal(dialog, 1);
    if (session.open) gtk.gtk_window_set_transient_for(dialog, session.window);
    gtk.gtk_window_present(dialog);
    const was = session.modal;
    session.modal = true;
    while (!closed) _ = gtk.g_main_context_iteration(null, 1);
    session.modal = was;
}

fn onDialogClosed(_: Obj, data: ?*anyopaque) callconv(.c) c_int {
    const closed: *bool = @ptrCast(@alignCast(data));
    closed.* = true;
    return 0;
}

pub fn pump() bool {
    if (!session.open) return false;
    session.idle = false;
    drain();
    pace();
    return settle();
}

pub fn pumpFor(seconds: f64) bool {
    if (!session.open) return false;
    session.idle = true;
    session.due = 0;
    wait(@intFromFloat(seconds * 1000));
    return settle();
}

fn settle() bool {
    drain();
    if (!session.open) return false;
    relax();
    if (gtk.gtk_window_is_active(session.window) == 0) @memset(&keys, false);
    syncMenu();
    return true;
}

fn relax() void {
    if (session.sized or gtk.gtk_widget_get_height(session.picture) <= 0) return;
    session.sized = true;
    gtk.gtk_widget_set_size_request(session.picture, -1, -1);
}

fn drain() void {
    var left: u8 = 64;
    while (left > 0 and gtk.g_main_context_pending(null) != 0) : (left -= 1) {
        _ = gtk.g_main_context_iteration(null, 0);
    }
}

fn wait(ms: c_uint) void {
    var fired = false;
    const id = gtk.g_timeout_add(ms, &onTimeout, &fired);
    _ = gtk.g_main_context_iteration(null, 1);
    if (!fired) _ = gtk.g_source_remove(id);
}

fn onTimeout(data: ?*anyopaque) callconv(.c) c_int {
    const fired: *bool = @ptrCast(@alignCast(data));
    fired.* = true;
    return 0;
}

fn pace() void {
    const now = gtk.g_get_monotonic_time();
    if (session.due == 0 or now - session.due > 4 * period_us) session.due = now;
    session.due += period_us;
    while (session.open) {
        const left = session.due - gtk.g_get_monotonic_time();
        if (left <= 0) return;
        if (left < 1000) return gtk.g_usleep(@intCast(left));
        wait(@intCast(@divTrunc(left, 1000)));
    }
}

fn syncMenu() void {
    const strip = session.strip orelse return;
    var reveal = session.latched or session.idle or menuOpen();
    if (!reveal and session.inside) {
        const zone: f64 = if (session.menu_on) @floatFromInt(gtk.gtk_widget_get_height(strip) + 8) else 14;
        reveal = session.pointer_y <= zone;
    }
    if (reveal == session.menu_on) return;
    session.menu_on = reveal;
    gtk.gtk_widget_set_visible(strip, @intFromBool(reveal));
}
