# Render interpolation for World of Goo (Steam Win64 build 20824155).
# Simulation stays stock at 50 Hz. Around each draw, body/camera/cursor positions and
# the game clock are blended by the fraction of the tick elapsed, then restored.
# Lives in a new RWX section; BASE is its VA.
.intel_syntax noprefix
.set SCENE_TICK, 0x14009af30    # Scene::tick(scene, float time, float dt, bool)
.set WOG_TICK,   0x14008f3f0    # Wog::tick (Wog::vftable+0x30)
.set REND_DRAW,  0x1400933c0    # WogRenderer::draw(renderer, graphics) (vftable+8)
.set REND_FX,    0x140094480    # WogRenderer effects pass (vftable+0x10): particles read the clock, keep it tick-exact
.set WOG_GET,    0x14008c9c0    # Wog* ()
.set ENV_GET,    0x1400972a0    # Boy::Environment* ()
.set MODEL_CAM,  0x140057870    # Camera* (Model)   current level scene camera
.set DEV_POS,    0x14009c800    # pos* (device): x +8, y +0xc
.set OP_NEW,     0x140271874    # operator new(size)
.set FX_FACTORY, 0x140017690    # EffectsFactory* ()
.set FX_CREATE,  0x1400175d0    # Effect* (factory, string* outId, string* name, float depth)
.set VEC2_VT,    0x1402aea48    # BoyLib::Vector2::vftable
.set MODEL_LEVEL, 0x140057a30   # Level* (Model)
.set SCENE_ADD,  0x140098870    # Scene::addObject(scene, object)
.set IAT_QPC,    0x1402ae238    # kernel32 QueryPerformanceCounter
.set IAT_QPF,    0x1402ae240    # kernel32 QueryPerformanceFrequency
.set ANIM_EVAL,  0x140029e10    # ImageAnimation evaluate(anim, float t, float t0, graphics); prologue relocated
.set ANIM_BACK,  0x140029e1b
.set PDRAW,      0x14006d8c0    # Particle draw (vtable +0x58) for Particle and SuckEffectParticle
.set PDRAW_SH,   0x14007ed40    # ShatterParticle draw (vtable +0x58)
.set PFX_DRAW,   0x140003762    # return address of the evaluator call in the particle effect draw
.set IMG_UPLOAD, 0x1400c6520    # SDL2Image upload (lazy glTexImage2D) -> GL id
.set GLYPH_BACK, 0x1400b10a5
.set UPLOAD_BACK, 0x1400c652a   # IMG_UPLOAD after its first two home-slot stores
.set GLYPH_MAGIC, 0x4b344f47    # 'GO4K' in the unused padding at SDL2Image+0x5c
.set GL_GENMIP,  0x140367b20    # GL function table (GetProcAddress at startup): glGenerateMipmap
.set GL_BINDTEX, 0x140368550    # glBindTexture
.set GL_TEXPARI, 0x140368458    # glTexParameteri
.set C_MALLOC,   0x140285550    # CRT malloc (the glyph rasteriser's)
.set C_FREE,     0x140284494    # CRT free
.set MEASURE,    0x1400a1780    # int Font::measure(font, text*): rasterises every glyph of text (text: +8 data, +0x10 len)
.set FONTCTOR_BACK, 0x1400a117a # Font::Font after its two home-slot stores
.set RASTER,     0x1400b0960    # glyph rasteriser (FreeType + outline + glow -> SDL2Image); called from the layout
.set FONTDTOR_BACK, 0x1400a13ba # Font::~Font after its two home-slot stores
.set MARGIN_BACK, 0x1400b067f   # face setup, after the margin stores (FUN_1400b0110)
.set BEARING_BACK, 0x1400b0ae9  # glyph rasteriser, after bitmap_left -> float (FUN_1400b0960)
.set BASE, 0x140398000
.set ENTRY_SHIFT, 17            # 4096 bodies * 32 bytes per world slot
.set ANIM_MAX, 1024             # tracked keyframe animation objects (32 bytes each)
.text
.globl _start
_start:
g_buf:       .quad 0
g_qpc_tick:  .quad 0
g_qpc_freq:  .quad 0
g_nworlds:   .long 0
g_indraw:    .long 0
g_alpha:     .float 0
g_fifty:     .float 50.0
g_one:       .float 1.0
             .long 0
g_worlds:    .fill 8,8,0
g_wcount:    .fill 8,4,0
g_rot_max:   .float 3.0
g_cam:       .quad 0
g_cam_prev:  .float 0,0
g_cam_save:  .float 0,0
g_cur_ptr:   .fill 4,8,0
g_cur_save:  .fill 8,4,0
g_sfx2x:     .asciz "@2x.png"
g_stamp:     .asciz "GOO4K:BUILD_STAMP"
g_dbgmark:   .asciz "GOO4KDEBUG"
             .byte 0
g_debug:     .long 0            # shim writes 1 on F5: spawn an unlock burst at the camera
g_burstname: .asciz "unlockburst"
             .space 4
g_statmark:  .asciz "GOO4KSTATS"
             .byte 0
g_st_marked: .long 0            # glyph images marked
g_st_upl:    .long 0            # marked images reaching upload_hook with no texture yet
g_st_mip:    .long 0            # mipmaps generated
g_st_nogen:  .long 0            # glGenerateMipmap pointer was null
g_st_allupl: .long 0            # every texture upload through upload_hook (glyph or not)
g_st_animhold: .long 0          # anim_hook rate-guard holds
g_st_animrate: .float 0         # |rate| of the last held animation
g_st_upl_ticks: .quad 0         # QPC ticks spent in soften + upload + mipmaps (glyphs)
g_st_hold_hist: .fill 8,4,0     # anim holds by |rate|: <0.2 <0.3 <0.5 <1 <2 <5 <20 >=20
g_hold_thr:  .float 0.2, 0.3, 0.5, 1.0, 2.0, 5.0, 20.0
g_st_t0:     .quad 0
g_st_t1:     .quad 0
g_st_tin:    .quad 0
g_st_negholds: .long 0          # anim holds because the rate was negative
g_st_soft_ticks: .quad 0        # QPC ticks spent in glyph_soften alone
g_st_mip_ticks: .quad 0         # QPC ticks spent in glGenerateMipmap alone
g_st_raster_ticks: .quad 0      # QPC ticks spent in the glyph rasteriser
g_st_raster_n: .long 0          # rasteriser calls
g_st_raster_max: .long 0        # largest glyph bitmap dimension seen
g_st_upl_last: .long 0          # texture size of the last glyph uploaded
g_wpt:       .fill 16,4,0       # pointSize of each queued Font (0 = free slot)
g_rt0:       .quad 0
g_rt1:       .quad 0
g_softmark:  .asciz "GOO4KSOFT"
             .byte 0, 0
