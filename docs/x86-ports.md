# x86-64's I/O ports: `port_in8` and `port_out8`

> **Status: built** (edition 18; this design was written before the code, in the same change). The asker is
> [cancho-os](https://github.com/alpibrusl/cancho-os), whose PC port (its `docs/x86.md` 3.2) reads the laptop's keyboard. That
> keyboard is an i8042 (read on the owner's HP Spectre, 2026-12-09), and an i8042 is reached only through two I/O ports, `0x60` and
> `0x64`: not through memory, so `Mmio` ([`mmio.md`](mmio.md)) cannot reach it. Target 4, `x86_64-none-elf`, is
> [`x86-bare.md`](x86-bare.md).

---

## 1. What was in the way

- x86-64 has a second address space beside memory: 65,536 one-byte **I/O ports**, read by `in` and written by `out`. The i8042,
  the legacy serial ports (`0x3f8`), the real-time clock (`0x70`) and QEMU's debug exit live there.
- cancho reaches memory-mapped devices through `Mmio` and the processor's own registers through `Cpu` ([`cpu.md`](cpu.md)).
  Nothing reaches a port. [`x86-bare.md`](x86-bare.md) section 7 lists port I/O as a later piece.

## 2. The decisions

1. **A port is reached through `Cpu`, named by a literal, as a system register is.** `port_in8(cpu, "port 0x60")` performs
   `cpu("port 0x60")`; the row holds a function to the ports it names, in both directions, by the check `cpu.md` section 4 already
   makes, and `cancho authority` lists each port. *Why not a capability of its own*, a `Ports("0x60..0x61")` narrowed as `Mmio` is
   (cancho-os `docs/x86.md` section 4 asked for one): a new capability is a new field of `Split`, and every program that takes
   `World` apart names every field, so every such program would change. The row already gives each function exactly its ports,
   and a port is one instruction's operand, as a register's name is. What a separate type would add, that two drivers cannot share
   a port, is not one the first users need (one keyboard driver, one serial line).
2. **The literal is the port, spelled one way**: `"port 0x"` and the number in lowercase hexadecimal with no leading zeros, from
   `0x0` to `0xffff`. Any other spelling (`"port 0x060"`, `"port 96"`, `"0x60"`) is refused (`capability-misused`), so the same port
   is always the same label and two rows can be compared as text.
3. **Both take `&!Cpu`.** Reading a port is not a quiet read: reading `0x60` takes the byte out of the i8042's buffer.
4. **Eight bits only, for now.** Every device the first users name is 8 bits wide. `port_in16`/`32` and `port_out16`/`32` are added
   when a device needs them, as `mmio_read8`/`32`/`64` came by need.
5. **On target 4 alone.** Elsewhere the call traps, as `cpu_id` does: an `in` on Linux is a fault, and AArch64 has no ports.
6. **Edition 18.** The two names are new builtins, which a file of an older edition may already declare; before edition 18 they are
   absent.

## 3. The builtins

```
edition 18;

fn status[&c](cpu: &!c Cpu) -> [cpu("port 0x64")] int {
    return port_in8(cpu, "port 0x64");
}

fn command[&c](cpu: &!c Cpu, v: int) -> [cpu("port 0x64")] int {
    return port_out8(cpu, "port 0x64", v);
}
```

| | signature | does |
|---|---|---|
| `port_in8(cpu, "port N")` | `(&!Cpu, literal) -> int` | `in al, dx` with `dx` = N; the byte, 0 to 255 |
| `port_out8(cpu, "port N", v)` | `(&!Cpu, literal, int) -> int` (0) | `out dx, al` with `dx` = N, `al` = v; a trap if v is not 0 to 255 |

- **In the module**: `call i8 asm sideeffect "inb %dx, %al", "={ax},{dx}"(i16 N)` and
  `call void asm sideeffect "outb %al, %dx", "{ax},{dx}"(i8 v, i16 N)`, the port a constant. clang assembles them; the native
  backend's x86-64 generator knows these two strings, as it knows `cpuid`'s, and writes `ec` and `ee` after loading `dx` and `al`.
- **A value out of range is a trap**, not cut to a byte silently, as for `mmio_write8` ([`mmio.md`](mmio.md) section 4).

## 4. Tests that can fail

- `tests/commands/x86_bare.sh`, test `a_port_is_one_in_or_one_out`, builds `tests/probes/x86_ports.cho` (a read of `0x64`, a write
  of `0x80`) on both backends: in the module one `inb` and one `outb`, the write after its check that the value is a byte; in each
  object an `in al, dx` and an `out dx, al`; `cpu("port 0x64")` and `cpu("port 0x80")` in `cancho authority`; and no port
  instruction in the module for `aarch64-none-elf`.
- `tests/reject/port_spelled_one_way.cho` (`"port 0x064"` is refused) and `tests/reject/port_is_edition_eighteen.cho`.

## 5. What this does not do

- **It runs nothing here.** cancho-os runs the keyboard in QEMU `q35` and on the Spectre.
- **16- and 32-bit ports** (decision 4), and the `ins`/`outs` string forms.
- **Nothing proves a value is a sane one**: `port_out8(cpu, "port 0x64", 0xfe)` resets the machine on a PC, and the row says that
  the function may write `0x64`, nothing more ([`cpu.md`](cpu.md) section 8).
