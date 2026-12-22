'' CHIMERA Spine -- FreeBASIC translation of the parts of the CLAP 1.2 C headers CHIMERA uses.
'' Source: github.com/free-audio/clap, include/clap (CLAP_VERSION 1.2.10 at the commit used).
'' Layouts follow the C structs field for field; FreeBASIC's default field alignment on 64-bit
'' targets matches the C ABI (natural alignment), and C "bool" is a 1-byte Boolean here.
#pragma once

Type clap_id As ULong
Const CLAP_INVALID_ID As ULong = &hFFFFFFFFul
Const CLAP_NAME_SIZE = 256
Const CLAP_PATH_SIZE = 1024

Type clap_version_t
    major As ULong
    minor As ULong
    revision As ULong
End Type

Type clap_plugin_t_ As clap_plugin_t
Type clap_host_t_ As clap_host_t

Type clap_plugin_descriptor_t
    clap_version As clap_version_t
    id As Const ZString Ptr
    name As Const ZString Ptr
    vendor As Const ZString Ptr
    url As Const ZString Ptr
    manual_url As Const ZString Ptr
    support_url As Const ZString Ptr
    version As Const ZString Ptr
    description As Const ZString Ptr
    features As Const ZString Const Ptr Ptr
End Type

'' ---------------------------------------------------------------- events
Type clap_event_header_t
    size As ULong
    time As ULong
    space_id As UShort
    type_ As UShort
    flags As ULong
End Type
Const CLAP_CORE_EVENT_SPACE_ID = 0
Const CLAP_EVENT_IS_LIVE = 1
Const CLAP_EVENT_PARAM_VALUE = 5
Const CLAP_EVENT_PARAM_MOD = 6
Const CLAP_EVENT_PARAM_GESTURE_BEGIN = 7
Const CLAP_EVENT_PARAM_GESTURE_END = 8

Type clap_event_param_value_t
    header As clap_event_header_t
    param_id As ULong
    cookie As Any Ptr
    note_id As Long
    port_index As Short
    channel As Short
    key As Short
    value As Double
End Type

Type clap_event_param_gesture_t
    header As clap_event_header_t
    param_id As ULong
End Type

Type clap_input_events_t
    ctx As Any Ptr
    size As Function Cdecl (ByVal list As Const clap_input_events_t Ptr) As ULong
    get_ As Function Cdecl (ByVal list As Const clap_input_events_t Ptr, ByVal index As ULong) As Const clap_event_header_t Ptr
End Type

Type clap_output_events_t
    ctx As Any Ptr
    try_push As Function Cdecl (ByVal list As Const clap_output_events_t Ptr, ByVal ev As Const clap_event_header_t Ptr) As Boolean
End Type

'' ---------------------------------------------------------------- audio, process
Type clap_audio_buffer_t
    data32 As Single Ptr Ptr
    data64 As Double Ptr Ptr
    channel_count As ULong
    latency As ULong
    constant_mask As ULongInt
End Type

Const CLAP_PROCESS_ERROR = 0
Const CLAP_PROCESS_CONTINUE = 1
Const CLAP_PROCESS_CONTINUE_IF_NOT_QUIET = 2
Const CLAP_PROCESS_TAIL = 3
Const CLAP_PROCESS_SLEEP = 4

Type clap_process_t
    steady_time As LongInt
    frames_count As ULong
    transport As Const Any Ptr
    audio_inputs As Const clap_audio_buffer_t Ptr
    audio_outputs As clap_audio_buffer_t Ptr
    audio_inputs_count As ULong
    audio_outputs_count As ULong
    in_events As Const clap_input_events_t Ptr
    out_events As Const clap_output_events_t Ptr
End Type

'' ---------------------------------------------------------------- host, plugin, factory, entry
Type clap_host_t
    clap_version As clap_version_t
    host_data As Any Ptr
    name As Const ZString Ptr
    vendor As Const ZString Ptr
    url As Const ZString Ptr
    version As Const ZString Ptr
    get_extension As Function Cdecl (ByVal host As Const clap_host_t Ptr, ByVal ext_id As Const ZString Ptr) As Const Any Ptr
    request_restart As Sub Cdecl (ByVal host As Const clap_host_t Ptr)
    request_process As Sub Cdecl (ByVal host As Const clap_host_t Ptr)
    request_callback As Sub Cdecl (ByVal host As Const clap_host_t Ptr)
End Type