g_soften:    .long 1            # glyph_soften radius in texels (outer alpha edge only), 0 = off (shim writes from ini font_soften)
g_warmmark:  .asciz "GOO4KWARM"
             .byte 0, 0
g_warm:      .long 1            # rasterise + upload the printable ASCII set of the tooltip fonts during the first frames (ini font_warm)
g_warm_frame: .long 0
g_warm_maxpt: .float 700.0     # fonts above this pointSize are not warmed (1040 pt: 16 MB per glyph)
g_warm_bigpt: .float 400.0     # above this, only letters, digits and basic punctuation (4-5 MB per glyph)
g_warm_allowed: .byte 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1,1,0,0,0,0,0,1,0,0,0,0,1,1,1,0,1,1,1,1,1,1,1,1,1,1,1,0,0,0,0,1,0,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,0,0,0,0,0,0,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,0,0,0,0,0
g_warm_every: .long 3          # warm one glyph every N frames
g_wfont:     .fill 16,8,0       # Font objects to warm (pushed by the constructor, cleared by the destructor or when done)
g_wchar:     .fill 16,4,0       # next character to rasterise per entry
g_newglyph:  .fill 64,8,0       # glyph images created since the last drain (glyph_hook pushes, warm_step uploads)
g_newglyph_n: .long 0
g_padmark:   .asciz "GOO4KPAD"
             .byte 0, 0, 0
g_glyph_pad: .long 8            # extra transparent texels around every glyph bitmap (shim writes from ini font_pad)
g_flagmark:  .asciz "GOO4KFLAGS"
             .byte 0
g_flags:     .long 0xffffffff   # 1 bodies, 2 clock, 4 keyframe anims, 8 camera, 16 cursor, 32 particles, 64 font mipmaps, 128 art mipmaps (shim writes from ini)
g_tick:      .long 0
g_noclock:   .long 0
g_anim_n:    .long 0
g_anim_max:  .float 0.5        # hold on |rate| above this per tick: loop wraps and restarts are jumps near 1.0;
                               # measured real motion (including reverse playback, the intro hands) sits below 0.2
g_zero:      .float 0
g_body_max:  .float 200.0      # skip body lerp when it moved more than this in one tick (slot reuse)
.p2align 4
g_anim:      .space 32768        # ANIM_MAX x {anim ptr, last t, prev t, tick_last, tick_prev, tick_seen, continuous}
.p2align 4

# ---------------------------------------------------------------- Scene::tick hook
.globl tramp
tramp:                              # rcx=scene xmm1=time xmm2=dt r9=flag
    push  rcx
    push  r9
    sub   rsp, 0x38
    movss dword ptr [rsp+0x20], xmm1
    movss dword ptr [rsp+0x24], xmm2
    mov   rcx, [rcx+0xe0]
    test  rcx, rcx
    jz    1f
    call  snapshot_world
1:  movss xmm1, dword ptr [rsp+0x20]
    movss xmm2, dword ptr [rsp+0x24]
    add   rsp, 0x38
    pop   r9
    pop   rcx
    jmp   _start+(SCENE_TICK-BASE)

# rcx = world. Record it for this tick (once) and copy body positions to prev.
snapshot_world:
    push  rbx
    push  rsi
    push  rdi
    push  r12
    sub   rsp, 0x28
    mov   rbx, rcx
    mov   ecx, dword ptr [rip+g_nworlds]
    xor   edx, edx
    lea   rax, [rip+g_worlds]
2:  cmp   edx, ecx
    jae   3f
    cmp   rbx, [rax+rdx*8]
    je    snap_done
    inc   edx
    jmp   2b
3:  cmp   ecx, 8
    jae   snap_done
    mov   [rax+rcx*8], rbx
    mov   r12d, ecx                     # slot
    inc   dword ptr [rip+g_nworlds]
    mov   rsi, [rip+g_buf]
    test  rsi, rsi
    jnz   4f
    mov   ecx, 0x100000
    call  _start+(OP_NEW-BASE)
    mov   [rip+g_buf], rax
    mov   rsi, rax
    test  rax, rax
    jz    snap_done
4:  mov   eax, r12d
    shl   rax, ENTRY_SHIFT
    add   rsi, rax                      # entries for this slot
    mov   edi, [rbx+0x8010]
    test  edi, edi
    js    snap_done
    cmp   edi, 4096
    jbe   5f
    mov   edi, 4096
5:  lea   rax, [rip+g_wcount]
    mov   edx, [rax+r12*4]              # old count for this slot
    mov   [rax+r12*4], edi              # new count
    cmp   edx, edi
    jbe   6f
    sub   edx, edi                      # entries [new, old): invalidate
    mov   rax, rdi
    shl   rax, 5
    add   rax, rsi
7:  mov   qword ptr [rax], 0
    add   rax, 0x20
    dec   edx
    jnz   7b
6:  xor   r12d, r12d
snap_loop:
    cmp   r12d, edi
    jae   snap_done
    mov   rax, [rbx+0x10+r12*8]
    mov   [rsi], rax
    test  rax, rax
    jz    snap_next
    mov   ecx, [rax+0x28]
    mov   [rsi+8], ecx
    mov   ecx, [rax+0x2c]
    mov   [rsi+0xc], ecx
    mov   ecx, [rax+0x30]
    mov   [rsi+0x10], ecx
snap_next:
    add   rsi, 0x20
    inc   r12d
    jmp   snap_loop
snap_done:
    add   rsp, 0x28
    pop   r12
    pop   rdi
    pop   rsi
    pop   rbx
    ret

# ---------------------------------------------------------------- Wog::tick hook
.globl tick_hook
tick_hook:                          # rcx = Wog
    push  rbx
    sub   rsp, 0x20
    mov   rbx, rcx
    mov   dword ptr [rip+g_nworlds], 0
    inc   dword ptr [rip+g_tick]
    lea   rcx, [rip+g_qpc_tick]
    call  qword ptr [rip+_start+(IAT_QPC-BASE)]
    mov   qword ptr [rip+g_cam], 0
    mov   rcx, [rbx+0x10]
    test  rcx, rcx
    jz    1f
    call  _start+(MODEL_CAM-BASE)
    test  rax, rax
    jz    1f
    mov   [rip+g_cam], rax
    mov   ecx, [rax+0x18]
    mov   dword ptr [rip+g_cam_prev], ecx
    mov   ecx, [rax+0x1c]
    mov   dword ptr [rip+g_cam_prev+4], ecx
1:  cmp   dword ptr [rip+g_debug], 1
    jne   5f
    call  debug_burst
5:  mov   rcx, rbx
    add   rsp, 0x20
    pop   rbx
    jmp   _start+(WOG_TICK-BASE)

