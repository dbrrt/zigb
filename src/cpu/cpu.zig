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

    pub inline fn pushWord(self: *Cpu, bus: *Bus, val: u16) void {
        self.regs.sp -%= 1;
        self.writeByte(bus, self.regs.sp, @truncate(val >> 8));
        self.regs.sp -%= 1;
        self.writeByte(bus, self.regs.sp, @truncate(val));
    }

    pub inline fn popWord(self: *Cpu, bus: *Bus) u16 {
        const lo: u16 = self.readByte(bus, self.regs.sp);
        self.regs.sp +%= 1;
        const hi: u16 = self.readByte(bus, self.regs.sp);
        self.regs.sp +%= 1;
        return (hi << 8) | lo;
    }

    fn addSpRelative(self: *Cpu, raw_offset: u8) u16 {
        const signed: i16 = @as(i8, @bitCast(raw_offset));
        const sp = self.regs.sp;
        self.regs.f = .{
            .z = false,
            .n = false,
            .h = ((sp & 0x000F) + (@as(u16, raw_offset) & 0x000F)) > 0x000F,
            .c = ((sp & 0x00FF) + @as(u16, raw_offset)) > 0x00FF,
        };
        return sp +% @as(u16, @bitCast(signed));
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

        if (self.halted and bus.interrupts.hasPending()) {
            self.halted = false;
        }

        if (self.ime and bus.interrupts.hasPending()) {
            self.serviceInterrupt(bus);
            return @intCast(bus.total_t_cycles - start_t);
        }

        if (self.halted) {
            self.internalCycle(bus);
            return @intCast(bus.total_t_cycles - start_t);
        }

        const promote_ei = self.ei_pending;
        const opcode = self.fetchByte(bus);
        if (promote_ei) {
            self.ime = true;
            self.ei_pending = false;
        }

        self.executeOpcode(bus, opcode);

        return @intCast(bus.total_t_cycles - start_t);
    }

    fn serviceInterrupt(self: *Cpu, bus: *Bus) void {
        self.ime = false;
        self.ei_pending = false;

        self.internalCycle(bus);
        self.internalCycle(bus);

        const pc = self.regs.pc;
        self.regs.sp -%= 1;
        self.writeByte(bus, self.regs.sp, @truncate(pc >> 8));

        // Re-evaluate pending interrupts after high-byte push (handles SP==0x0000 writing 0xFFFF IE)
        const selected = bus.interrupts.highestPending();

        self.regs.sp -%= 1;
        self.writeByte(bus, self.regs.sp, @truncate(pc));

        self.internalCycle(bus);

        if (selected) |irq| {
            bus.interrupts.acknowledge(irq);
            self.regs.pc = irq.vector();
        } else {
            self.regs.pc = 0x0000;
        }
    }

    fn executeOpcode(self: *Cpu, bus: *Bus, opcode: u8) void {
        switch (opcode) {
            0x00 => {}, // NOP
            0x07 => { // RLCA
                const msb = (self.regs.a >> 7) != 0;
                self.regs.a = (self.regs.a << 1) | @intFromBool(msb);
                self.regs.f = .{ .z = false, .n = false, .h = false, .c = msb };
            },
            0x0F => { // RRCA
                const lsb = (self.regs.a & 0x01) != 0;
                self.regs.a = (self.regs.a >> 1) | (@as(u8, @intFromBool(lsb)) << 7);
                self.regs.f = .{ .z = false, .n = false, .h = false, .c = lsb };
            },
            0x17 => { // RLA
                const old_c: u8 = @intFromBool(self.regs.f.c);
                const msb = (self.regs.a >> 7) != 0;
                self.regs.a = (self.regs.a << 1) | old_c;
                self.regs.f = .{ .z = false, .n = false, .h = false, .c = msb };
            },
            0x1F => { // RRA
                const old_c: u8 = @intFromBool(self.regs.f.c);
                const lsb = (self.regs.a & 0x01) != 0;
                self.regs.a = (self.regs.a >> 1) | (old_c << 7);
                self.regs.f = .{ .z = false, .n = false, .h = false, .c = lsb };
            },
            0xCB => {
                const cb_op = self.fetchByte(bus);
                self.execCb(bus, cb_op);
            },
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

            // 8-bit INC / DEC
            0x04, 0x0C, 0x14, 0x1C, 0x24, 0x2C, 0x34, 0x3C => {
                const target: Reg8 = @enumFromInt(@as(u3, @truncate(opcode >> 3)));
                const old = self.readReg8(bus, target);
                const res = old +% 1;
                self.writeReg8(bus, target, res);
                self.regs.f.z = (res == 0);
                self.regs.f.n = false;
                self.regs.f.h = (old & 0x0F) == 0x0F;
            },
            0x05, 0x0D, 0x15, 0x1D, 0x25, 0x2D, 0x35, 0x3D => {
                const target: Reg8 = @enumFromInt(@as(u3, @truncate(opcode >> 3)));
                const old = self.readReg8(bus, target);
                const res = old -% 1;
                self.writeReg8(bus, target, res);
                self.regs.f.z = (res == 0);
                self.regs.f.n = true;
                self.regs.f.h = (old & 0x0F) == 0x00;
            },

            // 8-bit immediate loads: LD r, d8
            0x06, 0x0E, 0x16, 0x1E, 0x26, 0x2E, 0x36, 0x3E => {
                const dst: Reg8 = @enumFromInt(@as(u3, @truncate(opcode >> 3)));
                const imm = self.fetchByte(bus);
                self.writeReg8(bus, dst, imm);
            },

            // 8-bit register/indirect matrix: LD r, r' (0x76 is HALT, handled below)
            0x40...0x75, 0x77...0x7F => {
                const dst: Reg8 = @enumFromInt(@as(u3, @truncate(opcode >> 3)));
                const src: Reg8 = @enumFromInt(@as(u3, @truncate(opcode)));
                const val = self.readReg8(bus, src);
                self.writeReg8(bus, dst, val);
            },
            0x76 => { // HALT
                if (!self.ime and bus.interrupts.hasPending()) {
                    self.halt_bug = true;
                } else {
                    self.halted = true;
                }
            },

            // Indirect accumulator loads/stores
            0x02 => self.writeByte(bus, self.regs.bc(), self.regs.a),
            0x12 => self.writeByte(bus, self.regs.de(), self.regs.a),
            0x22 => self.writeByte(bus, self.regs.hlInc(), self.regs.a),
            0x32 => self.writeByte(bus, self.regs.hlDec(), self.regs.a),
            0x0A => self.regs.a = self.readByte(bus, self.regs.bc()),
            0x1A => self.regs.a = self.readByte(bus, self.regs.de()),
            0x2A => self.regs.a = self.readByte(bus, self.regs.hlInc()),
            0x3A => self.regs.a = self.readByte(bus, self.regs.hlDec()),

            // High-page & absolute 16-bit accumulator loads/stores
            0xE0 => {
                const off: u16 = self.fetchByte(bus);
                self.writeByte(bus, 0xFF00 | off, self.regs.a);
            },
            0xF0 => {
                const off: u16 = self.fetchByte(bus);
                self.regs.a = self.readByte(bus, 0xFF00 | off);
            },
            0xE2 => self.writeByte(bus, 0xFF00 | @as(u16, self.regs.c), self.regs.a),
            0xF2 => self.regs.a = self.readByte(bus, 0xFF00 | @as(u16, self.regs.c)),
            0xEA => {
                const addr = self.fetchWord(bus);
                self.writeByte(bus, addr, self.regs.a);
            },
            0xFA => {
                const addr = self.fetchWord(bus);
                self.regs.a = self.readByte(bus, addr);
            },

            // 16-bit loads & stack operations
            0x01, 0x11, 0x21, 0x31 => {
                const dst: Reg16 = @enumFromInt(@as(u2, @truncate(opcode >> 4)));
                const imm = self.fetchWord(bus);
                self.regs.set16(dst, imm);
            },
            0x03, 0x13, 0x23, 0x33 => { // INC rr
                const reg: Reg16 = @enumFromInt(@as(u2, @truncate(opcode >> 4)));
                self.regs.set16(reg, self.regs.get16(reg) +% 1);
                self.internalCycle(bus);
            },
            0x0B, 0x1B, 0x2B, 0x3B => { // DEC rr
                const reg: Reg16 = @enumFromInt(@as(u2, @truncate(opcode >> 4)));
                self.regs.set16(reg, self.regs.get16(reg) -% 1);
                self.internalCycle(bus);
            },
            0x09, 0x19, 0x29, 0x39 => { // ADD HL, rr
                const src: Reg16 = @enumFromInt(@as(u2, @truncate(opcode >> 4)));
                const hl: u32 = self.regs.hl();
                const rr: u32 = self.regs.get16(src);
                const sum = hl + rr;
                self.regs.setHl(@truncate(sum));
                self.regs.f.n = false;
                self.regs.f.h = ((hl & 0x0FFF) + (rr & 0x0FFF)) > 0x0FFF;
                self.regs.f.c = sum > 0xFFFF;
                self.internalCycle(bus);
            },
            0x08 => { // LD (a16), SP
                const addr = self.fetchWord(bus);
                self.writeByte(bus, addr, @truncate(self.regs.sp));
                self.writeByte(bus, addr +% 1, @truncate(self.regs.sp >> 8));
            },
            0xF9 => { // LD SP, HL
                self.regs.sp = self.regs.hl();
                self.internalCycle(bus);
            },
            0xC1, 0xD1, 0xE1, 0xF1 => { // POP rr
                const dst: Reg16Stack = @enumFromInt(@as(u2, @truncate(opcode >> 4)));
                const val = self.popWord(bus);
                self.regs.set16Stack(dst, val);
            },
            0xC5, 0xD5, 0xE5, 0xF5 => { // PUSH rr
                const src: Reg16Stack = @enumFromInt(@as(u2, @truncate(opcode >> 4)));
                self.internalCycle(bus);
                self.pushWord(bus, self.regs.get16Stack(src));
            },
            0xE8 => { // ADD SP, r8
                const raw = self.fetchByte(bus);
                self.internalCycle(bus);
                self.internalCycle(bus);
                self.regs.sp = self.addSpRelative(raw);
            },
            0xF8 => { // LD HL, SP+r8
                const raw = self.fetchByte(bus);
                self.internalCycle(bus);
                self.regs.setHl(self.addSpRelative(raw));
            },

            // Control flow: JR, JP, CALL, RET, RETI, RST
            0x18 => { // JR r8
                const off: i16 = @as(i8, @bitCast(self.fetchByte(bus)));
                self.internalCycle(bus);
                self.regs.pc +%= @as(u16, @bitCast(off));
            },
            0x20, 0x28, 0x30, 0x38 => { // JR cc, r8
                const cond: Condition = @enumFromInt(@as(u2, @truncate((opcode >> 3) & 0x03)));
                const off: i16 = @as(i8, @bitCast(self.fetchByte(bus)));
                if (self.regs.checkCondition(cond)) {
                    self.internalCycle(bus);
                    self.regs.pc +%= @as(u16, @bitCast(off));
                }
            },
            0xC3 => { // JP a16
                const target = self.fetchWord(bus);
                self.internalCycle(bus);
                self.regs.pc = target;
            },
            0xC2, 0xCA, 0xD2, 0xDA => { // JP cc, a16
                const cond: Condition = @enumFromInt(@as(u2, @truncate((opcode >> 3) & 0x03)));
                const target = self.fetchWord(bus);
                if (self.regs.checkCondition(cond)) {
                    self.internalCycle(bus);
                    self.regs.pc = target;
                }
            },
            0xE9 => { // JP HL
                self.regs.pc = self.regs.hl();
            },
            0xCD => { // CALL a16
                const target = self.fetchWord(bus);
                self.internalCycle(bus);
                self.pushWord(bus, self.regs.pc);
                self.regs.pc = target;
            },
            0xC4, 0xCC, 0xD4, 0xDC => { // CALL cc, a16
                const cond: Condition = @enumFromInt(@as(u2, @truncate((opcode >> 3) & 0x03)));
                const target = self.fetchWord(bus);
                if (self.regs.checkCondition(cond)) {
                    self.internalCycle(bus);
                    self.pushWord(bus, self.regs.pc);
                    self.regs.pc = target;
                }
            },
            0xC9 => { // RET
                const target = self.popWord(bus);
                self.internalCycle(bus);
                self.regs.pc = target;
            },
            0xD9 => { // RETI
                const target = self.popWord(bus);
                self.internalCycle(bus);
                self.regs.pc = target;
                self.ime = true;
            },
            0xC0, 0xC8, 0xD0, 0xD8 => { // RET cc
                const cond: Condition = @enumFromInt(@as(u2, @truncate((opcode >> 3) & 0x03)));
                self.internalCycle(bus);
                if (self.regs.checkCondition(cond)) {
                    const target = self.popWord(bus);
                    self.internalCycle(bus);
                    self.regs.pc = target;
                }
            },
            0xC7, 0xCF, 0xD7, 0xDF, 0xE7, 0xEF, 0xF7, 0xFF => { // RST vec
                self.internalCycle(bus);
                self.pushWord(bus, self.regs.pc);
                self.regs.pc = @as(u16, opcode & 0x38);
            },

            // 8-bit ALU matrix (register & (HL))
            0x80...0xBF => {
                const alu_op: u3 = @truncate(opcode >> 3);
                const src: Reg8 = @enumFromInt(@as(u3, @truncate(opcode)));
                const val = self.readReg8(bus, src);
                self.execAlu8(alu_op, val);
            },

            // 8-bit ALU immediate
            0xC6, 0xCE, 0xD6, 0xDE, 0xE6, 0xEE, 0xF6, 0xFE => {
                const alu_op: u3 = @truncate(opcode >> 3);
                const val = self.fetchByte(bus);
                self.execAlu8(alu_op, val);
            },

            // Illegal / unmapped SM83 opcodes hard-lock CPU until reset
            0xD3, 0xDB, 0xDD, 0xE3, 0xE4, 0xEB, 0xEC, 0xED, 0xF4, 0xFC, 0xFD => {
                self.ime = false;
                self.halted = true;
            },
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

    fn execAlu8(self: *Cpu, op: u3, val: u8) void {
        const a: u16 = self.regs.a;
        const b: u16 = val;
        const cy: u16 = if (self.regs.f.c) 1 else 0;

        switch (op) {
            0 => { // ADD
                const sum = a + b;
                const res: u8 = @truncate(sum);
                self.regs.a = res;
                self.regs.f = .{
                    .z = (res == 0),
                    .n = false,
                    .h = ((a & 0x0F) + (b & 0x0F)) > 0x0F,
                    .c = sum > 0xFF,
                };
            },
            1 => { // ADC
                const sum = a + b + cy;
                const res: u8 = @truncate(sum);
                self.regs.a = res;
                self.regs.f = .{
                    .z = (res == 0),
                    .n = false,
                    .h = ((a & 0x0F) + (b & 0x0F) + cy) > 0x0F,
                    .c = sum > 0xFF,
                };
            },
            2 => { // SUB
                const res: u8 = @truncate(a -% b);
                self.regs.a = res;
                self.regs.f = .{
                    .z = (res == 0),
                    .n = true,
                    .h = (a & 0x0F) < (b & 0x0F),
                    .c = a < b,
                };
            },
            3 => { // SBC
                const sub_total = b + cy;
                const res: u8 = @truncate(a -% sub_total);
                self.regs.a = res;
                self.regs.f = .{
                    .z = (res == 0),
                    .n = true,
                    .h = (a & 0x0F) < ((b & 0x0F) + cy),
                    .c = a < sub_total,
                };
            },
            4 => { // AND
                const res = self.regs.a & val;
                self.regs.a = res;
                self.regs.f = .{ .z = (res == 0), .n = false, .h = true, .c = false };
            },
            5 => { // XOR
                const res = self.regs.a ^ val;
                self.regs.a = res;
                self.regs.f = .{ .z = (res == 0), .n = false, .h = false, .c = false };
            },
            6 => { // OR
                const res = self.regs.a | val;
                self.regs.a = res;
                self.regs.f = .{ .z = (res == 0), .n = false, .h = false, .c = false };
            },
            7 => { // CP
                const res: u8 = @truncate(a -% b);
                self.regs.f = .{
                    .z = (res == 0),
                    .n = true,
                    .h = (a & 0x0F) < (b & 0x0F),
                    .c = a < b,
                };
            },
        }
    }

    fn execCb(self: *Cpu, bus: *Bus, cb_op: u8) void {
        const target: Reg8 = @enumFromInt(@as(u3, @truncate(cb_op)));
        const group: u2 = @truncate(cb_op >> 6);
        const bit_or_op: u3 = @truncate((cb_op >> 3) & 0x07);

        const val = self.readReg8(bus, target);

        switch (group) {
            0 => {
                var res: u8 = 0;
                var carry = false;
                switch (bit_or_op) {
                    0 => { // RLC
                        carry = (val >> 7) != 0;
                        res = (val << 1) | @intFromBool(carry);
                    },
                    1 => { // RRC
                        carry = (val & 0x01) != 0;
                        res = (val >> 1) | (@as(u8, @intFromBool(carry)) << 7);
                    },
                    2 => { // RL
                        const old_c: u8 = @intFromBool(self.regs.f.c);
                        carry = (val >> 7) != 0;
                        res = (val << 1) | old_c;
                    },
                    3 => { // RR
                        const old_c: u8 = @intFromBool(self.regs.f.c);
                        carry = (val & 0x01) != 0;
                        res = (val >> 1) | (old_c << 7);
                    },
                    4 => { // SLA
                        carry = (val >> 7) != 0;
                        res = val << 1;
                    },
                    5 => { // SRA (arithmetic right shift preserves bit 7)
                        carry = (val & 0x01) != 0;
                        res = (val >> 1) | (val & 0x80);
                    },
                    6 => { // SWAP
                        carry = false;
                        res = (val << 4) | (val >> 4);
                    },
                    7 => { // SRL
                        carry = (val & 0x01) != 0;
                        res = val >> 1;
                    },
                }
                self.writeReg8(bus, target, res);
                self.regs.f = .{ .z = (res == 0), .n = false, .h = false, .c = carry };
            },
            1 => { // BIT b, r
                const mask = @as(u8, 1) << bit_or_op;
                self.regs.f.z = (val & mask) == 0;
                self.regs.f.n = false;
                self.regs.f.h = true;
            },
            2 => { // RES b, r
                const mask = @as(u8, 1) << bit_or_op;
                self.writeReg8(bus, target, val & ~mask);
            },
            3 => { // SET b, r
                const mask = @as(u8, 1) << bit_or_op;
                self.writeReg8(bus, target, val | mask);
            },
        }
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

test "CPU 8-bit load instructions cover immediate, indirect, HL+/-, LDH, and a16 with exact cycles" {
    var bus = Bus.init(null);
    const prog = [_]u8{
        0x3E, 0x42, // LD A, 0x42 (8T)
        0x06, 0x99, // LD B, 0x99 (8T)
        0x4F, // LD C, A (4T)
        0x22, // LD (HL+), A (8T)
        0x36, 0x77, // LD (HL), 0x77 (12T)
        0x3A, // LD A, (HL-) (8T) -> A=0x77
        0xE0, 0x80, // LDH (0x80), A (12T)
        0x3E, 0x00, // LD A, 0 (8T)
        0xF0, 0x80, // LDH A, (0x80) (12T) -> A=0x77
        0xEA, 0x00, 0xD0, // LD (0xD000), A (16T)
        0x3E, 0x11, // LD A, 0x11 (8T)
        0xFA, 0x00, 0xD0, // LD A, (0xD000) (16T) -> A=0x77
    };
    for (prog, 0..) |b, i| bus.write(@intCast(0xC000 + i), b);

    var cpu = Cpu.initPostBootDmg();
    cpu.regs.pc = 0xC000;
    cpu.regs.setHl(0xC100);

    try std.testing.expectEqual(@as(u32, 8), cpu.step(&bus));
    try std.testing.expectEqual(@as(u8, 0x42), cpu.regs.a);
    try std.testing.expectEqual(@as(u32, 8), cpu.step(&bus));
    try std.testing.expectEqual(@as(u8, 0x99), cpu.regs.b);
    try std.testing.expectEqual(@as(u32, 4), cpu.step(&bus));
    try std.testing.expectEqual(@as(u8, 0x42), cpu.regs.c);
    try std.testing.expectEqual(@as(u32, 8), cpu.step(&bus));
    try std.testing.expectEqual(@as(u8, 0x42), bus.read(0xC100));
    try std.testing.expectEqual(@as(u16, 0xC101), cpu.regs.hl());
    try std.testing.expectEqual(@as(u32, 12), cpu.step(&bus));
    try std.testing.expectEqual(@as(u8, 0x77), bus.read(0xC101));
    try std.testing.expectEqual(@as(u32, 8), cpu.step(&bus));
    try std.testing.expectEqual(@as(u8, 0x77), cpu.regs.a);
    try std.testing.expectEqual(@as(u16, 0xC100), cpu.regs.hl());

    try std.testing.expectEqual(@as(u32, 12), cpu.step(&bus));
    _ = cpu.step(&bus);
    try std.testing.expectEqual(@as(u32, 12), cpu.step(&bus));
    try std.testing.expectEqual(@as(u8, 0x77), cpu.regs.a);

    try std.testing.expectEqual(@as(u32, 16), cpu.step(&bus));
    _ = cpu.step(&bus);
    try std.testing.expectEqual(@as(u32, 16), cpu.step(&bus));
    try std.testing.expectEqual(@as(u8, 0x77), cpu.regs.a);
}

test "CPU 16-bit loads, PUSH/POP AF masking, LD HL,SP+r8, and ADD SP,r8 flags/cycles" {
    var bus = Bus.init(null);
    const prog = [_]u8{
        0x31, 0x00, 0xDF, // LD SP, 0xDF00 (12T)
        0x01, 0xEF, 0xBE, // LD BC, 0xBEEF (12T)
        0xC5, // PUSH BC (16T)
        0xF1, // POP AF (12T) -> AF = 0xBEE0 (low nibble masked!)
        0x08, 0x10, 0xC2, // LD (0xC210), SP (20T)
        0xF8, 0xFF, // LD HL, SP-1 (12T) -> 0xDF00 + 0xFF => 0xDEFF, H=0, C=0
        0xE8, 0xFF, // ADD SP, -1 (16T) -> SP=0xDEFF, then next:
        0xE8, 0x02, // ADD SP, +2 (16T) -> 0xDEFF + 2 = 0xDF01, low 0xFF + 0x02 => H=1, C=1
        0xF9, // LD SP, HL (8T)
    };
    for (prog, 0..) |b, i| bus.write(@intCast(0xC000 + i), b);

    var cpu = Cpu.initPostBootDmg();
    cpu.regs.pc = 0xC000;

    try std.testing.expectEqual(@as(u32, 12), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xDF00), cpu.regs.sp);
    try std.testing.expectEqual(@as(u32, 12), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xBEEF), cpu.regs.bc());
    try std.testing.expectEqual(@as(u32, 16), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xDEFE), cpu.regs.sp);
    try std.testing.expectEqual(@as(u32, 12), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xBEE0), cpu.regs.af());
    try std.testing.expectEqual(@as(u32, 20), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xDF00), bus.read16(0xC210));

    try std.testing.expectEqual(@as(u32, 12), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xDEFF), cpu.regs.hl());
    try std.testing.expect(!cpu.regs.f.h and !cpu.regs.f.c and !cpu.regs.f.z and !cpu.regs.f.n);

    try std.testing.expectEqual(@as(u32, 16), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xDEFF), cpu.regs.sp);

    try std.testing.expectEqual(@as(u32, 16), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xDF01), cpu.regs.sp);
    try std.testing.expect(cpu.regs.f.h and cpu.regs.f.c and !cpu.regs.f.z and !cpu.regs.f.n);

    try std.testing.expectEqual(@as(u32, 8), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xDEFF), cpu.regs.sp);
}

