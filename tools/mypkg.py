"""Pack, verify and stage data-only MyOS bundles on a NEW FAT32 image. Never execute."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import tempfile
from myfs import publish_new
from userdisk import MAX_FILE, create, short_name

LIMIT = 4*1024*1024   # total binary payload
MANIFEST_LIMIT = 4*((LIMIT+2)//3)+8192


def items(files):
    if not 1<=len(files)<=15: raise ValueError('package has to contain 1..15 files')
    seen=set();total=0
    for name,b in files.items():
        key=short_name(name)
        if key in seen: raise ValueError('duplicate short name')
        total+=len(b)
        if len(b)>MAX_FILE or total>LIMIT:raise ValueError('payload size limit')
        seen.add(key)


def pack(output, files):
    items(files)
    body={'schema':'MyOS-data-1','files':[dict(name=k,size=len(v),sha256=hashlib.sha256(v).hexdigest(),
          base64=base64.b64encode(v).decode('ascii')) for k,v in sorted(files.items())]}
    out=Path(output)
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        path=Path(tmp)/'bundle'
        path.write_text(json.dumps(body,separators=(',',':'))+'\n',encoding='ascii')
        publish_new(path,out)


def verified(package):
    def nodups(pairs):
        obj={}
        for k,v in pairs:
            if k in obj: raise ValueError('duplicate manifest key')
            obj[k]=v
        return obj
    with open(package,'rb') as f:raw=f.read(MANIFEST_LIMIT+1)
    if len(raw)>MANIFEST_LIMIT:raise ValueError('manifest too large')
    try:
        body=json.loads(raw,object_pairs_hook=nodups)
    except RecursionError as exc:
        raise ValueError('manifest nesting exceeds limit') from exc
    if (not isinstance(body,dict) or set(body)!={'schema','files'} or body['schema']!='MyOS-data-1'
         or not isinstance(body['files'],list) or not 1<=len(body['files'])<=15):
        raise ValueError('invalid package header')
    files={}
    for entry in body['files']:
        if not isinstance(entry,dict) or set(entry)!={'name','size','sha256','base64'}:
            raise ValueError('invalid entry fields')
        k,z,sig,data=(entry[n] for n in ('name','size','sha256','base64'))
        if (not isinstance(k,str) or k in files or type(z) is not int or not 0<=z<=MAX_FILE
                or not isinstance(data,str) or len(data)!=4*((z+2)//3)):
            raise ValueError('invalid entry metadata')
        short_name(k)
        b=base64.b64decode(data,validate=True)
        if len(b)!=z or hashlib.sha256(b).hexdigest()!=sig:raise ValueError('file checksum mismatch')
        files[k]=b
    items(files)
    return files


if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    sub=ap.add_subparsers(dest='mode',required=True)
    packp=sub.add_parser('pack');packp.add_argument('bundle',type=Path);packp.add_argument('inputs',nargs='+')
    verify=sub.add_parser('verify');verify.add_argument('bundle',type=Path)
    stage=sub.add_parser('stage');stage.add_argument('bundle',type=Path);stage.add_argument('new_disk',type=Path)
    args=ap.parse_args()
    if args.mode=='pack':
        data={}
        for arg in args.inputs:
            name,sep,path=arg.partition('=')
            if not sep or name in data:ap.error('use unique NAME.EXT=path inputs')
            if len(data)>=15:ap.error('at most 15 files')
            with open(path,'rb') as f:data[name]=f.read(MAX_FILE+1)
            items(data)
        pack(args.bundle,data)
    elif args.mode=='verify':
        for name,value in verified(args.bundle).items(): print(name,len(value),hashlib.sha256(value).hexdigest())
    else:
        create(args.new_disk,verified(args.bundle))
        print(f'Staged verified files on {args.new_disk}. Nothing was installed or executed.')
