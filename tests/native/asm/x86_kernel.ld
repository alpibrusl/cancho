/* x86_kernel.ld -- the link of tests/probes/x86_kernel.cho for x86-64 with no system (docs/x86-bare.md section 6): the kernel at 16 MB, as cancho-os's
   board/x86 places it, its entry `main`, and the heap the runtime of that target takes its regions and blocks from, after the image. */
ENTRY(main)
SECTIONS
{
    . = 0x1000000;
    .text : { *(.text .text.*) }
    .rodata : { *(.rodata .rodata.*) }
    .data : { *(.data .data.*) }
    .bss : { *(.bss .bss.* COMMON) }
    __cancho_heap_start = ALIGN(4096);
    __cancho_heap_end = 0x4000000;
}