test "CPU 8-bit ALU instructions handle carry/half-carry edge cases and INC/DEC (HL) cycles" {
    var bus = Bus.init(null);
    const prog = [_]u8{
        0xAF, // XOR A (4T) -> A=0, Z=1
        0xC6, 0x0F, // ADD A, 0x0F (8T)
        0x37, // SCF (4T) -> C=1
        0xCE, 0x00, // ADC A, 0x00 (8T) -> 0x0F + 0 + 1 = 0x10, H=1, C=0
        0x37, // SCF -> C=1
        0xDE, 0x01, // SBC A, 0x01 (8T) -> 0x10 - 1 - 1 = 0x0E, H=1, N=1, C=0
        0xE6, 0x0F, // AND 0x0F (8T) -> A=0x0E, H=1
        0xF6, 0xF0, // OR 0xF0 (8T) -> A=0xFE, H=0
        0xFE, 0xFE, // CP 0xFE (8T) -> Z=1, N=1, A still 0xFE
        0x34, // INC (HL) (12T)
        0x35, // DEC (HL) (12T)
    };
    for (prog, 0..) |b, i| bus.write(@intCast(0xC000 + i), b);
    bus.write(0xC200, 0x0F);

    var cpu = Cpu.initPostBootDmg();
    cpu.regs.pc = 0xC000;
    cpu.regs.setHl(0xC200);

    _ = cpu.step(&bus);
    try std.testing.expectEqual(@as(u8, 0x00), cpu.regs.a);
    try std.testing.expect(cpu.regs.f.z);

    _ = cpu.step(&bus);
    _ = cpu.step(&bus);
    _ = cpu.step(&bus);
    try std.testing.expectEqual(@as(u8, 0x10), cpu.regs.a);
    try std.testing.expect(cpu.regs.f.h and !cpu.regs.f.c);

    _ = cpu.step(&bus);
    _ = cpu.step(&bus);
    try std.testing.expectEqual(@as(u8, 0x0E), cpu.regs.a);
    try std.testing.expect(cpu.regs.f.h and cpu.regs.f.n and !cpu.regs.f.c);

    _ = cpu.step(&bus);
    try std.testing.expect(cpu.regs.f.h);
    _ = cpu.step(&bus);
    try std.testing.expectEqual(@as(u8, 0xFE), cpu.regs.a);
    try std.testing.expect(!cpu.regs.f.h);

    _ = cpu.step(&bus);
    try std.testing.expect(cpu.regs.f.z and cpu.regs.f.n);
    try std.testing.expectEqual(@as(u8, 0xFE), cpu.regs.a);

    cpu.regs.f.c = true;
    try std.testing.expectEqual(@as(u32, 12), cpu.step(&bus)); // INC (HL): 0x0F -> 0x10
    try std.testing.expectEqual(@as(u8, 0x10), bus.read(0xC200));
    try std.testing.expect(cpu.regs.f.h and cpu.regs.f.c and !cpu.regs.f.n);

    try std.testing.expectEqual(@as(u32, 12), cpu.step(&bus)); // DEC (HL): 0x10 -> 0x0F
    try std.testing.expectEqual(@as(u8, 0x0F), bus.read(0xC200));
    try std.testing.expect(cpu.regs.f.h and cpu.regs.f.c and cpu.regs.f.n);
}

