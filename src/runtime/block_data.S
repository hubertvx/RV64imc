/* Embed the Transformer block (scripts/export_block.py), 8-byte aligned. */
    .section .rodata
    .balign 8
    .globl block_blob
block_blob:
    .incbin "block.bin"
