	.text
	.globl cancho_trap
	.p2align 2
cancho_trap:
	.inst 0xa9bf7bfd
	.inst 0x910003fd
	.inst 0xd10083ff
	.inst 0x910003ee
	adrp x9, trapped
	add x9, x9, :lo12:trapped
	.inst 0xf90001c9
	.inst 0x910003ee
	.inst 0xf94001c0
	bl printf
	.inst 0x910043ee
	.inst 0xb90001c0
	.inst 0xd2800060
	bl exit
	.inst 0x00000000
	.globl show
	.p2align 2
show:
	.inst 0xa9bf7bfd
	.inst 0x910003fd
	.inst 0xd10083ff
	.inst 0xaa0003e1
	.inst 0x910003ee
	adrp x9, fmt
	add x9, x9, :lo12:fmt
	.inst 0xf90001c9
	.inst 0x910003ee
	.inst 0xf94001c0
	bl printf
	.inst 0x910063ee
	.inst 0xb90001c0
	.inst 0x910003bf
	.inst 0xa8c17bfd
	.inst 0xd65f03c0
	.globl window
	.p2align 2
window:
	.inst 0xa9bf7bfd
	.inst 0x910003fd
	.inst 0xd10443ff
	.inst 0xa90053f3
	.inst 0xa9015bf5
	.inst 0xf90013f7
	.inst 0xaa0003f3
	.inst 0xaa0103f4
	.inst 0xaa0203f5
	.inst 0xd2800016
	.inst 0xd2800017
	.inst 0xeb1502df
	.inst 0x540003aa
	.inst 0xaa1603e0
	bl show
	.inst 0x91000ac9
	.inst 0xeb14013f
	.inst 0x54000063
	bl cancho_trap
	.inst 0x00000000
	.inst 0x8b160e69
	.inst 0xaa0903e8
	.inst 0xf9400108
	.inst 0xb10006c7
	.inst 0x8b070e69
	.inst 0xaa0903e7
	.inst 0xf94000e7
	.inst 0xb1000ac6
	.inst 0x54000067
	bl cancho_trap
	.inst 0x00000000
	.inst 0x8b060e69
	.inst 0xaa0903e6
	.inst 0xf94000c6
	.inst 0x8b0802e8
	.inst 0x8b070108
	.inst 0x8b060108
	.inst 0x910006c7
	.inst 0xaa0703f6
	.inst 0xaa0803f7
	.inst 0x17ffffe3
	.inst 0xaa1703e0
	.inst 0xa94053f3
	.inst 0xa9415bf5
	.inst 0xf94013f7
	.inst 0x910003bf
	.inst 0xa8c17bfd
	.inst 0xd65f03c0
	.globl pairs
	.p2align 2
pairs:
	.inst 0xa9bf7bfd
	.inst 0x910003fd
	.inst 0xd103c3ff
	.inst 0xd2800008
	.inst 0xd2800007
	.inst 0xeb00011f
	.inst 0x540004aa
	adrp x13, tab
	add x13, x13, :lo12:tab
	.inst 0x910143ee
	.inst 0xf94001af
	.inst 0xf90001cf
	.inst 0xf94005af
	.inst 0xf90005cf
	.inst 0xf9402be6
	.inst 0xf9402fe5
	.inst 0x91000509
	.inst 0xeb05013f
	.inst 0x54000063
	bl cancho_trap
	.inst 0x00000000
	.inst 0x8b080cc9
	.inst 0xaa0903e6
	.inst 0xf94000c6
	adrp x13, tab
	add x13, x13, :lo12:tab
	.inst 0x910223ee
	.inst 0xf94001af
	.inst 0xf90001cf
	.inst 0xf94005af
	.inst 0xf90005cf
	.inst 0xf94047e5
	.inst 0xb1000504
	.inst 0x8b040ca9
	.inst 0xaa0903e5
	.inst 0xf94000a5
	.inst 0x8b0600e7
	.inst 0x8b0500e7
	.inst 0xb1000908
	.inst 0x54000067
	bl cancho_trap
	.inst 0x00000000
	.inst 0x17ffffdb
	.inst 0xaa0703e0
	.inst 0x910003bf
	.inst 0xa8c17bfd
	.inst 0xd65f03c0
	.globl stored
	.p2align 2
stored:
	.inst 0xa9bf7bfd
	.inst 0x910003fd
	.inst 0xd10183ff
	.inst 0xd2800029
	.inst 0xeb01013f
	.inst 0x54000063
	bl cancho_trap
	.inst 0x00000000
	.inst 0x91002008
	.inst 0xf9400108
	.inst 0xf9000048
	.inst 0xd2800049
	.inst 0xeb01013f
	.inst 0x54000063
	bl cancho_trap
	.inst 0x00000000
	.inst 0x91004007
	.inst 0xf94000e7
	.inst 0x8b070100
	.inst 0x910003bf
	.inst 0xa8c17bfd
	.inst 0xd65f03c0
	.globl main
	.p2align 2
main:
	.inst 0xa9bf7bfd
	.inst 0x910003fd
	.inst 0xd10143ff
	.inst 0x910063e9
	.inst 0xf9000be9
	adrp x14, tab
	add x14, x14, :lo12:tab
	adrp x9, data
	add x9, x9, :lo12:data
	.inst 0xf90001c9
	adrp x9, tab
	add x9, x9, :lo12:tab
	.inst 0x91002128
	.inst 0xd28000c9
	.inst 0xf9000109
	.inst 0xd28000c1
	.inst 0xd2800082
	.inst 0x910003ee
	adrp x9, data
	add x9, x9, :lo12:data
	.inst 0xf90001c9
	.inst 0x910003ee
	.inst 0xf94001c0
	bl window
	bl show
	.inst 0xd28000c0
	bl pairs
	bl show
	.inst 0xd28000c1
	.inst 0x910003ee
	adrp x9, data
	add x9, x9, :lo12:data
	.inst 0xf90001c9
	.inst 0x910003ee
	.inst 0xf94001c0
	.inst 0x910043ee
	.inst 0xf94001c2
	bl stored
	bl show
	.inst 0xd28000c1
	.inst 0xd28000a2
	.inst 0x910003ee
	adrp x9, data
	add x9, x9, :lo12:data
	.inst 0xf90001c9
	.inst 0x910003ee
	.inst 0xf94001c0
	bl window
	bl show
	.inst 0xd2800000
	.inst 0x910003bf
	.inst 0xa8c17bfd
	.inst 0xd65f03c0