Type clap_plugin_t
    desc As Const clap_plugin_descriptor_t Ptr
    plugin_data As Any Ptr
    init As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As Boolean
    destroy As Sub Cdecl (ByVal plugin As Const clap_plugin_t Ptr)
    activate As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal sample_rate As Double, ByVal min_frames As ULong, ByVal max_frames As ULong) As Boolean
    deactivate As Sub Cdecl (ByVal plugin As Const clap_plugin_t Ptr)
    start_processing As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As Boolean
    stop_processing As Sub Cdecl (ByVal plugin As Const clap_plugin_t Ptr)
    reset As Sub Cdecl (ByVal plugin As Const clap_plugin_t Ptr)
    process As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal process As Const clap_process_t Ptr) As Long
    get_extension As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal id As Const ZString Ptr) As Const Any Ptr
    on_main_thread As Sub Cdecl (ByVal plugin As Const clap_plugin_t Ptr)
End Type

Type clap_plugin_factory_t
    get_plugin_count As Function Cdecl (ByVal factory As Const clap_plugin_factory_t Ptr) As ULong
    get_plugin_descriptor As Function Cdecl (ByVal factory As Const clap_plugin_factory_t Ptr, ByVal index As ULong) As Const clap_plugin_descriptor_t Ptr
    create_plugin As Function Cdecl (ByVal factory As Const clap_plugin_factory_t Ptr, ByVal host As Const clap_host_t Ptr, ByVal plugin_id As Const ZString Ptr) As Const clap_plugin_t Ptr
End Type

Type clap_plugin_entry_t
    clap_version As clap_version_t
    init As Function Cdecl (ByVal plugin_path As Const ZString Ptr) As Boolean
    deinit As Sub Cdecl ()
    get_factory As Function Cdecl (ByVal factory_id As Const ZString Ptr) As Const Any Ptr
End Type

'' ---------------------------------------------------------------- streams
Type clap_istream_t
    ctx As Any Ptr
    read_ As Function Cdecl (ByVal stream As Const clap_istream_t Ptr, ByVal buffer As Any Ptr, ByVal size As ULongInt) As LongInt
End Type
Type clap_ostream_t
    ctx As Any Ptr
    write_ As Function Cdecl (ByVal stream As Const clap_ostream_t Ptr, ByVal buffer As Const Any Ptr, ByVal size As ULongInt) As LongInt
End Type

'' ---------------------------------------------------------------- extensions (plugin side)
Const CLAP_AUDIO_PORT_IS_MAIN = 1
Type clap_audio_port_info_t
    id As ULong
    name As ZString * CLAP_NAME_SIZE
    flags As ULong
    channel_count As ULong
    port_type As Const ZString Ptr
    in_place_pair As ULong
End Type
Type clap_plugin_audio_ports_t
    count As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal is_input As Boolean) As ULong
    get_ As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal index As ULong, ByVal is_input As Boolean, ByVal info As clap_audio_port_info_t Ptr) As Boolean
End Type

Type clap_audio_ports_config_t
    id As ULong
    name As ZString * CLAP_NAME_SIZE
    input_port_count As ULong
    output_port_count As ULong
    has_main_input As Boolean
    main_input_channel_count As ULong
    main_input_port_type As Const ZString Ptr
    has_main_output As Boolean
    main_output_channel_count As ULong
    main_output_port_type As Const ZString Ptr
End Type
Type clap_plugin_audio_ports_config_t
    count As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As ULong
    get_ As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal index As ULong, ByVal config As clap_audio_ports_config_t Ptr) As Boolean
    select_ As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal config_id As ULong) As Boolean
End Type

Const CLAP_PARAM_IS_STEPPED = 1 Shl 0
Const CLAP_PARAM_IS_BYPASS = 1 Shl 4
Const CLAP_PARAM_IS_AUTOMATABLE = 1 Shl 5
Const CLAP_PARAM_IS_MODULATABLE = 1 Shl 10
Const CLAP_PARAM_IS_ENUM = 1 Shl 16
Type clap_param_info_t
    id As ULong
    flags As ULong
    cookie As Any Ptr
    name As ZString * CLAP_NAME_SIZE
    module_ As ZString * CLAP_PATH_SIZE
    min_value As Double
    max_value As Double
    default_value As Double
End Type
Type clap_plugin_params_t
    count As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As ULong
    get_info As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal index As ULong, ByVal info As clap_param_info_t Ptr) As Boolean
    get_value As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal param_id As ULong, ByVal out_value As Double Ptr) As Boolean
    value_to_text As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal param_id As ULong, ByVal value As Double, ByVal out_buf As ZString Ptr, ByVal cap As ULong) As Boolean
    text_to_value As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal param_id As ULong, ByVal text As Const ZString Ptr, ByVal out_value As Double Ptr) As Boolean
    flush As Sub Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal in_ As Const clap_input_events_t Ptr, ByVal out_ As Const clap_output_events_t Ptr)
