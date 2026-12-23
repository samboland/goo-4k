"""Exercise the embedded terrain shader offscreen. Requires moderngl."""
from pathlib import Path
from struct import pack, unpack_from
import sys
import moderngl as gl


def check(image):
    # Resolve the same RIP-relative shader pointer as the renderer.
    site = 0xbcd88
    assert image[site-0xc00:site-0xc00+3] == b'\x48\x8d\x15'
    rva = site + 7 + unpack_from('<i', image, site-0xc00+3)[0]
    assert 0x398000 <= rva < 0x3a8000
    shader = image[3653120 + rva - 0x398000:].split(b'\0')[0].decode()
    ctx = gl.create_standalone_context()
    program = ctx.program(fragment_shader='#version 120\n' + shader, vertex_shader="""#version 120
        attribute vec2 pos;
        varying vec4 color;
        varying vec2 texCoord;
        uniform vec4 tint;
        void main() {
            texCoord = (pos + 1.0) * 0.5;
            color = tint;
            gl_Position = vec4(pos, 0.0, 1.0);
        }""")
    quad = ctx.simple_vertex_array(program, ctx.buffer(pack('6f', -1, -1, 3, -1, -1, 3)), 'pos')
    size = (256, 2)
    scene = ctx.texture(size, 4)
    mask = ctx.texture(size, 1)
    mask.filter = gl.NEAREST, gl.NEAREST
    terrain = ctx.framebuffer([scene, mask])
    shadows = ctx.framebuffer([scene])
    ramp = bytes(range(256))
    pixels = b''.join(bytes((255, 255, 255, a)) for a in ramp + ramp[::-1])
    ctx.texture(size, 4, pixels).use(0)
    ctx.enable(gl.BLEND)
    ctx.blend_func = gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA
    program['terrain'] = 1
    program['maskSize'] = size
    program['alpha'] = program['useTexture'] = True
    program['tint'] = (1, 1, 1, 1)
    terrain.use()
    terrain.clear()
    quad.render(vertices=3)
    assert mask.read() == ramp + ramp[::-1]

    # A solid black shadow on white should darken each pixel by its coverage.
    shadows.use()
    shadows.clear(1, 1, 1, 1)
    mask.use(1)
    program['alpha'] = program['useTexture'] = False
    program['tint'] = (0, 0, 0, 1)
    quad.render(vertices=3)
    assert shadows.read(components=1) == ramp[::-1] + ramp
    program['maskSize'] = (0, 0)
    quad.render(vertices=3)
    assert shadows.read(components=1) == bytes(512)
    assert ctx.error == 'GL_NO_ERROR'


if __name__ == '__main__':
    check(Path(sys.argv[1]).read_bytes())
    print('Terrain coverage, shadow opacity and ordinary draws passed.')