# rbx = Wog. Spawn the "unlockburst" particle effect at the current camera position.
debug_burst:
    push  rsi
    push  rdi
    sub   rsp, 0x88                     # locals: name string +0x20, out string +0x40, vec +0x60
    mov   dword ptr [rip+g_debug], 2    # status: no camera
    mov   rax, [rip+g_cam]
    test  rax, rax
    jz    9f
    mov   esi, [rax+0x18]               # camera x, y
    mov   edi, [rax+0x1c]
    lea   rax, [rip+g_burstname]
    mov   rcx, [rax]
    mov   [rsp+0x20], rcx
    mov   rcx, [rax+8]
    mov   [rsp+0x28], rcx
    mov   qword ptr [rsp+0x30], 11
    mov   qword ptr [rsp+0x38], 15
    mov   byte ptr [rsp+0x40], 0
    mov   qword ptr [rsp+0x50], 0
    mov   qword ptr [rsp+0x58], 15
    call  _start+(FX_FACTORY-BASE)
    mov   rcx, rax
    lea   rdx, [rsp+0x40]
    lea   r8, [rsp+0x20]
    movss xmm3, dword ptr [rip+g_one]
    mov   dword ptr [rip+g_debug], 3    # status: create failed
    call  _start+(FX_CREATE-BASE)
    test  rax, rax
    jz    9f
    mov   dword ptr [rip+g_debug], 4    # status: spawned
    mov   rcx, VEC2_VT
    mov   [rsp+0x60], rcx
    mov   [rsp+0x68], esi
    mov   [rsp+0x6c], edi
    mov   dword ptr [rax+0x100], 0x1e
    mov   [rsp+0x70], rax               # effect
    mov   rcx, rax
    lea   rdx, [rsp+0x60]
    mov   rax, [rax]
    call  qword ptr [rax+0x20]          # setPosition(vec)
    mov   rcx, [rbx+0x10]               # Model
    test  rcx, rcx
    jz    9f
    call  _start+(MODEL_LEVEL-BASE)
    test  rax, rax
    jz    9f
    mov   rcx, [rax+0x178]              # level main scene
    test  rcx, rcx
    jz    9f
    mov   rdx, [rsp+0x70]
    call  _start+(SCENE_ADD-BASE)       # what EffectLauncher::tick does
    mov   dword ptr [rip+g_debug], 5    # status: added to scene
9:  add   rsp, 0x88
    pop   rdi
    pop   rsi
    ret

# ---------------------------------------------------------------- Wog::time replacement
.globl time_hook
time_hook:                          # rcx = Wog -> xmm0 seconds
    push  rbx
    sub   rsp, 0x20
    mov   rbx, rcx
    xor   r9d, r9d                      # r9d = 1 when the caller is an animation site that may see the advanced clock
    mov   rax, [rsp+0x28]               # return address of the original call
    mov   r8, 0x14001f45b               # scene object draw: animation apply
    cmp   rax, r8
    je    2f
    mov   r8, 0x14001f499
    cmp   rax, r8
    je    2f
    mov   r8, 0x14002b1b0               # image drawable keyframe time
    cmp   rax, r8
    jne   3f
2:  mov   r9d, 1
3:
    call  _start+(ENV_GET-BASE)
    mov   rcx, rax
    mov   rax, [rax]
    call  qword ptr [rax+0x58]          # ups
    cvtsi2ss xmm1, eax
    movss xmm0, dword ptr [rbx+0x54]
    test  r9d, r9d
    jz    1f
    cmp   dword ptr [rip+g_indraw], 0
    je    1f
    test  dword ptr [rip+g_flags], 2
    jz    1f
    addss xmm0, dword ptr [rip+g_alpha]
1:  divss xmm0, xmm1
    mulss xmm0, dword ptr [rbx+0x50]
    addss xmm0, dword ptr [rbx+0x24]
    add   rsp, 0x20
    pop   rbx
    ret

# ---------------------------------------------------------------- WogRenderer::draw hook
.globl draw_hook
draw_hook:                          # rcx=renderer rdx=graphics
    push  rbx
    push  rsi
    push  rdi
    push  r12
    push  r13
    push  r14
    push  r15
    sub   rsp, 0x30
    mov   r14, rcx
    mov   r15, rdx
    call  warm_step
    # ---- alpha = clamp((now - tick) * 50 / freq, 0, 1)
    lea   rcx, [rsp+0x20]
    call  qword ptr [rip+_start+(IAT_QPC-BASE)]
    mov   rax, [rip+g_qpc_freq]
    test  rax, rax
    jnz   1f
    lea   rcx, [rip+g_qpc_freq]
    call  qword ptr [rip+_start+(IAT_QPF-BASE)]
1:  mov   rax, [rsp+0x20]
    sub   rax, [rip+g_qpc_tick]
    cvtsi2ss xmm0, rax
    mulss xmm0, dword ptr [rip+g_fifty]
    cvtsi2ss xmm1, qword ptr [rip+g_qpc_freq]
    divss xmm0, xmm1
    xorps xmm1, xmm1
    maxss xmm0, xmm1
    minss xmm0, dword ptr [rip+g_one]
    movss dword ptr [rip+g_alpha], xmm0
    mov   dword ptr [rip+g_indraw], 1
    # ---- bodies: predict free drags, interpolate everything else
    xor   r12d, r12d
    test  dword ptr [rip+g_flags], 1
    jz    wdone
    # Keep the level in r10 for the call-free body loop. Time scale is in ticks.
    call  _start+(WOG_GET-BASE)
    xor   r10d, r10d
    mov   rcx, [rax+0x10]
    test  rcx, rcx
    jz    wloop
    movss xmm0, dword ptr [rax+0x50]
    xorps xmm1, xmm1
    ucomiss xmm0, xmm1
    jbe   wloop                         # paused
    mulss xmm0, dword ptr [rip+g_alpha]
    movss dword ptr [rsp+0x28], xmm0
    call  _start+(MODEL_LEVEL-BASE)
    mov   r10, rax
wloop:
    cmp   r12d, dword ptr [rip+g_nworlds]
    jae   wdone
    lea   rax, [rip+g_worlds]
    mov   rbx, [rax+r12*8]
    mov   rsi, [rip+g_buf]
    test  rsi, rsi
    jz    wdone
    mov   rax, r12
    shl   rax, ENTRY_SHIFT
    add   rsi, rax
    mov   edi, [rbx+0x8010]
    test  edi, edi
    js    wnext
    lea   rax, [rip+g_wcount]
    cmp   edi, [rax+r12*4]
    jbe   2f
    mov   edi, [rax+r12*4]              # bodies added after the snapshot are not interpolated
2:  cmp   edi, 4096
    jbe   2f
    mov   edi, 4096
