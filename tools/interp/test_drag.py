"""Run the built draw hook with fake game objects. Requires Python unicorn 2."""
from pathlib import Path
from struct import pack, unpack, unpack_from
import sys
from unicorn import Uc, UC_ARCH_X86, UC_MODE_64
from unicorn.x86_const import UC_X86_REG_RIP, UC_X86_REG_RSP


def check(image, expected, *, slot=0, state=3, scale=1, held=True, parent=0,
          physics=True, level=True, enabled=True, previous=10, elapsed=50):
    # Build 20824155. Only map the added .goo section and stubs for dependencies.
    base = 0x140398000
    blob = image[3653120:]
    draw, = unpack_from('<Q', image, 0x2b5f40 - 0xe00)
    renderer = 0x1400933c0
    assert base <= draw < base + len(blob)
    cpu = Uc(UC_ARCH_X86, UC_MODE_64)
    cpu.mem_map(0x140000000, 0x3b0000)
    cpu.mem_map(0x100000, 0x200000)
    cpu.mem_write(base, blob)

    def put(addr, fmt, *values):
        cpu.mem_write(addr, pack('<' + fmt, *values))

    buf, world, wog, model, scene = 0x110000, 0x120000, 0x130000, 0x140000, 0x150000
    ball, other, ode = 0x160000, 0x170000, 0x180000
    put(base, 'QQQI', buf, 0, 5000, 1)
    put(base + 48, 'Q', world)
    put(base + 112, 'I', 2)
    put(base + blob.index(b'GOO4KFLAGS') + 12, 'I', enabled)
    put(world + 0x8010, 'I', 2)
    put(world + 0x10, 'QQ', other, ball)
    put(wog + 0x10, 'Q', model)
    put(wog + 0x50, 'f', scale)
    put(scene + 0x1a8 + slot * 8, 'Q', ball if held else 0)
    put(ode + 0x108, 'ff', -6, 8)
    for i, body in enumerate((other, ball)):
        put(buf + 32 * i, 'Qfff', body, previous if i else 10, 20, 0)
        put(body + 0x28, 'fff', 14, 16, 1)
        put(body + 0x38, 'Q', parent)
        put(body + 0x58, 'Q', ode if physics else 0)
        put(body + 0x1a0, 'I', state)

    for addr, result in ((0x14008c9c0, wog), (0x140057a30, scene if level else 0)):
        cpu.mem_write(addr, b'\x48\xb8' + pack('<Q', result) + b'\xc3')
    put(0x1402ae238, 'Q', 0x101000)
    cpu.mem_write(0x101000, b'\x48\xc7\x01' + pack('<i', elapsed) + b'\xc3')
    cpu.mem_write(renderer, b'\xc3')
    cpu.reg_write(UC_X86_REG_RSP, 0x2ff008)
    put(0x2ff008, 'Q', 0x100000)

    def position(body):
        return unpack('<fff', cpu.mem_read(body + 0x28, 12))

    cpu.emu_start(draw, renderer, count=5000)
    assert cpu.reg_read(UC_X86_REG_RIP) == renderer
    assert position(ball) == expected, (position(ball), expected)
    t = min(elapsed / 100, 1) if enabled else 1
    assert position(other) == (10 + 4*t, 20 - 4*t, t)
    cpu.emu_start(renderer, 0x100000, count=5000)
    assert cpu.reg_read(UC_X86_REG_RIP) == 0x100000
    assert position(ball) == position(other) == (14, 16, 1)
    assert cpu.mem_read(ode + 0x108, 8) == pack('<ff', -6, 8)


if __name__ == '__main__':
    image = Path(sys.argv[1]).read_bytes()
    for player in range(4):
        check(image, (11, 20, .5), slot=player)
    check(image, (14, 16, 0), elapsed=0)
    check(image, (8, 24, 1), elapsed=150)
    check(image, (12.5, 18, .5), scale=.5)
    for case in (dict(held=False), dict(state=5), dict(state=10), dict(scale=0),
                 dict(parent=1), dict(physics=False), dict(level=False)):
        check(image, (12, 18, .5), **case)
    check(image, (14, 16, 1), previous=300)
    check(image, (14, 16, 1), enabled=False)
    print('Drag prediction, fallback and restoration passed.')
