"""Disposable, reproducible MyVolume seed. Never update a running data disk."""
import hashlib
import os
from pathlib import Path
import tempfile
import zipfile

from myfs import publish_new
from sdk import make_sdk
from volume import build_volume, inspect_volume

ROOT=Path(__file__).resolve().parents[1]
BUILD=ROOT/'build'


def data_args(disk):
    name=str(Path(disk).resolve()).replace(',',',,')
    return ['-drive', f'file={name},format=raw,if=ide,index=1,media=disk']


def build_seed(output=BUILD, size=64, gpt=True):
    """Emit the distribution media only, never the persistent data.img."""
    output=Path(output)
    output.mkdir(exist_ok=True,parents=True)
    with tempfile.TemporaryDirectory(dir=output) as temp:
        work=Path(temp)
        programs=make_sdk(work/'sdk')
        disk=build_volume(work/'user.img', programs, mib=size, gpt=gpt)
        files=inspect_volume(disk)
        assert all(files['/bin/'+p.name]==p.read_bytes() for p in programs.iterdir())
        archive=work/'user.img.zip'
        info=zipfile.ZipInfo('user.img',date_time=(2026,1,1,0,0,0))
        info.compress_type=zipfile.ZIP_DEFLATED
        info.create_system=3
        info.external_attr=0o100644 << 16
        sha=hashlib.sha256()
        with zipfile.ZipFile(archive,'x') as out, out.open(info,'w') as stream, disk.open('rb') as src:
            while buf:=src.read(1024*1024):
                sha.update(buf)
                stream.write(buf)
        (work/'user.img.sha256').write_text(sha.hexdigest()+'  user.img\n',encoding='ascii',newline='\n')
        (output/'sdk').mkdir(exist_ok=True)
        for file in programs.iterdir():
            os.replace(file,output/'sdk'/file.name)
        for name in ('user.img','user.img.zip','user.img.sha256'):
            os.replace(work/name,output/name)
        print(f'MyVolume {size} MiB, {len(files)} files, SHA-256 {sha.hexdigest()}')
    return output/'user.img'


def prepare_data(path,source=BUILD):
    """Only initialize a previously absent persistent disk."""
    path=Path(path).resolve()
    source=Path(source).resolve()
    if path in {(source/name) for name in ('user.img','myos.img','disk.img')}:
        raise ValueError('Choose a separate writable file for your data disk')
    if path.exists():
        if not path.is_file():
            raise ValueError('Data disk must be a regular image file')
        return path
    path.parent.mkdir(parents=True,exist_ok=True)
    if not (source/'user.img.zip').is_file():
        build_seed(source)
    with tempfile.TemporaryDirectory(dir=path.parent) as temp:
        tmp=Path(temp)/'seed.img'
        sha=hashlib.sha256()
        with zipfile.ZipFile(source/'user.img.zip') as archive:
            item=archive.getinfo('user.img')
            if not 4*1024**2 <= item.file_size <= 1024**3:
                raise ValueError('Unexpected size of the distribution disk')
            with archive.open(item) as src, tmp.open('xb') as dst:
                while buf:=src.read(1024*1024):
                    sha.update(buf)
                    dst.write(buf)
        if sha.hexdigest()!=(source/'user.img.sha256').read_text(encoding='ascii').split()[0]:
            raise ValueError('Incorrect distribution disk checksum')
        inspect_volume(tmp)
        publish_new(tmp,path)
    return path


if __name__=='__main__':
    build_seed()