2:  xor   r13d, r13d
bloop:
    cmp   r13d, edi
    jae   wnext
    mov   rax, [rbx+0x10+r13*8]
    test  rax, rax
    jz    bskip
    cmp   rax, [rsi]
    jne   bskip
    mov   ecx, [rax+0x28]
    mov   [rsi+0x14], ecx
    mov   ecx, [rax+0x2c]
    mov   [rsi+0x18], ecx
    mov   ecx, [rax+0x30]
    mov   [rsi+0x1c], ecx
    movss xmm0, dword ptr [rax+0x28]    # reject teleports (slot reused by a new body)
    subss xmm0, dword ptr [rsi+8]
    andps xmm0, xmmword ptr [rip+g_absmask]
    ucomiss xmm0, dword ptr [rip+g_body_max]
    ja    bnext
    movss xmm0, dword ptr [rax+0x2c]
    subss xmm0, dword ptr [rsi+0xc]
    andps xmm0, xmmword ptr [rip+g_absmask]
    ucomiss xmm0, dword ptr [rip+g_body_max]
    ja    bnext
    movss xmm1, dword ptr [rip+g_alpha]
    test  r10, r10
    jz    body_lerp
    cmp   rax, [r10+0x1a8]              # Level's four player slots
    je    body_held
    cmp   rax, [r10+0x1b0]
    je    body_held
    cmp   rax, [r10+0x1b8]
    je    body_held
    cmp   rax, [r10+0x1c0]
    jne   body_lerp
body_held:
    cmp   dword ptr [rax+0x1a0], 3      # dragging, not detaching
    jne   body_lerp
    cmp   qword ptr [rax+0x38], 0       # velocity is in world space
    jne   body_lerp
    mov   rcx, [rax+0x58]
    test  rcx, rcx
    jz    body_lerp
    # Read ODE velocity directly. The game's getter also writes a cached copy.
    movq  xmm0, qword ptr [rcx+0x108]
    movss xmm2, dword ptr [rsp+0x28]
    shufps xmm2, xmm2, 0
    mulps xmm0, xmm2
    movq  xmm2, qword ptr [rax+0x28]
    addps xmm0, xmm2
    movq  qword ptr [rax+0x28], xmm0
    jmp   body_rotation
body_lerp:
    movss xmm0, dword ptr [rax+0x28]
    subss xmm0, dword ptr [rsi+8]
    mulss xmm0, xmm1
    addss xmm0, dword ptr [rsi+8]
    movss dword ptr [rax+0x28], xmm0
    movss xmm0, dword ptr [rax+0x2c]
    subss xmm0, dword ptr [rsi+0xc]
    mulss xmm0, xmm1
    addss xmm0, dword ptr [rsi+0xc]
    movss dword ptr [rax+0x2c], xmm0
body_rotation:
    movss xmm0, dword ptr [rax+0x30]
    subss xmm0, dword ptr [rsi+0x10]
    movaps xmm2, xmm0
    andps xmm2, xmmword ptr [rip+g_absmask]
    ucomiss xmm2, dword ptr [rip+g_rot_max]
    ja    8f                            # angle wrapped: keep the current rotation
    mulss xmm0, xmm1
    addss xmm0, dword ptr [rsi+0x10]
    movss dword ptr [rax+0x30], xmm0
8:  mov   byte ptr [rax+0x18], 1
    jmp   bnext
bskip:
    mov   qword ptr [rsi], 0
bnext:
    add   rsi, 0x20
    inc   r13d
    jmp   bloop
wnext:
    inc   r12d
    jmp   wloop
wdone:
    # ---- camera
    test  dword ptr [rip+g_flags], 8
    jz    cdone
    mov   rax, [rip+g_cam]
    test  rax, rax
    jz    cdone
    call  _start+(WOG_GET-BASE)
    mov   rcx, [rax+0x10]
    test  rcx, rcx
    jz    cinval
    call  _start+(MODEL_CAM-BASE)
    cmp   rax, [rip+g_cam]
    jne   cinval
    mov   ecx, [rax+0x18]
    mov   dword ptr [rip+g_cam_save], ecx
    mov   ecx, [rax+0x1c]
    mov   dword ptr [rip+g_cam_save+4], ecx
    movss xmm1, dword ptr [rip+g_alpha]
    movss xmm0, dword ptr [rax+0x18]
    subss xmm0, dword ptr [rip+g_cam_prev]
    mulss xmm0, xmm1
    addss xmm0, dword ptr [rip+g_cam_prev]
    movss dword ptr [rax+0x18], xmm0
    movss xmm0, dword ptr [rax+0x1c]
    subss xmm0, dword ptr [rip+g_cam_prev+4]
    mulss xmm0, xmm1
    addss xmm0, dword ptr [rip+g_cam_prev+4]
    movss dword ptr [rax+0x1c], xmm0
    mov   byte ptr [rax+8], 1
    jmp   cdone
cinval:
    mov   qword ptr [rip+g_cam], 0
cdone:
    # ---- cursors: head sample <- live device position
    call  _start+(WOG_GET-BASE)
    mov   rdi, [rax+0x10]               # Model
    xor   r12d, r12d
curs:
    lea   rax, [rip+g_cur_ptr]
    mov   qword ptr [rax+r12*8], 0
    test  dword ptr [rip+g_flags], 16
    jz    curs_next
    test  rdi, rdi
    jz    curs_next
    mov   rsi, [rdi+0x2e0+r12*8]
    test  rsi, rsi
    jz    curs_next
    call  _start+(ENV_GET-BASE)
    mov   rcx, rax
    mov   edx, r12d
    mov   rax, [rax]
    call  qword ptr [rax+0x88]          # device i
    test  rax, rax
    jz    curs_next
    mov   rbx, rax
    mov   rcx, rax
    mov   rdx, [rax]
    call  qword ptr [rdx+0x10]          # active?
    test  al, al
    jz    curs_next
    mov   rcx, rbx
    call  _start+(DEV_POS-BASE)
    lea   rcx, [rip+g_cur_ptr]
    mov   [rcx+r12*8], rsi
    lea   rcx, [rip+g_cur_save]
    mov   edx, [rsi+0x28]
    mov   [rcx+r12*8], edx
    mov   edx, [rsi+0x2c]
    mov   [rcx+r12*8+4], edx
    mov   edx, [rax+8]
    mov   [rsi+0x28], edx
    mov   edx, [rax+0xc]
    mov   [rsi+0x2c], edx
curs_next:
    inc   r12d
    cmp   r12d, 4
    jb    curs
    # ---- original draw
    mov   rcx, r14
    mov   rdx, r15
    call  _start+(REND_DRAW-BASE)
    mov   dword ptr [rip+g_indraw], 0
    # ---- restore cursors
    xor   r12d, r12d
rcurs:
    lea   rax, [rip+g_cur_ptr]
    mov   rsi, [rax+r12*8]
    test  rsi, rsi
    jz    rcurs_next
    lea   rcx, [rip+g_cur_save]
    mov   edx, [rcx+r12*8]
    mov   [rsi+0x28], edx
    mov   edx, [rcx+r12*8+4]
    mov   [rsi+0x2c], edx
