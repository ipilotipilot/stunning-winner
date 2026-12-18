"""Artificially shrink trace storage, keep real input driver and GUI intact."""
import argparse
from pathlib import Path
import tempfile
import time
from test_mouse_trace_p5 import boot,wait
from test_mouse_v05 import rel,vga_bar
from pointer_scanout_p4 import expect_cursor
from mouse_diag_p5 import events
from vm import BUILD
from build import build

def main():
    with tempfile.TemporaryDirectory(dir=BUILD) as d:
        path=build('stable',d,('-DMOUSE_TRACE_P5','-DMOUSE_TRACE_STRESS_P5'))
        with boot(path) as vm:
            bar=vga_bar(vm)
            for i in range(1,21):
                rel(vm,3,-2)
                expect_cursor(vm,bar,(320+3*i,240-2*i))
            rows=wait(vm,lambda r:any(k=='Z' for k,t,a,b in r))
            assert any(k=='L' and a>0 for k,t,a,b in rows),rows
            end=[(a,b) for k,t,a,b in rows if k=='Z']
            assert len(end)==1 and end[0][0]==64 and end[0][1]>0,end
            assert len([1 for k,t,a,b in rows if k not in ('Z','L')])==64-end[0][1]
            rel(vm,5,7);expect_cursor(vm,bar,(385,207))
            vm.key('f3');vm.expect('Terminal');vm.command('echo trace-end-ok');vm.expect('trace-end-ok')
            assert len(list(events(vm.output())))==len(rows)
            print('PASS 3 usable trace slots, 64 input trace attempts; lost records reported, cap stopped trace, real VGA motion and Terminal kept working; no further M5 records.',flush=True)
if __name__=='__main__':main()
