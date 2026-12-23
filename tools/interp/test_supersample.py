"""Usage: python test_supersample.py supersampled.exe (Unicorn 2)."""
from pathlib import Path
from struct import pack, unpack, unpack_from
import sys
from xml.etree import ElementTree
from unicorn import Uc, UC_ARCH_X86, UC_MODE_64
from unicorn.x86_const import (UC_X86_REG_R8, UC_X86_REG_R9, UC_X86_REG_RBX,
                               UC_X86_REG_RDI, UC_X86_REG_RIP, UC_X86_REG_RSP)


def check(image):
    length, = unpack_from('<I', image, 0x36f2dc)
    manifest = ElementTree.fromstring(image[0x378bc8:0x378bc8+length])
    assert manifest.findtext('.//{*}dpiAware') == 'true'
    assert manifest.find('.//{*}requestedExecutionLevel').attrib == {'level': 'asInvoker', 'uiAccess': 'false'}

    # Both stores must remain stock. The mouse mapper uses the same fields.
    def code(rva):
        return image[rva-0xc00:rva-0xc00+6]
    assert code(0xc1360) == bytes.fromhex('899120010000')
    assert code(0xc138b) == bytes.fromhex('898b1c010000')
    assert code(0xbe12c) == bytes.fromhex('ff1506a42a00')  # final window viewport

    # Only map the detours and the added section. Stub each GL function with ret.
    base, renderer, sp = 0x7ff600000000, 0x200000, 0x200f00
    cpu = Uc(UC_ARCH_X86, UC_MODE_64)
    cpu.mem_map(base, 0x3b0000)
    cpu.mem_map(renderer, 0x1000)
    cpu.mem_write(base + 0x398000, image[3653120:])
    cpu.reg_write(UC_X86_REG_RBX, renderer)
    cpu.reg_write(UC_X86_REG_RDI, renderer)
    cpu.reg_write(UC_X86_REG_RSP, sp)
    for site, slot in ((0xc14be, 0x368440), (0xc1515, 0x367b48),
                       (0xbd1d9, 0x368538), (0xbe58a, 0x368538)):
        cpu.mem_write(base + site, code(site))
        target = base + site + 16
        cpu.mem_write(base + slot, pack('<Q', target))
        cpu.mem_write(target, b'\xc3')
        color = site == 0xc14be
        for w, h in ((3840, 2160), (2560, 1440), (1024, 768), (3840, 2160)):
            cpu.mem_write(renderer + 0x11c, pack('<II', w, h))
            cpu.reg_write(UC_X86_REG_R8, 0x1908 if color else w)
            cpu.reg_write(UC_X86_REG_R9, w if color else h)
            cpu.mem_write(sp + 0x20, pack('<II', h, 123))
            cpu.emu_start(base + site, base + site + 6, count=12)
            assert cpu.reg_read(UC_X86_REG_R8) == (0x1908 if color else 2*w)
            assert cpu.reg_read(UC_X86_REG_R9) == (2*w if color else 2*h)
            assert unpack('<II', cpu.mem_read(sp + 0x20, 8)) == (2*h if color else h, 123)
            assert cpu.reg_read(UC_X86_REG_RIP) == base + site + 6
            assert cpu.reg_read(UC_X86_REG_RSP) == sp
            assert unpack('<II', cpu.mem_read(renderer + 0x11c, 8)) == (w, h)


if __name__ == '__main__':
    check(Path(sys.argv[1]).read_bytes())
    print('Native mouse bounds and supersampled GL calls passed.')