rcurs_next:
    inc   r12d
    cmp   r12d, 4
    jb    rcurs
    # ---- restore camera
    test  dword ptr [rip+g_flags], 8
    jz    rcdone
    mov   rax, [rip+g_cam]
    test  rax, rax
    jz    rcdone
    mov   ecx, dword ptr [rip+g_cam_save]
    mov   [rax+0x18], ecx
    mov   ecx, dword ptr [rip+g_cam_save+4]
    mov   [rax+0x1c], ecx
    mov   byte ptr [rax+8], 1
rcdone:
    # ---- restore bodies
    xor   r12d, r12d
    test  dword ptr [rip+g_flags], 1
    jz    rwdone
rwloop:
    cmp   r12d, dword ptr [rip+g_nworlds]
    jae   rwdone
    lea   rax, [rip+g_worlds]
    mov   rbx, [rax+r12*8]
    mov   rsi, [rip+g_buf]
    test  rsi, rsi
    jz    rwdone
    mov   rax, r12
    shl   rax, ENTRY_SHIFT
    add   rsi, rax
    mov   edi, [rbx+0x8010]
    test  edi, edi
    js    rwnext
    lea   rax, [rip+g_wcount]
    cmp   edi, [rax+r12*4]
    jbe   3f
    mov   edi, [rax+r12*4]
3:  cmp   edi, 4096
    jbe   3f
    mov   edi, 4096
3:  xor   r13d, r13d
rbloop:
    cmp   r13d, edi
    jae   rwnext
    mov   rax, [rsi]
    test  rax, rax
    jz    rbnext
    cmp   rax, [rbx+0x10+r13*8]
    jne   rbnext
    mov   ecx, [rsi+0x14]
    mov   [rax+0x28], ecx
    mov   ecx, [rsi+0x18]
    mov   [rax+0x2c], ecx
    mov   ecx, [rsi+0x1c]
    mov   [rax+0x30], ecx
    mov   byte ptr [rax+0x18], 1
rbnext:
    add   rsi, 0x20
    inc   r13d
    jmp   rbloop
rwnext:
    inc   r12d
    jmp   rwloop
rwdone:
    add   rsp, 0x30
    pop   r15
    pop   r14
    pop   r13
    pop   r12
    pop   rdi
    pop   rsi
    pop   rbx
    ret

# ---------------------------------------------------------------- keyframe evaluator detour
# Entered from the jmp at ANIM_EVAL. rcx=anim, xmm1=t (per-tick progress). While drawing,
# extrapolate t by the frame fraction times the rate observed between the last two ticks.
.globl anim_hook
anim_hook:
    cmp   dword ptr [rip+g_indraw], 0
    je    anim_out
    test  dword ptr [rip+g_flags], 4
    jz    anim_out
    lea   rax, [rip+_start+(PFX_DRAW-BASE)]   # particle effect draw: per-particle anims churn, no interpolation
    cmp   [rsp], rax
    je    anim_out
    lea   r10, [rip+g_anim]
    mov   r11d, dword ptr [rip+g_anim_n]
    xor   eax, eax
1:  cmp   eax, r11d
    jae   anim_new
    cmp   rcx, [r10]
    je    anim_found
    add   r10, 32
    inc   eax
    jmp   1b
anim_new:
    cmp   r11d, ANIM_MAX
    jae   anim_evict
    inc   dword ptr [rip+g_anim_n]
    jmp   anim_fill
anim_evict:                             # table full: reuse a slot not drawn for more than two ticks
    lea   r10, [rip+g_anim]
    xor   r11d, r11d
5:  cmp   r11d, ANIM_MAX
    jae   anim_out
    mov   eax, dword ptr [rip+g_tick]
    sub   eax, [r10+24]
    cmp   eax, 2
    ja    anim_fill
    add   r10, 32
    inc   r11d
    jmp   5b
anim_fill:
    mov   [r10], rcx
    movss dword ptr [r10+8], xmm1
    movss dword ptr [r10+12], xmm1
    mov   eax, dword ptr [rip+g_tick]
    mov   [r10+16], eax
    mov   [r10+20], eax
    mov   [r10+24], eax
    mov   dword ptr [r10+28], 0
    jmp   anim_out
anim_found:
    mov   eax, dword ptr [rip+g_tick]
    mov   r11d, eax
    sub   r11d, [r10+24]                # ticks since last drawn
    mov   [r10+24], eax
    cmp   r11d, 2
    jbe   4f
    movss dword ptr [r10+8], xmm1       # stale entry (object went away): restart history
    movss dword ptr [r10+12], xmm1
    mov   [r10+16], eax
    mov   [r10+20], eax
    mov   dword ptr [r10+28], 0
    jmp   anim_out
4:  cmp   dword ptr [r10+28], 0
    jne   anim_out                      # clock-driven: changes every frame, already smooth
    ucomiss xmm1, dword ptr [r10+8]
    jp    2f
    je    3f
2:  mov   eax, dword ptr [rip+g_tick]
    cmp   eax, [r10+16]
    jne   9f
    mov   dword ptr [r10+28], 1         # changed twice within one tick
    jmp   anim_out
9:  mov   eax, [r10+8]                  # value changed: shift history
    mov   [r10+12], eax
    mov   eax, [r10+16]
    mov   [r10+20], eax
    movss dword ptr [r10+8], xmm1
    mov   eax, dword ptr [rip+g_tick]
    mov   [r10+16], eax
3:  mov   eax, dword ptr [rip+g_tick]
    cmp   eax, [r10+16]
    jne   anim_out                      # did not change in the latest tick: hold
    mov   eax, [r10+16]
    sub   eax, [r10+20]
    jle   anim_out
    cvtsi2ss xmm5, eax
    movss xmm4, dword ptr [r10+8]
    subss xmm4, dword ptr [r10+12]
    divss xmm4, xmm5                    # rate per tick
    movaps xmm5, xmm4
    andps xmm5, xmmword ptr [rip+g_absmask]
    ucomiss xmm5, dword ptr [rip+g_anim_max]
    ja    anim_hold_chk                 # loop wrap, restart or implausible jump: hold
    movss xmm5, dword ptr [rip+g_one]   # interpolate: t = last - (1 - alpha) * rate
    subss xmm5, dword ptr [rip+g_alpha]
    mulss xmm4, xmm5
    subss xmm1, xmm4
    xorps xmm4, xmm4
    maxss xmm1, xmm4                    # never below zero
    jmp   anim_out
anim_hold_chk:
    ucomiss xmm4, dword ptr [rip+g_zero]
    jae   anim_hold
    inc   dword ptr [rip+g_st_negholds]
anim_hold:
    inc   dword ptr [rip+g_st_animhold]
    movss dword ptr [rip+g_st_animrate], xmm5
    lea   r10, [rip+g_hold_thr]
    xor   eax, eax
6:  cmp   eax, 7
    jae   7f
    ucomiss xmm5, dword ptr [r10+rax*4]
    jb    7f
    inc   eax
    jmp   6b
