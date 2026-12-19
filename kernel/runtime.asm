; Ring-3 execution service, layered on Preview 5's kernel scheduler.
; Only the desktop thread invokes rt_poll. No two guest OS services can
; concurrently mutate the allocator, filesystem cache or compositor.
%include "kernel/address.asm"
%include "kernel/formats.asm"
%include "kernel/process.asm"
%include "kernel/context.asm"
%include "kernel/smp.asm"
%ifdef RT_VFS
%include "fs/handles.asm"
%include "fs/stream.asm"
%include "fs/bridge.asm"
%include "kernel/file_api.asm"
%include "apps/terminal/volumes.asm"
%include "apps/terminal/launch.asm"
%include "apps/terminal/jobs.asm"
%endif
%include "kernel/services.asm"
%ifdef RUNTIME_COMPAT
%include "kernel/compat.asm"
%endif
%include "kernel/dispatch.asm"
%ifdef RUNTIME_TEST
%include "tests/runtime_probe.asm"
%endif