test "CPU 16-bit ADD HL,rr and INC/DEC rr preserve flags and use 8 T-cycles" {
    var bus = Bus.init(null);
    const prog = [_]u8{
        0x03, // INC BC (8T)
        0x1B, // DEC DE (8T)
        0x09, // ADD HL, BC (8T)
        0x29, // ADD HL, HL (8T)
    };
    for (prog, 0..) |b, i| bus.write(@intCast(0xC000 + i), b);

    var cpu = Cpu.initPostBootDmg();
    cpu.regs.pc = 0xC000;
    cpu.regs.setBc(0x0FFF);
    cpu.regs.setDe(0x0000);
    cpu.regs.setHl(0x7001);
    cpu.regs.f = .{ .z = true, .n = true, .h = false, .c = false };

    try std.testing.expectEqual(@as(u32, 8), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0x1000), cpu.regs.bc());
    try std.testing.expect(cpu.regs.f.z and cpu.regs.f.n);

    try std.testing.expectEqual(@as(u32, 8), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xFFFF), cpu.regs.de());

    // 0x7001 + 0x1000 = 0x8001 (H=0, C=0, Z preserved=true)
    try std.testing.expectEqual(@as(u32, 8), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0x8001), cpu.regs.hl());
    try std.testing.expect(cpu.regs.f.z and !cpu.regs.f.n and !cpu.regs.f.h and !cpu.regs.f.c);

    // 0x8001 + 0x8001 = 0x0002 (C=1, H=0, Z still preserved=true!)
    try std.testing.expectEqual(@as(u32, 8), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0x0002), cpu.regs.hl());
    try std.testing.expect(cpu.regs.f.z and !cpu.regs.f.n and !cpu.regs.f.h and cpu.regs.f.c);
}