7:  lea   r10, [rip+g_st_hold_hist]
    inc   dword ptr [r10+rax*4]
    jmp   anim_out
anim_out:
    push  rbx                           # relocated prologue of ANIM_EVAL
    push  rbp
    push  rdi
    sub   rsp, 0x90
    jmp   _start+(ANIM_BACK-BASE)
.p2align 4
g_absmask:   .long 0x7fffffff, 0x7fffffff, 0x7fffffff, 0x7fffffff

# ---------------------------------------------------------------- effects pass wrapper
.globl fx_hook
fx_hook:                            # rcx=renderer rdx=graphics r8=camera
    push  rbx
    sub   rsp, 0x20
    mov   dword ptr [rip+g_noclock], 1
    call  _start+(REND_FX-BASE)
    mov   dword ptr [rip+g_noclock], 0
    add   rsp, 0x20
    pop   rbx
    ret

# ---------------------------------------------------------------- particle draw wrappers
# rcx=particle rdx=graphics r8=camera xmm3=scale. Particles move by velocity (+0x58/+0x5c, px per
# tick) once per tick; while drawing, push the draw position (+0xb8/+0xbc) forward by velocity
# times the frame fraction, call the stock draw, restore. Feature bit 32.
.globl pdraw_hook
pdraw_hook:
    lea   rax, [rip+_start+(PDRAW-BASE)]
    jmp   pdraw_common
.globl pdraw_sh_hook
pdraw_sh_hook:
    lea   rax, [rip+_start+(PDRAW_SH-BASE)]
pdraw_common:
    push  rbx
    sub   rsp, 0x40                     # +0x20 flag, +0x24 saved x, +0x28 saved y, +0x30 original draw
    mov   rbx, rcx
    mov   [rsp+0x30], rax               # original draw
    mov   dword ptr [rsp+0x20], 0       # 1 = adjusted
    cmp   dword ptr [rip+g_indraw], 0
    je    1f
    test  dword ptr [rip+g_flags], 32
    jz    1f
    mov   eax, [rbx+0xb8]
    mov   [rsp+0x24], eax               # saved draw x
    mov   eax, [rbx+0xbc]
    mov   [rsp+0x28], eax               # saved draw y
    movss xmm0, dword ptr [rip+g_alpha]
    movss xmm1, dword ptr [rbx+0x58]
    mulss xmm1, xmm0
    addss xmm1, dword ptr [rbx+0xb8]
    movss dword ptr [rbx+0xb8], xmm1
    movss xmm1, dword ptr [rbx+0x5c]
    mulss xmm1, xmm0
    addss xmm1, dword ptr [rbx+0xbc]
    movss dword ptr [rbx+0xbc], xmm1
    mov   dword ptr [rsp+0x20], 1
1:  call  qword ptr [rsp+0x30]
    cmp   dword ptr [rsp+0x20], 0
    je    2f
    mov   eax, [rsp+0x24]
    mov   [rbx+0xb8], eax
    mov   eax, [rsp+0x28]
    mov   [rbx+0xbc], eax
2:  add   rsp, 0x40
    pop   rbx
    ret

# --- glyph_hook: detour at 0x1400b109d, right after the glyph rasteriser's createImage call
# (Font glyph -> SDL2Image, FUN_1400b0960). Relocated: mov [rbp-0x50],rax ; mov rdx,[rbp+0x20].
# Only marks the image as a glyph (SDL2Image+0x5c is padding). The rasteriser keeps writing
# into the pixel buffer after createImage, so the upload has to stay lazy.
.globl glyph_hook
glyph_hook:
    mov   [rbp-0x50], rax               # relocated: keep the image pointer
    test  rax, rax
    jz    glyph_out
    mov   dword ptr [rax+0x5c], GLYPH_MAGIC
    inc   dword ptr [rip+g_st_marked]
    mov   r10d, dword ptr [rip+g_newglyph_n]
    cmp   r10d, 64
    jae   glyph_out
    lea   r11, [rip+g_newglyph]
    mov   [r11+r10*8], rax
    inc   dword ptr [rip+g_newglyph_n]
glyph_out:
    mov   rdx, [rbp+0x20]               # relocated
    jmp   _start+(GLYPH_BACK-BASE)

# --- upload_hook: detour at IMG_UPLOAD (SDL2Image lazy upload, rcx=image, returns GL id).
# For marked glyph images on their first upload: run the stock upload, then lift the
# GL_TEXTURE_MAX_LEVEL=0 clamp, generate mipmaps and set LINEAR_MIPMAP_LINEAR minification.
# Glyphs are rasterised at 4x pointSize and drawn at 0.125 scale, so plain bilinear skipped
# texels and rotated text looked jagged. Flag 64.
.globl upload_hook
upload_hook:
    inc   dword ptr [rip+g_st_allupl]
    cmp   dword ptr [rcx+0x5c], GLYPH_MAGIC
    jne   1f
    test  dword ptr [rip+g_flags], 64       # glyph: pad + soften + mipmaps
    jz    upload_cont
    jmp   2f
1:  test  dword ptr [rip+g_flags], 128      # any other texture: mipmaps + trilinear (4x art is drawn minified)
    jz    upload_cont
2:
    cmp   dword ptr [rcx+0x40], 0       # already has a texture
    jne   upload_cont
    cmp   qword ptr [rcx+0x60], 0       # no pixels
    je    upload_cont
    inc   dword ptr [rip+g_st_upl]
    mov   eax, [rcx+0x4c]
    mov   dword ptr [rip+g_st_upl_last], eax
    cmp   qword ptr [rip+_start+(GL_GENMIP-BASE)], 0
    jne   1f
    inc   dword ptr [rip+g_st_nogen]
    jmp   upload_cont
1:
    sub   rsp, 0x38                     # entry rsp%16==8 -> aligned for calls; +0x30 image, +0x20 5th arg
    mov   [rsp+0x30], rcx
    lea   rcx, [rip+g_st_t0]
    call  qword ptr [rip+_start+(IAT_QPC-BASE)]
    mov   rax, [rip+g_st_t0]
    mov   [rip+g_st_tin], rax
    mov   rcx, [rsp+0x30]
    mov   r8d, dword ptr [rip+g_soften]
    cmp   dword ptr [rcx+0x5c], GLYPH_MAGIC
    je    3f
    xor   r8d, r8d                      # art: no softening
3:  test  r8d, r8d
    jz    2f
    mov   rcx, [rcx+0x60]               # pixels (square RGBA8)
    mov   rax, [rsp+0x30]
    mov   edx, [rax+0x4c]               # size
    lea   r9, [rip+_start+(C_MALLOC-BASE)]
    lea   rax, [rip+_start+(C_FREE-BASE)]
    mov   [rsp+0x20], rax
    call  glyph_soften                  # widen the outer alpha edge (soften.c); needs the bitmap pad for room
    lea   rcx, [rip+g_st_t1]
    call  qword ptr [rip+_start+(IAT_QPC-BASE)]
    mov   rax, [rip+g_st_t1]
    sub   rax, [rip+g_st_t0]
    add   [rip+g_st_soft_ticks], rax
    mov   rcx, [rsp+0x30]
