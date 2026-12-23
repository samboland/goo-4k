"""Usage: python test_supersample.py supersampled.exe (Unicorn 2)."""
from pathlib import Path
from struct import pack, unpack
import sys
from unicorn import Uc, UC_ARCH_X86, UC_MODE_64
from unicorn.x86_const import (UC_X86_REG_RAX, UC_X86_REG_RBX, UC_X86_REG_RCX,
                               UC_X86_REG_RDX, UC_X86_REG_RIP)


def check(image):
    # Map only the width detour and the added section, at a relocated base.
    base, renderer, site = 0x7ff600000000, 0x200000, 0xc138b
    cpu = Uc(UC_ARCH_X86, UC_MODE_64)
    cpu.mem_map(base, 0x3b0000)
    cpu.mem_map(renderer, 0x1000)
    cpu.mem_write(base + 0x398000, image[3653120:])
    cpu.mem_write(base + site, image[site-0xc00:site-0xc00+6])
    cpu.reg_write(UC_X86_REG_RBX, renderer)
    # Repeat the same size, then resize. The hook must use the fresh dimensions.
    for w, h in ((3840, 2160), (3840, 2160), (1280, 720), (1024, 768)):
        cpu.mem_write(renderer + 0x120, pack('<I', h))
        before = cpu.mem_read(renderer, 0x140)
        cpu.reg_write(UC_X86_REG_RCX, w)
        cpu.reg_write(UC_X86_REG_RDX, h)
        cpu.reg_write(UC_X86_REG_RAX, 900*w//h)
        cpu.emu_start(base + site, base + site + 6, count=12)
        assert cpu.reg_read(UC_X86_REG_RIP) == base + site + 6
        assert cpu.reg_read(UC_X86_REG_RAX) == 900*w//h
        assert (cpu.reg_read(UC_X86_REG_RCX), cpu.reg_read(UC_X86_REG_RDX)) == (2*w, 2*h)
        after = cpu.mem_read(renderer, 0x140)
        assert unpack('<II', after[0x11c:0x124]) == (2*w, 2*h)
        assert before[:0x11c] == after[:0x11c] and before[0x124:] == after[0x124:]


if __name__ == '__main__':
    check(Path(sys.argv[1]).read_bytes())
    print('Supersampled framebuffer dimensions and resize passed.')
