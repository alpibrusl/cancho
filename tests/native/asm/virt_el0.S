// virt_el0.S -- the boot page of tests/probes/bare_el0.cho for QEMU's `virt` machine: what virt.S does before `main`, and a vector
// table, since the probe goes down to a program at EL0 and must be entered again when the program leaves (docs/cpu.md section 7).
// In the subset compiler/native/a64asm.cho assembles; the link gives __stack_top, __bss_start and __bss_end, the program gives
// main and cancho_el0_left. QEMU starts a kernel that is not Linux's at EL1 with the MMU off, so EL0 may run any address.
.section .text.boot, "ax"
.global _start
_start:
    ldr     x0, =__stack_top
    mov     sp, x0
    mov     x0, #(3 << 20)            // CPACR_EL1.FPEN: floating point is not trapped, at EL1 or at EL0
    msr     cpacr_el1, x0
    isb
    ldr     x0, =__bss_start
    ldr     x1, =__bss_end
1:  cmp     x0, x1
    b.hs    2f
    str     xzr, [x0], #8
    b       1b
2:  adr     x0, vectors
    msr     vbar_el1, x0
    isb
    mov     x0, #0
    mov     x1, #0
    bl      main
park:
    wfe
    b       park

// An exception that is not a program's: the machine stops here.
.macro stay
    .balign 0x80
1:  b       1b
.endm

// An exception from EL0: what cancho_el0_left asks of its caller. The program's x0 and x1 pushed on the kernel's stack (16 bytes),
// why in x0 (0 a synchronous exception, 1 an interrupt, 2 a fast interrupt, 3 a system error), and the branch.
.macro leave why
    .balign 0x80
    sub     sp, sp, #16
    str     x0, [sp]
    str     x1, [sp, #8]
    mov     x0, #\why
    b       cancho_el0_left
.endm

    .balign 0x800
vectors:
    stay                              // from EL1 on sp_el0: four entries
    stay
    stay
    stay
    stay                              // from EL1 on its own stack
    stay
    stay
    stay
    leave 0                           // from EL0, AArch64: 0x400, 0x480, 0x500, 0x580
    leave 1
    leave 2
    leave 3
    stay                              // from EL0, AArch32
    stay
    stay
    stay
    .balign 0x80
