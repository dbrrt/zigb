const std = @import("std");
const Io = std.Io;
const zigb = @import("zigb");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const io = init.io;

    var stdout_buf: [1024]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), io, &stdout_buf);
    const out = &stdout_file_writer.interface;

    if (args.len > 1 and (std.mem.eql(u8, args[1], "--version") or std.mem.eql(u8, args[1], "-V"))) {
        try out.print("zigb {s}\n", .{zigb.version});
    } else {
        try zigb.writeBanner(out);
        try out.writeAll("Usage: zigb [--version | --help]\n");
    }
    try out.flush();
}

test "banner writes version string" {
    var buf: [128]u8 = undefined;
    var writer: Io.Writer = .fixed(&buf);
    try zigb.writeBanner(&writer);
    try std.testing.expect(std.mem.startsWith(u8, writer.buffered(), "zigb 0.1.0"));
}
