; Ring-3 execution service, layered on Preview 5's kernel scheduler.
; Only the desktop thread invokes rt_poll. No two guest OS services can
; concurrently mutate the allocator, filesystem cache or compositor.
%include "kernel/address.asm"
%include "kernel/formats.asm"
%include "kernel/process.asm"
%include "kernel/context.asm"
%include "kernel/smp.asm"
%include "kernel/services.asm"
%include "kernel/dispatch.asm"
%ifdef RUNTIME_TEST
%include "tests/runtime_probe.asm"
%endif
