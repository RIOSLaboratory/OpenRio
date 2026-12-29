ENTRY(_start)

MEMORY
{
  RAM (rwx) : ORIGIN = 0x80000000, LENGTH = 128M
}

SECTIONS
{
  .text.init 0x80000000 :
  {
    . = ALIGN(4);
    KEEP(*(.text.init))
  } > RAM

  .tohost 0x80001000 :
  {
    KEEP(*(.tohost))
  } > RAM

  .fromhost 0x80001040 :
  {
    KEEP(*(.fromhost))
  } > RAM

  .text 0x80010000 :
  {
    . = ALIGN(4);
    *(.text)
    *(.text.*)
    *(.snippy.code.rx)
    *(.snippy.code*)
  } > RAM

  .rodata 0x80030000 :
  {
    . = ALIGN(4);
    PROVIDE( __global_pointer$ = . + 0x800 );
    *(.rodata)
    *(.rodata.*)
    *(.srodata)
    *(.srodata.*)
    *(.gnu.linkonce.r.*)
    *(.snippy.rodata*)
  } > RAM

  .data 0x80040000 :
  {
    . = ALIGN(4);
    *(.data)
    *(.data.*)
    *(.sdata)
    *(.sdata.*)
    *(.gnu.linkonce.d.*)
    *(.snippy.data*)
  } > RAM

  .bss 0x80050000 :
  {
    . = ALIGN(4);
    *(.bss)
    *(.bss.*)
    *(.sbss)
    *(.sbss.*)
    *(.gnu.linkonce.b.*)
    *(.snippy.bss*)
    *(.snippy.stack*)
    *(COMMON)
  } > RAM

  /DISCARD/ :
  {
    *(.eh_frame)
  }
}
