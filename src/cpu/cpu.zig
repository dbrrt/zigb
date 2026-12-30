//! Sharp SM83 CPU core with M-cycle-accurate bus stepping.
const std = @import("std");
const regs_mod = @import("registers.zig");
pub const Registers = regs_mod.Registers;
pub const Flags = regs_mod.Flags;
pub const Reg8 = regs_mod.Reg8;
pub const Reg16 = regs_mod.Reg16;
pub const Reg16Stack = regs_mod.Reg16Stack;
pub const Condition = regs_mod.Condition;
const Bus = @import("../bus/bus.zig").Bus;

pub const Cpu = struct {
    regs: Registers = .{},
    ime: bool = false,
    ei_pending: bool = false,
    halted: bool = false,
    stopped: bool = false,
    halt_bug: bool = false,

    pub fn initBootRom() Cpu {
        return .{ .regs = Registers.initBootRom() };
    }

    pub fn initPostBootDmg() Cpu {
        return .{ .regs = Registers.initPostBootDmg() };
    }

    pub inline fn internalCycle(_: *Cpu, bus: *Bus) void {
        bus.tickMCycle();
    }

    pub inline fn readByte(_: *Cpu, bus: *Bus, addr: u16) u8 {
        const val = bus.read(addr);
        bus.tickMCycle();
        return val;
    }

    pub inline fn writeByte(_: *Cpu, bus: *Bus, addr: u16, val: u8) void {
        bus.write(addr, val);
        bus.tickMCycle();
    }

    pub inline fn fetchByte(self: *Cpu, bus: *Bus) u8 {
        const pc = self.regs.pc;
        const val = self.readByte(bus, pc);
        if (self.halt_bug) {
            self.halt_bug = false;
        } else {
            self.regs.pc = pc +% 1;
        }
        return val;
    }

    pub inline fn fetchWord(self: *Cpu, bus: *Bus) u16 {
        const lo: u16 = self.fetchByte(bus);
        const hi: u16 = self.fetchByte(bus);
        return (hi << 8) | lo;
    }

    pub inline fn readReg8(self: *Cpu, bus: *Bus, r: Reg8) u8 {
        return switch (r) {
            .b => self.regs.b,
            .c => self.regs.c,
            .d => self.regs.d,
            .e => self.regs.e,
            .h => self.regs.h,
            .l => self.regs.l,
            .hl_ind => self.readByte(bus, self.regs.hl()),
            .a => self.regs.a,
        };
    }

    pub inline fn writeReg8(self: *Cpu, bus: *Bus, r: Reg8, val: u8) void {
        switch (r) {
            .b => self.regs.b = val,
            .c => self.regs.c = val,
            .d => self.regs.d = val,
            .e => self.regs.e = val,
            .h => self.regs.h = val,
            .l => self.regs.l = val,
            .hl_ind => self.writeByte(bus, self.regs.hl(), val),
            .a => self.regs.a = val,
        }
    }

    /// Execute one CPU step and return elapsed T-cycles.
    pub fn step(self: *Cpu, bus: *Bus) u32 {
        const start_t = bus.total_t_cycles;

        const promote_ei = self.ei_pending;
        const opcode = self.fetchByte(bus);
        if (promote_ei) {
            self.ime = true;
            self.ei_pending = false;
        }

        self.executeOpcode(bus, opcode);

        return @intCast(bus.total_t_cycles - start_t);
    }

    fn executeOpcode(self: *Cpu, bus: *Bus, opcode: u8) void {
        switch (opcode) {
            0x00 => {}, // NOP
            0x10 => { // STOP 0
                _ = self.fetchByte(bus);
                self.stopped = true;
            },
            0x27 => self.execDaa(),
            0x2F => { // CPL
                self.regs.a = ~self.regs.a;
                self.regs.f.n = true;
                self.regs.f.h = true;
            },
            0x37 => { // SCF
                self.regs.f.n = false;
                self.regs.f.h = false;
                self.regs.f.c = true;
            },
            0x3F => { // CCF
                self.regs.f.n = false;
                self.regs.f.h = false;
                self.regs.f.c = !self.regs.f.c;
            },
            0xF3 => { // DI
                self.ime = false;
                self.ei_pending = false;
            },
            0xFB => { // EI (delayed by 1 instruction)
                self.ei_pending = true;
            },
            else => {}, // Remaining opcodes added in Waves 009..015
        }
    }

    fn execDaa(self: *Cpu) void {
        var a = self.regs.a;
        var carry = self.regs.f.c;

        if (!self.regs.f.n) {
            if (self.regs.f.c or a > 0x99) {
                a +%= 0x60;
                carry = true;
            }
            if (self.regs.f.h or (a & 0x0F) > 0x09) {
                a +%= 0x06;
            }
        } else {
            if (self.regs.f.c) {
                a -%= 0x60;
            }
            if (self.regs.f.h) {
                a -%= 0x06;
            }
        }

        self.regs.a = a;
        self.regs.f.z = (a == 0);
        self.regs.f.h = false;
        self.regs.f.c = carry;
    }
};

test "CPU executes NOP, CPL, SCF, CCF, delayed EI, DI, and DAA with exact M-cycles" {
    var bus = Bus.init(null);
    // Place instructions in WRAM at 0xC000
    // 0x00 NOP, 0xFB EI, 0x00 NOP, 0xF3 DI, 0x2F CPL, 0x37 SCF, 0x3F CCF, 0x27 DAA
    const prog = [_]u8{ 0x00, 0xFB, 0x00, 0xF3, 0x2F, 0x37, 0x3F, 0x27 };
    for (prog, 0..) |b, i| bus.write(@intCast(0xC000 + i), b);

    var cpu = Cpu.initPostBootDmg();
    cpu.regs.pc = 0xC000;

    // NOP: 4 T-cycles
    try std.testing.expectEqual(@as(u32, 4), cpu.step(&bus));
    try std.testing.expect(!cpu.ime);

    // EI: IME still false right after EI
    try std.testing.expectEqual(@as(u32, 4), cpu.step(&bus));
    try std.testing.expect(!cpu.ime);

    // Next NOP promotes IME to true
    try std.testing.expectEqual(@as(u32, 4), cpu.step(&bus));
    try std.testing.expect(cpu.ime);

    // DI disables IME immediately
    _ = cpu.step(&bus);
    try std.testing.expect(!cpu.ime);

    // CPL
    cpu.regs.a = 0x55;
    _ = cpu.step(&bus);
    try std.testing.expectEqual(@as(u8, 0xAA), cpu.regs.a);
    try std.testing.expect(cpu.regs.f.n and cpu.regs.f.h);

    // SCF -> C=1, N=0, H=0
    _ = cpu.step(&bus);
    try std.testing.expect(cpu.regs.f.c and !cpu.regs.f.n and !cpu.regs.f.h);

    // CCF -> C=0
    _ = cpu.step(&bus);
    try std.testing.expect(!cpu.regs.f.c);

    // DAA: 0x45 + 0x38 = 0x7D (H=0, N=0, C=0) -> BCD 0x83, C=0
    cpu.regs.a = 0x7D;
    cpu.regs.f = .{ .z = false, .n = false, .h = false, .c = false };
    _ = cpu.step(&bus);
    try std.testing.expectEqual(@as(u8, 0x83), cpu.regs.a);
    try std.testing.expect(!cpu.regs.f.c and !cpu.regs.f.h and !cpu.regs.f.z);
}
