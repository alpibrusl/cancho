// virt_cores.S -- the boot page of tests/probes/bare_cores.cho for QEMU's `virt` machine with four processors (docs/cores.md). Core 0 does
// what virt.S does, then powers cores 1 to 3 on with PSCI's CPU_ON (QEMU's virt answers `hvc` itself), each at this page's start, and calls
// main. Cores 1 to 3 come in here too: each enables floating point, takes the top of its own 64 KB above __cancho_core_stacks and goes to
// cancho_core_wait with its number, which the compiler wrote; it waits there, its caches off, until core 0 starts it.
.section .text.boot, "ax"
.global _start
_start:
    mov     x0, #(3 << 20)            // CPACR_EL1.FPEN: floating point is not trapped
    msr     cpacr_el1, x0
    isb
    adr     x0, vectors
    msr     vbar_el1, x0
    isb
    mrs     x0, mpidr_el1
    and     x0, x0, #3
    cbnz    x0, other
    ldr     x0, =__stack_top
    mov     sp, x0
    ldr     x0, =__bss_start
    ldr     x1, =__bss_end
1:  cmp     x0, x1
    b.hs    2f
    str     xzr, [x0], #8
    b       1b
2:  mov     x19, #1
3:  ldr     x0, =0xc4000003           // CPU_ON: the core, where it starts, and what it is given (nothing)
    mov     x1, x19
    adr     x2, _start
    mov     x3, #0
    hvc     #0
    add     x19, x19, #1
    cmp     x19, #4
    b.lo    3b
    mov     x0, #0
    mov     x1, #0
    bl      main
park:
    wfe
    b       park
other:
    ldr     x1, =__cancho_core_stacks
    lsl     x2, x0, #16
    add     x1, x1, x2
    mov     sp, x1
    bl      cancho_core_wait
    b       park

// Any exception: the core stops here.
.macro stay
    .balign 0x80
1:  b       1b
.endm
    .balign 0x800
vectors:
    .rept 16
    stay
    .endr
    .balign 0x80
