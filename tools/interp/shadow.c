/* Terrain coverage for the depth-tested shadow pass, Steam Win64 20824155.
 * The GL entry points live in the game's dispatch table. No GL imports.
 * State and string literals are supplied by cave.s in the .goo section. */
typedef unsigned int U;
typedef unsigned char Byte;
typedef struct {
    U texture;
    int width, height, phase, size_location;
    U buffers[2];
    char sampler[8], size[9];
} Mask;
enum { IDLE, TERRAIN, SHADOWS };
enum { TEX = 0xde1, FBO = 0x8d40, COLOR0 = 0x8ce0, COLOR1 = 0x8ce1,
       UNIT0 = 0x84c0, UNIT1 = 0x84c1, NEAREST = 0x2600 };

#define GL(slot, result, ...) (*(result (**)(__VA_ARGS__))(base + (slot)))
#define active      GL(0x368648, void, U)
#define bind        GL(0x368550, void, U, U)
#define attach      GL(0x367af8, void, U, U, U, U, int)
#define getInteger  GL(0x367e78, void, U, int *)
#define location    GL(0x368a70, int, U, const char *)
#define uniform1i   GL(0x368af0, void, int, int)
#define uniform2f   GL(0x368b00, void, int, float, float)
#define drawBuffer  GL(0x367d68, void, U)
#define clearColor  GL(0x367bf8, void, float, float, float, float)

/* Both stock setters keep the renderer in RDI. The alpha setter brackets
 * terrain. Disabling the depth test ends the subsequent shadow draws. */
void shadow_pass(const Byte *renderer, int mode, const Byte *base, Mask *m) {
    if (mode < 0)
        GL(0x367d60, void, U)(0xb71);  /* glDisable(GL_DEPTH_TEST) */
    else
        uniform1i(*(const int *)(renderer + 0xec), mode);

    if (m->phase == TERRAIN) {
        drawBuffer(COLOR0);
        attach(FBO, COLOR1, TEX, 0, 0);  /* never sample an attached texture */
        if (mode == 0) {
            active(UNIT1);
            bind(TEX, m->texture);
            active(UNIT0);
            m->phase = SHADOWS;
            return;
        }
    }
    if (m->phase != IDLE) {
        uniform2f(m->size_location, 0, 0);
        active(UNIT1);
        bind(TEX, 0);
        active(UNIT0);
        m->phase = IDLE;
    }
    if (mode != 1 || !renderer[0x118]) return;

    int fbo, viewport[4];
    getInteger(0x8ca6, &fbo);  /* GL_DRAW_FRAMEBUFFER_BINDING */
    if (!fbo || (U)fbo != *(const U *)(renderer + 0xf8)) return;
    getInteger(0xba2, viewport);
    int w = viewport[2], h = viewport[3];
    if (viewport[0] || viewport[1] || w <= 0 || h <= 0) return;
    U program = *(const U *)(renderer + 0xe0);
    int sampler = location(program, m->sampler);
    m->size_location = location(program, m->size);
    if (sampler < 0 || m->size_location < 0) return;

    if (!m->texture || w != m->width || h != m->height) {
        if (!m->texture) GL(0x3685b0, void, int, U *)(1, &m->texture);
        if (!m->texture) return;
        active(UNIT1);
        bind(TEX, m->texture);
        GL(0x368458, void, U, U, int)(TEX, 0x2801, NEAREST);
        GL(0x368458, void, U, U, int)(TEX, 0x2800, NEAREST);
        GL(0x368440, void, U, int, int, int, int, int, U, U, const void *)
            (TEX, 0, 0x8229, w, h, 0, 0x1903, 0x1401, 0);  /* R8 */
        int actual_w = 0, actual_h = 0;
        GL(0x367f18, void, U, int, U, int *)(TEX, 0, 0x1000, &actual_w);
        GL(0x367f18, void, U, int, U, int *)(TEX, 0, 0x1001, &actual_h);
        bind(TEX, 0);
        active(UNIT0);
        if (actual_w != w || actual_h != h) return;
        m->width = w;
        m->height = h;
    }
    attach(FBO, COLOR1, TEX, m->texture, 0);
    if (GL(0x367ad0, U, U)(FBO) != 0x8cd5) {
        attach(FBO, COLOR1, TEX, 0, 0);
        return;
    }
    /* Clear only coverage. Preserve the scene color, depth and clear color. */
    float old[4];
    GL(0x367e70, void, U, float *)(0xc22, old);
    drawBuffer(COLOR1);
    clearColor(0, 0, 0, 0);
    GL(0x367be8, void, U)(0x4000);
    clearColor(old[0], old[1], old[2], old[3]);
    GL(0x368a18, void, int, const U *)(2, m->buffers);
    uniform1i(sampler, 1);
    uniform2f(m->size_location, (float)w, (float)h);
    m->phase = TERRAIN;
}
