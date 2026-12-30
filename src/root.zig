//! zigb — Cycle-accurate Nintendo Game Boy (DMG-01) emulator library.
const std = @import("std");

pub const types = @import("types.zig");
pub const version = types.version;

pub fn writeBanner(writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.print("zigb {s} - Nintendo Game Boy (DMG-01) Emulator\n", .{version});
}

test {
    std.testing.refAllDecls(@This());
}