2:  call  upload_cont                   # stock upload, leaves the texture bound
    mov   ecx, 0xde1
    mov   edx, eax
    call  qword ptr [rip+_start+(GL_BINDTEX-BASE)]
    lea   rcx, [rip+g_st_t0]
    call  qword ptr [rip+_start+(IAT_QPC-BASE)]
    mov   ecx, 0xde1                    # (GL_TEXTURE_MAX_LEVEL stays at its default: the stock clamp to 0 is patched out,
    call  qword ptr [rip+_start+(GL_GENMIP-BASE)]   #  raising it after the upload made the driver reallocate the texture)
    lea   rcx, [rip+g_st_t1]
    call  qword ptr [rip+_start+(IAT_QPC-BASE)]
    mov   rax, [rip+g_st_t1]
    sub   rax, [rip+g_st_t0]
    add   [rip+g_st_mip_ticks], rax
    mov   ecx, 0xde1
    mov   edx, 0x2801                   # GL_TEXTURE_MIN_FILTER
    mov   r8d, 0x2703                   # GL_LINEAR_MIPMAP_LINEAR
    call  qword ptr [rip+_start+(GL_TEXPARI-BASE)]
    inc   dword ptr [rip+g_st_mip]
    lea   rcx, [rip+g_st_t1]
    call  qword ptr [rip+_start+(IAT_QPC-BASE)]
    mov   rax, [rip+g_st_t1]
    sub   rax, [rip+g_st_tin]
    add   [rip+g_st_upl_ticks], rax
    mov   rcx, [rsp+0x30]
    mov   eax, [rcx+0x40]
    add   rsp, 0x38
    ret
upload_cont:                            # relocated prologue, then the stock function
    mov   [rsp+8], rbx
    mov   [rsp+0x10], rbp
    jmp   _start+(UPLOAD_BACK-BASE)

# --- margin_hook: detour at 0x1400b0674 in the face setup. Relocated:
#   mov [rsi+0x5c],ecx ; mov edx,[rsi+0x60] ; add edx,ecx ; mov [rsi+0x64],edx
# ecx = max(outlineSize, glowSize). face+0x64 is the glyph bitmap margin (bitmap = glyph + 2*margin,
# glyph placed at +margin); face+0x5c is added to bitmap_top for the vertical bearing, so growing both
# keeps the baseline; face+0x60 is where the stroker's outline bitmap is composited (its bitmap already
# spans the outline radius), so it must grow by the pad too or the ring lands up-left of the fill.
# Stock margin = max(outline, glow) + 1, so the outline stroke (radius outline)
# ends one texel from the bitmap edge, and the textured quad's edge cuts it: a geometric, unfiltered
# staircase on rotated text. With the pad the outline boundary is interior and filtered like the fill.
.globl margin_hook
margin_hook:
    mov   eax, dword ptr [rip+g_glyph_pad]
    mov   edx, [rsi+0x60]
    add   edx, eax                      # face+0x60: stroke bitmap offset = margin - outline (stock: the 0/1 flag)
    mov   [rsi+0x60], edx
    add   edx, ecx                      # margin = max(outline, glow) + flag + pad (edx stays live: ascent math)
    mov   [rsi+0x64], edx
    add   ecx, eax
    mov   [rsi+0x5c], ecx               # vertical bearing compensation = max(outline, glow) + pad
    jmp   _start+(MARGIN_BACK-BASE)

# --- bearing_hook: detour at 0x1400b0ade in the rasteriser. Relocated: movd xmm0,[rbx+0x90] ; cvtdq2ps.
# The horizontal bearing is plain bitmap_left (the engine never compensates the margin horizontally),
# so subtract the pad to keep glyph ink where it was. eax is overwritten by the next instruction.
.globl bearing_hook
bearing_hook:
    mov   eax, [rbx+0x90]
    sub   eax, dword ptr [rip+g_glyph_pad]
    movd  xmm0, eax
    cvtdq2ps xmm0, xmm0
    jmp   _start+(BEARING_BACK-BASE)

# --- warm_step: called once per draw. Every other frame, rasterises one printable ASCII glyph of one
# Font object waiting in g_wfont through the engine's own measure path, then uploads every glyph image
# created since the last drain (through the hooked upload, so it gets the pad, softening and mipmaps).
# Fonts are queued by their constructor and removed by their destructor, so a Font recreated by a
# resource group reload is warmed again; fonts whose FreeType faces are not created yet wait.
.globl warm_step
warm_step:
    cmp   dword ptr [rip+g_warm], 0
    je    warm_ret
    mov   eax, dword ptr [rip+g_warm_frame]
    inc   eax
    cmp   eax, dword ptr [rip+g_warm_every]
    jb    9f
    xor   eax, eax
9:  mov   dword ptr [rip+g_warm_frame], eax
    test  eax, eax
    jnz   warm_ret
    push  rbx
    push  rsi
    sub   rsp, 0x68                     # +0x40 text object (24), +0x58 its bytes
    xor   esi, esi
4:  cmp   esi, 16
    jae   warm_done
    lea   rax, [rip+g_wfont]
    mov   rbx, [rax+rsi*8]
    test  rbx, rbx
    jz    5f
    movss xmm0, dword ptr [rbx+0x38]    # pointSize
    comiss xmm0, dword ptr [rip+g_warm_maxpt]
    ja    6f
    cmp   qword ptr [rbx+0x78], 0       # FreeType faces exist once the resource group is loaded
    je    5f
    cmp   qword ptr [rbx+0x80], 0
    jne   7f
5:  inc   esi
    jmp   4b
6:  lea   rax, [rip+g_wfont]            # too big to warm: drop
    mov   qword ptr [rax+rsi*8], 0
    lea   rax, [rip+g_wpt]
    mov   dword ptr [rax+rsi*4], 0
    jmp   5b
7:  lea   rax, [rip+g_wchar]
    mov   eax, [rax+rsi*4]
    movss xmm0, dword ptr [rbx+0x38]
    comiss xmm0, dword ptr [rip+g_warm_bigpt]
    jbe   10f
    lea   rcx, [rip+g_warm_allowed]     # big font: skip characters outside the reduced set
11: cmp   eax, 127
    jae   12f
    cmp   byte ptr [rcx+rax], 0
    jne   10f
    inc   eax
    jmp   11b
12: lea   rax, [rip+g_wfont]            # nothing left for this font
    mov   qword ptr [rax+rsi*8], 0
    lea   rax, [rip+g_wpt]
    mov   dword ptr [rax+rsi*4], 0
    jmp   warm_done