test "CPU control flow instructions verify taken vs untaken branch cycles and RETI" {
    var bus = Bus.init(null);
    // At 0xC000:
    // 0x20, 0x02       JR NZ, +2 (untaken when Z=1 -> 8T, lands at 0xC002)
    // 0x28, 0x02       JR Z, +2  (taken when Z=1 -> 12T, skips 2 bytes to 0xC006)
    // 0x00, 0x00       padding at 0xC004..0xC005
    // 0xC4, 0x50, 0xC0 CALL NZ, 0xC050 (untaken when Z=1 -> 12T)
    // 0xCC, 0x50, 0xC0 CALL Z, 0xC050  (taken when Z=1 -> 24T)
    // 0xE9             JP HL (4T) at 0xC00C
    const main_prog = [_]u8{
        0x20, 0x02,
        0x28, 0x02,
        0x00, 0x00,
        0xC4, 0x50,
        0xC0, 0xCC,
        0x50, 0xC0,
        0xE9,
    };
    for (main_prog, 0..) |b, i| bus.write(@intCast(0xC000 + i), b);

    // Subroutine at 0xC050:
    // 0xC0       RET NZ (untaken -> 8T)
    // 0xD9       RETI   (16T, sets IME=true, returns to 0xC00C)
    bus.write(0xC050, 0xC0);
    bus.write(0xC051, 0xD9);

    var cpu = Cpu.initPostBootDmg();
    cpu.regs.pc = 0xC000;
    cpu.regs.sp = 0xDF00;
    cpu.regs.setHl(0xC100);
    cpu.regs.f.z = true;

    try std.testing.expectEqual(@as(u32, 8), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xC002), cpu.regs.pc);

    try std.testing.expectEqual(@as(u32, 12), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xC006), cpu.regs.pc);

    try std.testing.expectEqual(@as(u32, 12), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xC009), cpu.regs.pc);

    try std.testing.expectEqual(@as(u32, 24), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xC050), cpu.regs.pc);

    try std.testing.expectEqual(@as(u32, 8), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xC051), cpu.regs.pc);

    try std.testing.expect(!cpu.ime);
    try std.testing.expectEqual(@as(u32, 16), cpu.step(&bus));
    try std.testing.expect(cpu.ime);
    try std.testing.expectEqual(@as(u16, 0xC00C), cpu.regs.pc);

    try std.testing.expectEqual(@as(u32, 4), cpu.step(&bus));
    try std.testing.expectEqual(@as(u16, 0xC100), cpu.regs.pc);
}