End Type
Type clap_host_params_t
    rescan As Sub Cdecl (ByVal host As Const clap_host_t Ptr, ByVal flags As ULong)
    clear As Sub Cdecl (ByVal host As Const clap_host_t Ptr, ByVal param_id As ULong, ByVal flags As ULong)
    request_flush As Sub Cdecl (ByVal host As Const clap_host_t Ptr)
End Type

Type clap_plugin_state_t
    save As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal stream As Const clap_ostream_t Ptr) As Boolean
    load As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal stream As Const clap_istream_t Ptr) As Boolean
End Type
Type clap_host_state_t
    mark_dirty As Sub Cdecl (ByVal host As Const clap_host_t Ptr)
End Type

Type clap_plugin_latency_t
    get_ As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As ULong
End Type
Type clap_host_latency_t
    changed As Sub Cdecl (ByVal host As Const clap_host_t Ptr)
End Type

Type clap_plugin_tail_t
    get_ As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As ULong
End Type

Const CLAP_RENDER_REALTIME = 0
Const CLAP_RENDER_OFFLINE = 1
Type clap_plugin_render_t
    has_hard_realtime_requirement As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As Boolean
    set_ As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal mode As Long) As Boolean
End Type

Type clap_plugin_timer_support_t
    on_timer As Sub Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal timer_id As ULong)
End Type
Type clap_host_timer_support_t
    register_timer As Function Cdecl (ByVal host As Const clap_host_t Ptr, ByVal period_ms As ULong, ByVal timer_id As ULong Ptr) As Boolean
    unregister_timer As Function Cdecl (ByVal host As Const clap_host_t Ptr, ByVal timer_id As ULong) As Boolean
End Type

Type clap_window_t
    api As Const ZString Ptr
    handle As Any Ptr               '' union { cocoa, uikit, x11, win32, ptr }
End Type
Type clap_gui_resize_hints_t
    can_resize_horizontally As Boolean
    can_resize_vertically As Boolean
    preserve_aspect_ratio As Boolean
    aspect_ratio_width As ULong
    aspect_ratio_height As ULong
End Type
Type clap_plugin_gui_t
    is_api_supported As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal api As Const ZString Ptr, ByVal is_floating As Boolean) As Boolean
    get_preferred_api As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal api As Const ZString Ptr Ptr, ByVal is_floating As Boolean Ptr) As Boolean
    create As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal api As Const ZString Ptr, ByVal is_floating As Boolean) As Boolean
    destroy As Sub Cdecl (ByVal plugin As Const clap_plugin_t Ptr)
    set_scale As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal scale As Double) As Boolean
    get_size As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal w As ULong Ptr, ByVal h As ULong Ptr) As Boolean
    can_resize As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As Boolean
    get_resize_hints As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal hints As clap_gui_resize_hints_t Ptr) As Boolean
    adjust_size As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal w As ULong Ptr, ByVal h As ULong Ptr) As Boolean
    set_size As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal w As ULong, ByVal h As ULong) As Boolean
    set_parent As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal window As Const clap_window_t Ptr) As Boolean
    set_transient As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal window As Const clap_window_t Ptr) As Boolean
    suggest_title As Sub Cdecl (ByVal plugin As Const clap_plugin_t Ptr, ByVal title As Const ZString Ptr)
    show As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As Boolean
    hide As Function Cdecl (ByVal plugin As Const clap_plugin_t Ptr) As Boolean
End Type
Type clap_host_gui_t
    resize_hints_changed As Sub Cdecl (ByVal host As Const clap_host_t Ptr)
    request_resize As Function Cdecl (ByVal host As Const clap_host_t Ptr, ByVal w As ULong, ByVal h As ULong) As Boolean
    request_show As Function Cdecl (ByVal host As Const clap_host_t Ptr) As Boolean
    request_hide As Function Cdecl (ByVal host As Const clap_host_t Ptr) As Boolean
    closed As Sub Cdecl (ByVal host As Const clap_host_t Ptr, ByVal was_destroyed As Boolean)
End Type

Const CLAP_LOG_INFO = 1
Const CLAP_LOG_WARNING = 2
Const CLAP_LOG_ERROR = 3
Type clap_host_log_t
    log_ As Sub Cdecl (ByVal host As Const clap_host_t Ptr, ByVal severity As Long, ByVal msg As Const ZString Ptr)
End Type
