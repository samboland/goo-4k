"""Usage: python test_boot.py normal.exe debug.exe EconomicDivide (Unicorn 2)."""
from pathlib import Path
from struct import unpack
import sys
from unicorn import Uc, UC_ARCH_X86, UC_MODE_64
from unicorn.x86_const import (UC_X86_REG_RIP, UC_X86_REG_RDI, UC_X86_REG_R8,
                               UC_X86_REG_RAX, UC_X86_REG_R14)


def check(normal, debug, level):
    # Stock Win64 build 20824155: .text RVA minus raw offset is 0xc00.
    sites = [(0x8908d, 7), (0x58b15, 7), (0x58bb1, 7), (0x393f2, 8)]
    allowed = {i for rva, n in sites for i in range(rva-0xc00, rva-0xc00+n)}
    for rva in (0x2b7c38, 0x2b7c68):
        start = rva - 0xe00
        assert normal[start:start+10] == b'config.ini'
        assert debug[start:start+10] == b'goo4kd.ini'
        allowed.update(range(start, start+10))
    assert normal[0x8908d-0xc00:0x89094-0xc00] == bytes.fromhex('4889b788000000')
    assert all(a == b or i in allowed for i, (a, b) in enumerate(zip(normal[:3653120], debug)))

    # Run only the patches, once at the preferred address and once relocated.
    for base in (0x140000000, 0x7ff600000000):
        cpu = Uc(UC_ARCH_X86, UC_MODE_64)
        cpu.mem_map(base, 0x3b0000)
        cpu.mem_map(0x200000, 0x1000)
        cpu.mem_write(base + 0x398000, debug[3653120:])
        cpu.reg_write(UC_X86_REG_RDI, 0x200000)
        cpu.reg_write(UC_X86_REG_R8, 1234)
        for rva, n in sites:
            cpu.mem_write(base + rva, debug[rva-0xc00:rva-0xc00+n])
            cpu.emu_start(base + rva, base + rva + n, count=16)
            assert cpu.reg_read(UC_X86_REG_RIP) == base + rva + n
        ptr, = unpack('<Q', cpu.mem_read(0x200088, 8))
        assert cpu.mem_read(ptr, len(level)) == level
        assert cpu.reg_read(UC_X86_REG_R8) == cpu.reg_read(UC_X86_REG_RAX) == 0
        assert cpu.reg_read(UC_X86_REG_R14) == 1


if __name__ == '__main__':
    check(Path(sys.argv[1]).read_bytes(), Path(sys.argv[2]).read_bytes(), sys.argv[3].encode('ascii') + b'\0')
    print('Debug startup patches and relocation passed.')