test "CPU accumulator rotates clear Z while CB shifts, SWAP, BIT (HL), and SET/RES match hardware" {
    var bus = Bus.init(null);
    const prog = [_]u8{
        0x07, // RLCA (4T): 0x00 -> 0x00, Z MUST be false!
        0xCB, 0x07, // RLC A (8T): 0x00 -> 0x00, Z MUST be true!
        0xCB, 0x30, // SWAP B (8T): 0xAB -> 0xBA
        0xCB, 0x29, // SRA C (8T): 0x81 -> 0xC0, C=1
        0xCB, 0x7E, // BIT 7, (HL) (12T)
        0xCB, 0xFE, // SET 7, (HL) (16T)
        0xCB, 0x7E, // BIT 7, (HL) (12T)
        0xCB, 0xBE, // RES 7, (HL) (16T)
    };
    for (prog, 0..) |b, i| bus.write(@intCast(0xC000 + i), b);
    bus.write(0xC200, 0x00);

    var cpu = Cpu.initPostBootDmg();
    cpu.regs.pc = 0xC000;
    cpu.regs.a = 0x00;
    cpu.regs.b = 0xAB;
    cpu.regs.c = 0x81;
    cpu.regs.setHl(0xC200);
    cpu.regs.f.z = true;

    try std.testing.expectEqual(@as(u32, 4), cpu.step(&bus));
    try std.testing.expect(!cpu.regs.f.z);

    try std.testing.expectEqual(@as(u32, 8), cpu.step(&bus));
    try std.testing.expect(cpu.regs.f.z);

    try std.testing.expectEqual(@as(u32, 8), cpu.step(&bus));
    try std.testing.expectEqual(@as(u8, 0xBA), cpu.regs.b);

    try std.testing.expectEqual(@as(u32, 8), cpu.step(&bus));
    try std.testing.expectEqual(@as(u8, 0xC0), cpu.regs.c);
    try std.testing.expect(cpu.regs.f.c);

    try std.testing.expectEqual(@as(u32, 12), cpu.step(&bus)); // BIT 7, (HL) -> bit 7 is 0 => Z=1, H=1
    try std.testing.expect(cpu.regs.f.z and cpu.regs.f.h);

    try std.testing.expectEqual(@as(u32, 16), cpu.step(&bus)); // SET 7, (HL)
    try std.testing.expectEqual(@as(u8, 0x80), bus.read(0xC200));

    try std.testing.expectEqual(@as(u32, 12), cpu.step(&bus)); // BIT 7, (HL) -> bit 7 is 1 => Z=0
    try std.testing.expect(!cpu.regs.f.z);

    try std.testing.expectEqual(@as(u32, 16), cpu.step(&bus)); // RES 7, (HL)
    try std.testing.expectEqual(@as(u8, 0x00), bus.read(0xC200));
}

