"""Reference execution of the project's two reviewed console samples on Windows."""
import ctypes
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT=Path(__file__).resolve().parents[1]
# This test deliberately never runs an arbitrary file from a user data disk.
CHECKS={
    'calc.exe':'2046ceb8a34d58e119fbd185a922c6e3d27914fc969dc49ab87192ca246bf5a2',
    'mymath.dll':'b9b940b95bc28677b414401a8ab949814920c333e51e59dba7e3cd1ca0a79bd2',
    'hello.exe':'282d0214ef757b666466a1c8d607dae810da0521adb44b42070fe4cd5a6fcc6f',
}


def run():
    if os.name!='nt':
        raise SystemExit('This reference comparison needs an x86-64 Windows host')
    result={'hashes':CHECKS,'runs':{}}
    with tempfile.TemporaryDirectory(dir=ROOT/'build') as d:
        path=Path(d)
        for name,digest in CHECKS.items():
            data=(ROOT/'build/sdk'/name).read_bytes()
            if hashlib.sha256(data).hexdigest()!=digest:
                raise ValueError(f'Unexpected fixture {name}, review source and NASM version')
            (path/name).write_bytes(data)
        old=ctypes.windll.kernel32.SetErrorMode(0x8003)
        try:
            for name in ('hello.exe','calc.exe'):
                p=subprocess.run([str(path/name)],cwd=path,timeout=10,capture_output=True,
                                 stdin=subprocess.DEVNULL,creationflags=subprocess.CREATE_NO_WINDOW)
                print(name,p.returncode,p.stdout,p.stderr)
                result['runs'][name]=dict(exit_code=p.returncode,output=p.stdout.decode('ascii'))
                assert p.returncode==0
        finally:
            ctypes.windll.kernel32.SetErrorMode(old)
    assert result['runs']['hello.exe']['output']=='Windows PE32+ WriteFile OK\n'
    assert int(result['runs']['calc.exe']['output'])==1979*347+97+3*10000*10001//2
    out=ROOT/'build/evidence'
    out.mkdir(exist_ok=True)
    (out/'windows-reference.json').write_text(json.dumps(result,indent=2)+'\n',newline='\n')
    print('PASS Windows x64, identical PE and external DLL samples')


if __name__=='__main__':
    run()
