//! DMG Serial Link Port (SB 0xFF01, SC 0xFF02) with 8192 Hz internal shift clock and output capture.
const std = @import("std");
const InterruptController = @import("../interrupts.zig").InterruptController;

pub const capture_capacity: usize = 8192;
pub const t_cycles_per_bit: u16 = 512;

pub const Serial = struct {
    sb: u8 = 0x00,
    sc: u8 = 0x7E,
    transfer_active: bool = false,
    outgoing_latch: u8 = 0,
    bits_remaining: u4 = 0,
    bit_t_counter: u16 = 0,
    output_buf: [capture_capacity]u8 = @splat(0),
    output_len: usize = 0,

    pub fn readSb(self: *const Serial) u8 {
        return self.sb;
    }

    pub fn writeSb(self: *Serial, val: u8) void {
        self.sb = val;
    }

    pub fn readSc(self: *const Serial) u8 {
        return 0x7E | (self.sc & 0x81);
    }

    pub fn writeSc(self: *Serial, val: u8) void {
        self.sc = 0x7E | (val & 0x81);
        if ((val & 0x81) == 0x81) {
            self.transfer_active = true;
            self.outgoing_latch = self.sb;
            self.bits_remaining = 8;
            self.bit_t_counter = 0;
        } else if ((val & 0x80) == 0) {
            self.transfer_active = false;
        }
    }

    pub fn tick(self: *Serial, t_cycles: u16, interrupts: *InterruptController) void {
        if (!self.transfer_active or (self.sc & 0x01) == 0) return;

        self.bit_t_counter += t_cycles;
        while (self.bit_t_counter >= t_cycles_per_bit and self.transfer_active) {
            self.bit_t_counter -= t_cycles_per_bit;
            // Shift out MSB, shift in 1 (open link cable)
            self.sb = (self.sb << 1) | 0x01;
            self.bits_remaining -= 1;
            if (self.bits_remaining == 0) {
                self.transfer_active = false;
                self.sc &= ~@as(u8, 0x80);
                if (self.output_len < capture_capacity) {
                    self.output_buf[self.output_len] = self.outgoing_latch;
                    self.output_len += 1;
                }
                interrupts.request(.serial);
            }
        }
    }

    pub fn outputSlice(self: *const Serial) []const u8 {
        return self.output_buf[0..self.output_len];
    }

    pub fn clearOutput(self: *Serial) void {
        self.output_len = 0;
    }
};

test "Serial shifts 8 bits in 4096 T-cycles, captures ASCII output, and raises Serial IRQ" {
    var ic: InterruptController = .{};
    var serial: Serial = .{};

    serial.writeSb('O');
    serial.writeSc(0x81);
    try std.testing.expectEqual(@as(u8, 0xFF), serial.readSc());

    // Advance 4092 T-cycles -> not yet done
    serial.tick(4092, &ic);
    try std.testing.expect((serial.readSc() & 0x80) != 0);
    try std.testing.expectEqual(@as(usize, 0), serial.outputSlice().len);

    // Final 4 T-cycles -> 4096 T-cycles complete!
    serial.tick(4, &ic);
    try std.testing.expect((serial.readSc() & 0x80) == 0);
    try std.testing.expectEqual(@as(u8, 0xFF), serial.readSb());
    try std.testing.expectEqualStrings("O", serial.outputSlice());
    try std.testing.expect((ic.if_reg & 0x08) != 0);
}