test "CPU HALT wake-up, 20-cycle interrupt dispatch, and DMG HALT bug" {
    var bus = Bus.init(null);
    // At 0xC000: HALT (0x76), INC A (0x3C), NOP (0x00)
    bus.write(0xC000, 0x76);
    bus.write(0xC001, 0x3C);
    bus.write(0xC002, 0x00);

    var cpu = Cpu.initPostBootDmg();
    cpu.regs.pc = 0xC000;
    cpu.regs.sp = 0xDF00;
    cpu.regs.a = 0x10;
    cpu.ime = true;
    bus.interrupts.writeIe(0x04); // Timer enabled

    // Execute HALT (4T) -> halted = true
    try std.testing.expectEqual(@as(u32, 4), cpu.step(&bus));
    try std.testing.expect(cpu.halted);

    // Idle while halted (4T)
    try std.testing.expectEqual(@as(u32, 4), cpu.step(&bus));
    try std.testing.expect(cpu.halted);

    // Request Timer IRQ -> wakes HALT and dispatches to 0x0050 in 20 T-cycles
    bus.interrupts.request(.timer);
    try std.testing.expectEqual(@as(u32, 20), cpu.step(&bus));
    try std.testing.expect(!cpu.halted);
    try std.testing.expect(!cpu.ime);
    try std.testing.expectEqual(@as(u16, 0x0050), cpu.regs.pc);
    try std.testing.expectEqual(@as(u16, 0xC001), bus.read16(cpu.regs.sp));
    try std.testing.expect(!bus.interrupts.hasPending());

    // Now test DMG HALT bug: IME=false, pending interrupt present when HALT runs
    cpu.regs.pc = 0xC000;
    cpu.regs.a = 0x10;
    cpu.ime = false;
    bus.interrupts.request(.timer);

    // HALT triggers halt_bug without halting
    try std.testing.expectEqual(@as(u32, 4), cpu.step(&bus));
    try std.testing.expect(!cpu.halted);
    try std.testing.expect(cpu.halt_bug);

    // Next instruction at 0xC001 (INC A) is fetched TWICE because PC fails to increment on first fetch!
    _ = cpu.step(&bus);
    try std.testing.expectEqual(@as(u8, 0x11), cpu.regs.a);
    try std.testing.expectEqual(@as(u16, 0xC001), cpu.regs.pc);
    _ = cpu.step(&bus);
    try std.testing.expectEqual(@as(u8, 0x12), cpu.regs.a);
    try std.testing.expectEqual(@as(u16, 0xC002), cpu.regs.pc);
}