10: lea   rcx, [rip+g_wchar]
    mov   [rcx+rsi*4], eax
    mov   [rsp+0x58], al
    mov   byte ptr [rsp+0x59], 0
    mov   qword ptr [rsp+0x40], 0
    lea   rax, [rsp+0x58]
    mov   [rsp+0x48], rax
    mov   qword ptr [rsp+0x50], 1
    mov   rcx, rbx
    lea   rdx, [rsp+0x40]
    call  _start+(MEASURE-BASE)         # rasterises the glyph (cached per font)
    xor   ebx, ebx
1:  cmp   ebx, dword ptr [rip+g_newglyph_n]
    jae   2f
    lea   rax, [rip+g_newglyph]
    mov   rcx, [rax+rbx*8]
    call  _start+(IMG_UPLOAD-BASE)      # hooked: pad already applied, soften + mipmaps here
    inc   ebx
    jmp   1b
2:  mov   dword ptr [rip+g_newglyph_n], 0
    lea   rax, [rip+g_wchar]
    mov   ecx, [rax+rsi*4]
    inc   ecx
    cmp   ecx, 127
    jb    8f
    lea   rax, [rip+g_wfont]            # done with this font
    mov   qword ptr [rax+rsi*8], 0
    lea   rax, [rip+g_wpt]
    mov   dword ptr [rax+rsi*4], 0
8:  lea   rax, [rip+g_wchar]
    mov   [rax+rsi*4], ecx
warm_done:
    add   rsp, 0x68
    pop   rsi
    pop   rbx
warm_ret:
    ret

# --- fontctor_hook: detour at Font::Font (0x1400a1170). Relocated: mov [rsp+0x10],rbx ; mov [rsp+8],rcx.
# rcx = the new Font: queue it for warming.
.globl fontctor_hook
fontctor_hook:
    mov   [rsp+0x10], rbx
    mov   [rsp+8], rcx
    lea   r10, [rip+g_wfont]
    xor   eax, eax
1:  cmp   eax, 16
    jae   2f
    cmp   qword ptr [r10+rax*8], 0
    jne   3f
    mov   [r10+rax*8], rcx
    lea   r11, [rip+g_wchar]
    mov   dword ptr [r11+rax*4], 33
    lea   r11, [rip+g_wpt]
    mov   r10d, [r9]                    # param_4[0] = pointSize
    mov   [r11+rax*4], r10d
    jmp   2f
3:  inc   eax
    jmp   1b
2:  jmp   _start+(FONTCTOR_BACK-BASE)

# --- fontdtor_hook: detour at Font::~Font (0x1400a13b0). Relocated: mov [rsp+8],rbx ; mov [rsp+0x10],rsi.
# rcx = the dying Font: forget it.
.globl fontdtor_hook
fontdtor_hook:
    mov   [rsp+8], rbx
    mov   [rsp+0x10], rsi
    lea   r10, [rip+g_wfont]
    xor   eax, eax
1:  cmp   eax, 16
    jae   2f
    cmp   [r10+rax*8], rcx
    jne   3f
    mov   qword ptr [r10+rax*8], 0
    lea   r11, [rip+g_wpt]
    mov   dword ptr [r11+rax*4], 0
3:  inc   eax
    jmp   1b
2:  jmp   _start+(FONTDTOR_BACK-BASE)

# --- raster_wrap: replaces the two `call RASTER` sites in the layout (0x1400b15bc, 0x1400b08ea).
# Times the engine's glyph rasterisation and records the largest bitmap, for the shim's slow-frame log.
.globl raster_wrap
raster_wrap:
    sub   rsp, 0x48                     # entry rsp%16==8 -> aligned; args parked at +0x20..+0x38
    mov   [rsp+0x20], rcx
    mov   [rsp+0x28], rdx
    mov   [rsp+0x30], r8
    mov   [rsp+0x38], r9
    lea   rcx, [rip+g_rt0]
    call  qword ptr [rip+_start+(IAT_QPC-BASE)]
    mov   rcx, [rsp+0x20]
    mov   rdx, [rsp+0x28]
    mov   r8, [rsp+0x30]
    mov   r9, [rsp+0x38]
    call  _start+(RASTER-BASE)
    mov   [rsp+0x40], rax
    lea   rcx, [rip+g_rt1]
    call  qword ptr [rip+_start+(IAT_QPC-BASE)]
    mov   rax, [rip+g_rt1]
    sub   rax, [rip+g_rt0]
    add   [rip+g_st_raster_ticks], rax
    inc   dword ptr [rip+g_st_raster_n]
    mov   rax, [rsp+0x40]
    mov   ecx, [rax]                    # entry[0] = (h, w) packed ints
    cmp   ecx, dword ptr [rip+g_st_raster_max]
    jbe   1f
    mov   dword ptr [rip+g_st_raster_max], ecx
1:  mov   ecx, [rax+4]
    cmp   ecx, dword ptr [rip+g_st_raster_max]
    jbe   2f
    mov   dword ptr [rip+g_st_raster_max], ecx
2:  add   rsp, 0x48
    ret

.ifdef SUPERSAMPLE
# Tail-call GL with twice the scene dimensions. Leave the window viewport
# and the renderer's input bounds untouched. The final draw resolves 2x2.
.globl ss_color, ss_depth, ss_viewport
ss_color:                               # glTexImage2D: arguments 4 and 5
    add   r9d, r9d
    shl   dword ptr [rsp+0x28], 1
    jmp   qword ptr [rip+_start+(0x140368440-BASE)]
ss_depth:                               # glRenderbufferStorage: arguments 3 and 4
    add   r8d, r8d
    add   r9d, r9d
    jmp   qword ptr [rip+_start+(0x140367b48-BASE)]
ss_viewport:                            # glViewport: arguments 3 and 4
    add   r8d, r8d
    add   r9d, r9d
    jmp   qword ptr [rip+_start+(0x140368538-BASE)]
.endif

.ifdef SOFT_SHADOWS
.balign 4
shadow_mask:
    .long 0,0,0,0,0                     # Mask in shadow.c
    .long 0x8ce0,0x8ce1
    .asciz "terrain"
    .asciz "maskSize"
.globl shadow_end, shadow_alpha
shadow_end:
    mov   edx, -1
shadow_alpha:
    mov   rcx, rdi
    lea   r8, [rip+_start+(0x140000000-BASE)]
    lea   r9, [rip+shadow_mask]
    jmp   shadow_pass
.globl shadow_shader
shadow_shader: .byte SHADOW_SHADER_BYTES
.endif

.ifdef DEBUG_BOOT
# Set the stock test-level pointer in Wog's constructor. No absolute addresses.
.globl debug_start
debug_start:
    lea   rax, [rip+debug_level]
    mov   [rdi+0x88], rax
    jmp   _start+(0x140089094-BASE)
debug_level: .asciz "DEBUG_LEVEL_NAME"
.endif
