//! DMG OAM DMA Controller (0xFF46): 1-M-cycle startup + 160-M-cycle byte-by-byte OAM transfer.
const std = @import("std");

pub const TransferStep = struct {
    src: u16,
    oam_idx: u8,
};

pub const OamDma = struct {
    reg: u8 = 0xFF,
    active: bool = false,
    source_page: u8 = 0,
    byte_index: u8 = 0,
    pending_start: bool = false,
    pending_page: u8 = 0,
    startup_delay: u2 = 0,

    pub fn read(self: *const OamDma) u8 {
        return self.reg;
    }

    pub fn write(self: *OamDma, val: u8) void {
        self.reg = val;
        self.pending_start = true;
        self.pending_page = val;
        // 1 M-cycle delay after the write M-cycle finishes (2 ticks total including write M-cycle)
        self.startup_delay = 2;
    }

    pub inline fn isOamBlocked(self: *const OamDma) bool {
        return self.active;
    }

    /// Computes next `(src_addr, dst_oam_offset)` if a byte should be copied on this M-cycle.
    pub fn nextTransfer(self: *OamDma) ?TransferStep {
        var result: ?TransferStep = null;

        if (self.active) {
            const effective_page: u16 = if (self.source_page >= 0xFE)
                self.source_page - 0x20
            else
                self.source_page;
            const idx = self.byte_index;
            result = .{
                .src = (effective_page << 8) | @as(u16, idx),
                .oam_idx = idx,
            };
            self.byte_index += 1;
            if (self.byte_index >= 160) {
                self.active = false;
            }
        }

        if (self.pending_start) {
            self.startup_delay -= 1;
            if (self.startup_delay == 0) {
                self.pending_start = false;
                self.active = true;
                self.source_page = self.pending_page;
                self.byte_index = 0;
            }
        }

        return result;
    }
};

test "OamDma copies 160 bytes after startup delay, blocks OAM, and maps 0xFE page to 0xDE" {
    var dma: OamDma = .{};
    dma.write(0xFE); // Simulates write M-cycle: startup_delay=2

    // End of write M-cycle: tick 1 -> startup_delay=1, not active yet
    try std.testing.expect(dma.nextTransfer() == null);
    try std.testing.expect(!dma.isOamBlocked());

    // Startup M-cycle: tick 2 -> startup_delay=0 -> becomes active for NEXT M-cycle!
    try std.testing.expect(dma.nextTransfer() == null);
    try std.testing.expect(dma.isOamBlocked());

    // 160 transfer M-cycles
    for (0..160) |i| {
        const xfer = dma.nextTransfer().?;
        try std.testing.expectEqual(@as(u16, @intCast(0xDE00 + i)), xfer.src);
        try std.testing.expectEqual(@as(u8, @intCast(i)), xfer.oam_idx);
    }

    try std.testing.expect(!dma.isOamBlocked());
    try std.testing.expect(dma.nextTransfer() == null);
}
