'' CHIMERA shared memory, ABI version 2 (Spine <-> Face).  8192 bytes, all fields 32-bit so the
'' 32-bit DarkBASIC Pro Face can read them with memblock DWORD / FLOAT access.
'' Single writer per field.  Byte offsets:
#pragma once
Const SHM_SIZE              = 8192
Const SHM_MAGIC_VALUE       = &h524D4843ul    '' "CHMR"
Const SHM_ABI_VERSION       = 2
Const SHM_MAGIC             = 0     '' u32  plugin
Const SHM_ABI               = 4     '' u32  plugin
Const SHM_UID               = 8     '' u32  plugin
Const SHM_PLUGIN_HEARTBEAT  = 12    '' u32  plugin, +1 every timer tick (~30 ms)
Const SHM_GUI_HEARTBEAT     = 16    '' u32  gui, +1 every frame
Const SHM_GUI_SHOULD_QUIT   = 20    '' u32  plugin
Const SHM_GUI_READY         = 24    '' u32  gui
Const SHM_EMBED_MODE        = 28    '' u32  plugin: 0 floating, 1 embedded
Const SHM_HOST_PARENT_HWND  = 32    '' u32  plugin (embedded parent, low 32 bits)
Const SHM_OWNER_HWND        = 36    '' u32  plugin (floating owner, low 32 bits)
Const SHM_GUI_HWND          = 40    '' u32  gui
Const SHM_DPI               = 44    '' u32  plugin: 100 / 125 / 150 / 200
Const SHM_VISIBLE           = 48    '' u32  plugin: show = 1, hide = 0
Const SHM_PARAM_VALUE       = 56    '' f32[16] plugin (authoritative values)
Const SHM_PARAM_SEQ_PLUGIN  = 120   '' u32[16] plugin
Const SHM_PARAM_GUI_VALUE   = 184   '' f32[16] gui (drag values)
Const SHM_PARAM_SEQ_GUI     = 248   '' u32[16] gui
Const SHM_PARAM_GESTURE     = 312   '' u32[16] gui: 0 none, 1 begin, 2 active, 3 end
Const SHM_METER_SEQ         = 376   '' u32  plugin
Const SHM_GR_NOW            = 380   '' f32  plugin, dB
Const SHM_GR_HOLD           = 384   '' f32  plugin, dB
Const SHM_HIST_WRITE        = 388   '' u32  plugin, newest bin 0..511
Const SHM_RELEASE_MS        = 392   '' f32  plugin
Const SHM_HIST_IN           = 400   '' f32[512] plugin, dBFS
Const SHM_HIST_OUT          = 2448  '' f32[512] plugin, dBTP
Const SHM_HIST_GR           = 4496  '' f32[512] plugin, dB
'' 6544 .. 8191 reserved

#define shm_u32(base, off) (*Cast(ULong Ptr, (base) + (off)))
#define shm_f32(base, off) (*Cast(Single Ptr, (base) + (off)))
