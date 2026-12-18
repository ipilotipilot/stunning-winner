"""Opt-in QEMU TCG/xAPIC startup certificate, distinct from SMP scheduling."""
import argparse
import hashlib
import json
from pathlib import Path
import re
from vm import VM, BUILD
from build import build

def verify(image):
    sha=lambda:hashlib.sha256(image.read_bytes()).hexdigest()
    before=sha()
    matrix=[]
    for n in (1,2,4,8,16):
        with VM(image,memory=32,extra=('-smp',str(n))) as vm:
            vm.ready()
            records=vm.output()
            qmp=vm.qmp('query-cpus-fast')
            expected=set(range(1,n))  # defined by this pc machine, 1 socket default topology
            assert len(qmp)==n and all('cpu-index' in cpu for cpu in qmp)
            result={}
            for raw in re.findall(r'^P5 AP id:sum=([0-9A-F]{16})\r?$',records,re.MULTILINE):
                combined=int(raw,16); ident=combined>>32; amount=combined&0xffffffff
                assert ident not in result,('duplicate AP completion',ident)
                m=13001+7*ident
                assert amount==m*(m+1)//2,('wrong sum',ident,amount)
                result[ident]=amount
            assert set(result)==expected,(n,result,records)
            assert ('P5 AP checked all assigned jobs' if n>1 else 'P5 AP single CPU') in records
            assert 'P5 AP probe failed' not in records and 'P5 AP unsupported' not in records
            # Inspect each real vCPU independently instead of trusting BSP text:
            # long mode, halted in Ring 0, private stack, actual arithmetic result.
            parked={}
            for ident in sorted(expected):
                regs=vm.qmp('human-monitor-command',**{'command-line':'info registers','cpu-index':ident})
                assert 'HLT=1' in regs and 'CS64' in regs and 'CPL=0' in regs
                def reg(name):
                    return int(re.search(r'\b'+name+r'=([0-9a-fA-F]+)',regs)[1],16)
                assert reg('RBX')==ident and reg('RDX')==result[ident] and reg('RFL')&0x200==0
                assert reg('RSP') not in parked.values()
                parked[ident]=reg('RSP')
            # Prove the BSP still services real input + timer/scheduler after
            # APs are parked on their private HLT loops; a boot log alone is not proof.
            vm.key('f3');vm.expect('Terminal');vm.command('process-demo')
            vm.expect('Started bundled native ELF64')
            matrix.append({'configured_vcpus':n,'qmp_vcpus':len(qmp),'ap_jobs':result,
                           'qmp_parked_stack_pointers':parked,'post_probe_desktop':True,'post_probe_process_demo':True})
            print(f'PASS boot {n} vCPU; {len(result)} separate AP results; desktop and process-demo after probe.',flush=True)
    assert sha()==before
    return {'scope':'Separate BIOS QEMU TCG diagnostic; guest APs run only a private first-party sum, not general SMP scheduling.',
            'image_sha256':before,'runs':matrix}

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--image',type=Path,help='existing AP_VERIFY_P5 image; otherwise build separately')
    p.add_argument('--report',type=Path,default=BUILD/'preview5-evidence'/'ap-verify.json')
    args=p.parse_args()
    image=args.image or build('stable',BUILD/'ap-probe-p5',('-DAP_VERIFY_P5',))
    result=verify(image)
    args.report.parent.mkdir(parents=True,exist_ok=True)
    args.report.write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8')
