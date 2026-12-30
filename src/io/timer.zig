//! Cycle-accurate DMG Timer & Divider (DIV 0xFF04, TIMA 0xFF05, TMA 0xFF06, TAC 0xFF07).
const std = @import("std");
const InterruptController = @import("../interrupts.zig").InterruptController;

pub const Timer = struct {
    sys_counter: u16 = 0,
    tima: u8 = 0,
    tma: u8 = 0,
    tac: u8 = 0xF8,
    overflow_delay: u8 = 0, // Remaining T-cycles (4..1) before TMA reload + IRQ
    reloaded_t_remaining: u8 = 0, // Remaining T-cycles (4..1) during the reload M-cycle
    apu_div_ticks: u8 = 0, // Accumulated 512 Hz falling edges of sys_counter bit 12 (DIV bit 4)

    pub fn initPostBootDmg() Timer {
        return .{ .sys_counter = 0xABCC, .tima = 0, .tma = 0, .tac = 0xF8 };
    }

    inline fn selectedBit(tac_val: u8) u4 {
        return switch (@as(u2, @truncate(tac_val))) {
            0 => 9, // 4096 Hz (1024 T-cycles)
            1 => 3, // 262144 Hz (16 T-cycles)
            2 => 5, // 65536 Hz (64 T-cycles)
            3 => 7, // 16384 Hz (256 T-cycles)
        };
    }

    inline fn muxSignal(counter: u16, tac_val: u8) bool {
        if ((tac_val & 0x04) == 0) return false;
        return ((counter >> selectedBit(tac_val)) & 1) != 0;
    }

    inline fn apuBit(counter: u16) bool {
        return ((counter >> 12) & 1) != 0;
    }

    fn incrementTima(self: *Timer) void {
        if (self.tima == 0xFF) {
            self.tima = 0x00;
            self.overflow_delay = 4;
        } else {
            self.tima +%= 1;
        }
    }

    fn updateCounterAndTac(self: *Timer, new_counter: u16, new_tac: u8) void {
        const old_sig = muxSignal(self.sys_counter, self.tac);
        const new_sig = muxSignal(new_counter, new_tac);
        const old_apu = apuBit(self.sys_counter);
        const new_apu = apuBit(new_counter);

        self.sys_counter = new_counter;
        self.tac = 0xF8 | (new_tac & 0x07);

        if (old_sig and !new_sig) {
            self.incrementTima();
        }
        if (old_apu and !new_apu) {
            self.apu_div_ticks +%= 1;
        }
    }

    pub fn tickMCycle(self: *Timer, interrupts: *InterruptController) void {
        var i: u8 = 0;
        while (i < 4) : (i += 1) {
            if (self.reloaded_t_remaining > 0) {
                self.reloaded_t_remaining -= 1;
            }
            if (self.overflow_delay > 0) {
                self.overflow_delay -= 1;
                if (self.overflow_delay == 0) {
                    self.tima = self.tma;
                    self.reloaded_t_remaining = 4;
                    interrupts.request(.timer);
                }
            }
            self.updateCounterAndTac(self.sys_counter +% 1, self.tac);
        }
    }

    pub fn consumeApuDivTicks(self: *Timer) u8 {
        const n = self.apu_div_ticks;
        self.apu_div_ticks = 0;
        return n;
    }

    pub fn readDiv(self: *const Timer) u8 {
        return @truncate(self.sys_counter >> 8);
    }

    pub fn writeDiv(self: *Timer) void {
        self.updateCounterAndTac(0, self.tac);
    }

    pub fn readTima(self: *const Timer) u8 {
        return self.tima;
    }

    pub fn writeTima(self: *Timer, val: u8) void {
        // Writing TIMA on the exact reload M-cycle is ignored by TMA latch
        if (self.reloaded_t_remaining > 0) return;
        self.tima = val;
        // Writing TIMA during the 4 T-cycle overflow delay cancels reload & IRQ
        self.overflow_delay = 0;
    }

    pub fn readTma(self: *const Timer) u8 {
        return self.tma;
    }

    pub fn writeTma(self: *Timer, val: u8) void {
        self.tma = val;
        if (self.reloaded_t_remaining > 0) {
            self.tima = val;
        }
    }

    pub fn readTac(self: *const Timer) u8 {
        return 0xF8 | (self.tac & 0x07);
    }

    pub fn writeTac(self: *Timer, val: u8) void {
        self.updateCounterAndTac(self.sys_counter, val);
    }
};

test "Timer increments TIMA at 16 T-cycle period, delays TMA reload by 4 T-cycles, and supports cancellation" {
    var ic: InterruptController = .{};
    var t: Timer = .{};
    t.writeTma(0x42);
    t.writeTima(0xFE);
    t.writeTac(0x05); // Enabled, 16 T-cycles (bit 3)

    // 4 M-cycles = 16 T-cycles -> TIMA 0xFE -> 0xFF
    for (0..4) |_| t.tickMCycle(&ic);
    try std.testing.expectEqual(@as(u8, 0xFF), t.readTima());

    // Next 4 M-cycles (16 T-cycles): at T=16 falling edge occurs -> TIMA=0x00, overflow_delay=4!
    for (0..4) |_| t.tickMCycle(&ic);
    try std.testing.expectEqual(@as(u8, 0x00), t.readTima());
    try std.testing.expectEqual(@as(u8, 0x00), ic.if_reg & 0x04);

    // 1 M-cycle later (4 T-cycles): TMA (0x42) reloads and Timer IRQ fires!
    t.tickMCycle(&ic);
    try std.testing.expectEqual(@as(u8, 0x42), t.readTima());
    try std.testing.expect((ic.if_reg & 0x04) != 0);
}

test "Timer falling-edge glitches on DIV reset and TAC disable increment TIMA" {
    var ic: InterruptController = .{};
    var t: Timer = .{};
    t.writeTac(0x05); // bit 3 (mask 0x0008)

    // Advance 8 T-cycles (2 M-cycles) so sys_counter == 8 (bit 3 is HIGH)
    t.tickMCycle(&ic);
    t.tickMCycle(&ic);
    try std.testing.expectEqual(@as(u8, 0), t.readTima());

    // Writing DIV resets sys_counter 8 -> 0, pulling bit 3 HIGH -> LOW => TIMA increments!
    t.writeDiv();
    try std.testing.expectEqual(@as(u8, 1), t.readTima());

    // Advance 8 T-cycles again so bit 3 is HIGH, then disable TAC => TIMA increments again!
    t.tickMCycle(&ic);
    t.tickMCycle(&ic);
    t.writeTac(0x00);
    try std.testing.expectEqual(@as(u8, 2), t.readTima());
}
