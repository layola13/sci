# Redis ASM：拆分哈希和探槽成本

使用上一轮钉版的离线诊断物料：G3 7e63f7d4、SA af95487a…、默认 ASM，复用 ../exec-split 既有 base 和 A-common，不改后端、应用或产品配置。本轮把两处函数切换拆为四个控制：原 ASM、仅 LLVM 哈希、仅 LLVM 探槽、两者同时换；每轮再跑一份相同 ELF 的 A/A。INCR 原值解析全部留在 ASM。

10 轮交错，每臂 65,536 条，CPU 1，使用夹具记录的线程 CPU，一共 200 臂 / 13,107,200 条已逐批比对的正式回复；结束时读回每个键核验终值。无网络和 AOF，不代表吞吐或尾延迟。只允许既有同名调用/跳转和对应具名函数指针变化；重建的合并变化与既有合并臂的相关分节逐字节相同。脚本核验两个输入 ELF 的 SHA。

同轮相减后取中位，单位 ns/条（仅换单项对原 ASM；两项不应直接相加）：

| 命令与键形状 | A/A | 只换哈希 | 只换探槽 | 同时换 |
|---|---:|---:|---:|---:|
| GET 单键 | 1.52 | 25.38 | 44.30 | 67.79 |
| GET 128 键 | 1.67 | 25.19 | 51.49 | 68.65 |
| INCR 单键 | -0.96 | 22.18 | 48.36 | 66.93 |
| INCR 128 键 | 2.95 | 29.75 | 52.00 | 67.93 |

将两种切换顺序逐轮平均后再取中位，哈希分别贡献 24.57、21.67、22.34、21.04 ns，探槽分别贡献 44.54、48.39、45.78、47.08 ns。多键 INCR 最不稳定：同 ELF 的 A/A 单轮差值范围为 -115.38 到 +259.66 ns，未剔除。优先定位探槽和比较；还不能从整体换臂确定寄存器、栈帧、指令选择或调用边各占多少。没有改变 80% 的验收范围。

复查：准备 ../exec-split 所述物料并满足其动态库依赖（本次 ICU 74）。以 `python3 -B run.py BASE A-common OUTPUT_DIR` 运行，OUTPUT_DIR 预先在工作盘创建，A-common 旁须有既有的 activation.json。原始数据、指纹和复查脚本见下方。

<details>
<summary>rows.csv</summary>

```csv
round,order,command,shape,arm,ns_per_reply,verified_replies
0,0,GET,matched,old,172.55255126953125,65536
0,1,GET,matched,old-again,177.03689575195312,65536
0,2,GET,matched,both,117.13047790527344,65536
0,3,GET,matched,hash,153.13392639160156,65536
0,4,GET,matched,probe,153.05677795410156,65536
0,0,GET,mixed128,old-again,215.16859436035156,65536
0,1,GET,mixed128,both,139.68411254882812,65536
0,2,GET,mixed128,hash,173.0543975830078,65536
0,3,GET,mixed128,probe,145.78826904296875,65536
0,4,GET,mixed128,old,211.49798583984375,65536
0,0,INCR,matched,both,203.71131896972656,65536
0,1,INCR,matched,hash,238.59371948242188,65536
0,2,INCR,matched,probe,234.71910095214844,65536
0,3,INCR,matched,old,271.89356994628906,65536
0,4,INCR,matched,old-again,266.38307189941406,65536
0,0,INCR,mixed128,hash,256.9405059814453,65536
0,1,INCR,mixed128,probe,223.97593688964844,65536
0,2,INCR,mixed128,old,278.5900573730469,65536
0,3,INCR,mixed128,old-again,275.88433837890625,65536
0,4,INCR,mixed128,both,203.82745361328125,65536
1,0,INCR,mixed128,old-again,284.40052795410156,65536
1,1,INCR,mixed128,both,215.60888671875,65536
1,2,INCR,mixed128,hash,242.35142517089844,65536
1,3,INCR,mixed128,probe,229.75430297851562,65536
1,4,INCR,mixed128,old,279.14585876464844,65536
1,0,INCR,matched,both,213.283935546875,65536
1,1,INCR,matched,hash,263.29881286621094,65536
1,2,INCR,matched,probe,236.41151428222656,65536
1,3,INCR,matched,old,272.90794372558594,65536
1,4,INCR,matched,old-again,273.44984436035156,65536
1,0,GET,mixed128,hash,187.86306762695312,65536
1,1,GET,mixed128,probe,144.54742431640625,65536
1,2,GET,mixed128,old,187.84349060058594,65536
1,3,GET,mixed128,old-again,186.33811950683594,65536
1,4,GET,mixed128,both,121.10794067382812,65536
1,0,GET,matched,probe,125.02183532714844,65536
1,1,GET,matched,old,178.14907836914062,65536
1,2,GET,matched,old-again,169.31578063964844,65536
1,3,GET,matched,both,104.95268249511719,65536
1,4,GET,matched,hash,147.73208618164062,65536
2,0,GET,matched,both,99.09010314941406,65536
2,1,GET,matched,hash,143.13250732421875,65536
2,2,GET,matched,probe,125.0771484375,65536
2,3,GET,matched,old,171.86871337890625,65536
2,4,GET,matched,old-again,163.84654235839844,65536
2,0,GET,mixed128,hash,160.36190795898438,65536
2,1,GET,mixed128,probe,133.0429229736328,65536
2,2,GET,mixed128,old,178.70030212402344,65536
2,3,GET,mixed128,old-again,176.86529541015625,65536
2,4,GET,mixed128,both,116.71360778808594,65536
2,0,INCR,matched,probe,220.7594757080078,65536
2,1,INCR,matched,old,298.7504425048828,65536
2,2,INCR,matched,old-again,266.2525634765625,65536
2,3,INCR,matched,both,209.3385772705078,65536
2,4,INCR,matched,hash,287.13438415527344,65536
2,0,INCR,mixed128,old,317.92457580566406,65536
2,1,INCR,mixed128,old-again,278.31956481933594,65536
2,2,INCR,mixed128,both,999.3428802490234,65536
2,3,INCR,mixed128,hash,247.26121520996094,65536
2,4,INCR,mixed128,probe,219.73976135253906,65536
3,0,INCR,mixed128,hash,244.17588806152344,65536
3,1,INCR,mixed128,probe,223.28932189941406,65536
3,2,INCR,mixed128,old,266.8734436035156,65536
3,3,INCR,mixed128,old-again,382.2572479248047,65536
3,4,INCR,mixed128,both,256.89756774902344,65536
3,0,INCR,matched,probe,225.43331909179688,65536
3,1,INCR,matched,old,280.4110107421875,65536
3,2,INCR,matched,old-again,287.3081359863281,65536
3,3,INCR,matched,both,221.3258056640625,65536
3,4,INCR,matched,hash,245.90391540527344,65536
3,0,GET,mixed128,old,183.1294708251953,65536
3,1,GET,mixed128,old-again,184.29055786132812,65536
3,2,GET,mixed128,both,119.69532775878906,65536
3,3,GET,mixed128,hash,163.29977416992188,65536
3,4,GET,mixed128,probe,136.7786407470703,65536
3,0,GET,matched,old-again,162.1031036376953,65536
3,1,GET,matched,both,98.02833557128906,65536
3,2,GET,matched,hash,140.67356872558594,65536
3,3,GET,matched,probe,121.33320617675781,65536
3,4,GET,matched,old,161.24180603027344,65536
4,0,GET,matched,probe,118.31953430175781,65536
4,1,GET,matched,old,159.51304626464844,65536
4,2,GET,matched,old-again,163.58860778808594,65536
4,3,GET,matched,both,103.00413513183594,65536
4,4,GET,matched,hash,151.33041381835938,65536
4,0,GET,mixed128,old,211.68228149414062,65536
4,1,GET,mixed128,old-again,206.3773956298828,65536
4,2,GET,mixed128,both,134.68246459960938,65536
4,3,GET,mixed128,hash,170.71221923828125,65536
4,4,GET,mixed128,probe,146.47900390625,65536
4,0,INCR,matched,old-again,282.66578674316406,65536
4,1,INCR,matched,both,227.91603088378906,65536
4,2,INCR,matched,hash,338.7507781982422,65536
4,3,INCR,matched,probe,223.44581604003906,65536
4,4,INCR,matched,old,275.5644836425781,65536
4,0,INCR,mixed128,both,198.400390625,65536
4,1,INCR,mixed128,hash,251.7088165283203,65536
4,2,INCR,mixed128,probe,223.02511596679688,65536
4,3,INCR,mixed128,old,268.1580047607422,65536
4,4,INCR,mixed128,old-again,264.96128845214844,65536
5,0,INCR,mixed128,probe,216.82252502441406,65536
5,1,INCR,mixed128,hash,240.58322143554688,65536
5,2,INCR,mixed128,both,197.04339599609375,65536
5,3,INCR,mixed128,old-again,265.18775939941406,65536
5,4,INCR,mixed128,old,263.14996337890625,65536
5,0,INCR,matched,old,262.4517517089844,65536
5,1,INCR,matched,probe,221.47633361816406,65536
5,2,INCR,matched,hash,248.7675018310547,65536
5,3,INCR,matched,both,196.76942443847656,65536
5,4,INCR,matched,old-again,266.1912841796875,65536
5,0,GET,mixed128,old-again,185.32740783691406,65536
5,1,GET,mixed128,old,183.05810546875,65536
5,2,GET,mixed128,probe,134.97909545898438,65536
5,3,GET,mixed128,hash,161.14801025390625,65536
5,4,GET,mixed128,both,114.73924255371094,65536
5,0,GET,matched,both,95.49543762207031,65536
5,1,GET,matched,old-again,160.04330444335938,65536
5,2,GET,matched,old,163.70840454101562,65536
5,3,GET,matched,probe,120.92449951171875,65536
5,4,GET,matched,hash,141.36338806152344,65536
6,0,GET,matched,old,161.48435974121094,65536
6,1,GET,matched,probe,119.64260864257812,65536
6,2,GET,matched,hash,141.60513305664062,65536
6,3,GET,matched,both,96.95602416992188,65536
6,4,GET,matched,old-again,159.20755004882812,65536
6,0,GET,mixed128,old-again,186.30618286132812,65536
6,1,GET,mixed128,old,182.13143920898438,65536
6,2,GET,mixed128,probe,135.1039276123047,65536
6,3,GET,mixed128,hash,153.6699981689453,65536
6,4,GET,mixed128,both,113.15762329101562,65536
6,0,INCR,matched,both,199.27113342285156,65536
6,1,INCR,matched,old-again,262.2113800048828,65536
6,2,INCR,matched,old,260.6974639892578,65536
6,3,INCR,matched,probe,242.60693359375,65536
6,4,INCR,matched,hash,244.49649047851562,65536
6,0,INCR,mixed128,hash,253.70724487304688,65536
6,1,INCR,mixed128,both,198.43722534179688,65536
6,2,INCR,mixed128,old-again,296.1567077636719,65536
6,3,INCR,mixed128,old,482.46092224121094,65536
6,4,INCR,mixed128,probe,323.8828125,65536
7,0,INCR,mixed128,old-again,289.27455139160156,65536
7,1,INCR,mixed128,old,279.7245635986328,65536
7,2,INCR,mixed128,probe,236.00213623046875,65536
7,3,INCR,mixed128,hash,264.73817443847656,65536
7,4,INCR,mixed128,both,222.70787048339844,65536
7,0,INCR,matched,both,210.5389404296875,65536
7,1,INCR,matched,old-again,292.3441467285156,65536
7,2,INCR,matched,old,303.4782257080078,65536
7,3,INCR,matched,probe,255.1115264892578,65536
7,4,INCR,matched,hash,254.14170837402344,65536
7,0,GET,mixed128,hash,194.52578735351562,65536
7,1,GET,mixed128,both,217.37890625,65536
7,2,GET,mixed128,old-again,192.70010375976562,65536
7,3,GET,mixed128,old,194.72625732421875,65536
7,4,GET,mixed128,probe,139.8304901123047,65536
7,0,GET,matched,probe,123.94296264648438,65536
7,1,GET,matched,hash,147.1866912841797,65536
7,2,GET,matched,both,107.37434387207031,65536
7,3,GET,matched,old-again,178.80389404296875,65536
7,4,GET,matched,old,175.60626220703125,65536
8,0,GET,matched,both,111.11050415039062,65536
8,1,GET,matched,old-again,177.7196807861328,65536
8,2,GET,matched,old,178.47946166992188,65536
8,3,GET,matched,probe,132.67234802246094,65536
8,4,GET,matched,hash,148.71987915039062,65536
8,0,GET,mixed128,hash,174.5723114013672,65536
8,1,GET,mixed128,both,136.60992431640625,65536
8,2,GET,mixed128,old-again,208.4412384033203,65536
8,3,GET,mixed128,old,218.4445037841797,65536
8,4,GET,mixed128,probe,144.84815979003906,65536
8,0,INCR,matched,probe,223.9661407470703,65536
8,1,INCR,matched,hash,244.1598358154297,65536
8,2,INCR,matched,both,201.3682098388672,65536
8,3,INCR,matched,old-again,273.6943359375,65536
8,4,INCR,matched,old,272.3107604980469,65536
8,0,INCR,mixed128,old,529.1783752441406,65536
8,1,INCR,mixed128,probe,217.97015380859375,65536
8,2,INCR,mixed128,hash,245.38755798339844,65536
8,3,INCR,mixed128,both,206.3936767578125,65536
8,4,INCR,mixed128,old-again,269.5218811035156,65536
9,0,INCR,mixed128,hash,246.589599609375,65536
9,1,INCR,mixed128,both,197.90391540527344,65536
9,2,INCR,mixed128,old-again,271.77882385253906,65536
9,3,INCR,mixed128,old,323.9048156738281,65536
9,4,INCR,mixed128,probe,266.2134552001953,65536
9,0,INCR,matched,probe,240.49566650390625,65536
9,1,INCR,matched,hash,284.6036376953125,65536
9,2,INCR,matched,both,225.13150024414062,65536
9,3,INCR,matched,old-again,455.40936279296875,65536
9,4,INCR,matched,old,502.1980285644531,65536
9,0,GET,mixed128,old,324.7405548095703,65536
9,1,GET,mixed128,probe,147.4000244140625,65536
9,2,GET,mixed128,hash,195.53176879882812,65536
9,3,GET,mixed128,both,138.43942260742188,65536
9,4,GET,mixed128,old-again,192.30950927734375,65536
9,0,GET,matched,old-again,175.11463928222656,65536
9,1,GET,matched,old,235.47935485839844,65536
9,2,GET,matched,probe,121.54728698730469,65536
9,3,GET,matched,hash,142.26864624023438,65536
9,4,GET,matched,both,96.34538269042969,65536
```

</details>

<details>
<summary>activation.json</summary>

```json
{
  "patches": {
    "sla__view_hash": 7,
    "sla__store_find_slot_view__sret": 6
  },
  "sha256": {
    "old": "f25edc7791ea2c9ca6ac4e84700ea5ea6c2d076b833b806b4424b1a0f65d5b5f",
    "old-again": "f25edc7791ea2c9ca6ac4e84700ea5ea6c2d076b833b806b4424b1a0f65d5b5f",
    "both": "fc3d7de9a38b4668adef9ba32f2f598d76317fa166416b274d8bf365c7d84bdb",
    "hash": "ad539aae51d4b1c2ea424aaccd24e058f339e2927ea4e07c6b15de12a06e5199",
    "probe": "24e0500499694d8a82f21f8858e72a5a499072d03f749d99590ff4f14ccb7bf5"
  }
}
```

</details>

<details>
<summary>run.py</summary>

```python
import csv, hashlib, itertools, json, os, re, statistics, struct, subprocess, sys
from pathlib import Path

old,new,out=map(Path,sys.argv[1:])
def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()
meta=json.loads((new.parent/'activation.json').read_text())
assert sha(old)==meta['elf_sha256']['old'] and sha(new)==meta['elf_sha256']['shared']
def sec(data):
    offset=struct.unpack_from('<Q',data,40)[0]
    size,count,namesidx=struct.unpack_from('<HHH',data,58)
    h=[struct.unpack_from('<IIQQQQIIQQ',data,offset+i*size) for i in range(count)]
    names=data[h[namesidx][4]:h[namesidx][4]+h[namesidx][5]]
    return {names[x[0]:].split(b'\0',1)[0].decode(): (x[3],x[4],x[5]) for x in h if x[5] and x[1]!=8}
a,b=old.read_bytes(),new.read_bytes()
s=sec(a)
assert s==sec(b)
names=['sla__view_hash','sla__store_find_slot_view__sret']
sy={f[0]:int(f[2],16) for line in subprocess.check_output(['nm','-P',old],text=True).splitlines() if len(f:=line.split())>=3 and f[0].startswith(('sadiag_','SLA_FNPTR_VT_')) and re.fullmatch('[0-9a-fA-F]+',f[2])}
old_targets={sy['sadiag_a_'+n]:n for n in names}
textaddr,textoff,_=s['.text']
roaddr,rooff,_=s['.rodata']
patches={n:[] for n in names}
for line in subprocess.check_output(['objdump','-dw','-j','.text',old],text=True).splitlines():
    m=re.match(r'^\s*([0-9a-f]+):\s+((?:[0-9a-f]{2}\s+)+)',line)
    if not m: continue
    pc=int(m[1],16)
    op=bytes.fromhex(m[2])
    if len(op)!=5 or op[0] not in (232,233): continue
    n=old_targets.get(pc+5+int.from_bytes(op[1:],'little',signed=True))
    if n is None: continue
    off=textoff+pc-textaddr+1
    value=b[off:off+4]
    if a[off:off+4]==value: continue
    assert pc+5+int.from_bytes(value,'little',signed=True)==sy['sadiag_l_'+n]
    patches[n].append((off,value))
for n in names:
    vaddr=sy.get('SLA_FNPTR_VT_'+n.removeprefix('sla__'))
    if vaddr is None: continue
    off=rooff+vaddr-roaddr
    if a[off:off+8]!=b[off:off+8]:
        assert int.from_bytes(a[off:off+8],'little')==sy['sadiag_a_'+n]
        assert int.from_bytes(b[off:off+8],'little')==sy['sadiag_l_'+n]
        patches[n].append((off,b[off:off+8]))
assert all(patches.values())
def apply(targets):
    result=bytearray(a)
    for n in targets:
        for off,val in patches[n]: result[off:off+len(val)]=val
    return result
joint=apply(names)
for section in ('.text','.rodata','.data','.data.rel.ro','.got','.eh_frame'):
    _,off,n=s[section]
    assert joint[off:off+n]==b[off:off+n],section
by={'old':old,'old-again':old,'both':new}
for tag,n in zip(('hash','probe'),names):
    p=out/tag
    p.write_bytes(apply([n]));p.chmod(0o700)
    by[tag]=p
(out/'activation.json').write_text(json.dumps({'patches':{n:len(i) for n,i in patches.items()},'sha256':{k:sha(p) for k,p in by.items()}},indent=2))
def run(tag,cmd,shape,n):
    p=subprocess.run(['taskset','-c','1',by[tag].resolve(),'A',cmd,shape,str(n)],capture_output=True,text=True,check=True,timeout=10)
    fs=p.stdout.strip().split(',')
    assert fs[:4]==['A',cmd,shape,str(n)] and int(fs[5])==(128 if shape=='mixed128' else 1),p.stdout
    return int(fs[4])/n
cells=list(itertools.product(['GET','INCR'],['matched','mixed128']))
for (cmd,shape),tag in itertools.product(cells,by):
    run(tag,cmd,shape,1024)
orders=list(by)
rows={}
with (out/'rows.csv').open('w') as file:
    w=csv.writer(file);w.writerow(['round','order','command','shape','arm','ns_per_reply','verified_replies'])
    for r in range(10):
        for z,(cmd,shape) in enumerate(cells[::1 if r%2==0 else -1]):
            rotation=(r+z)%5
            order=orders[rotation:]+orders[:rotation]
            if r>=5: order=order[::-1]
            for i,tag in enumerate(order):
                dt=run(tag,cmd,shape,65536)
                w.writerow([r,i,cmd,shape,tag,dt,65536]);file.flush()
                rows[r,cmd,shape,tag]=dt
for cmd,shape in cells:
    print(cmd,shape,'paired median savings (ns):', {tag:round(statistics.median(rows[r,cmd,shape,'old']-rows[r,cmd,shape,tag] for r in range(10)),2) for tag in orders[1:]})
print('PASS',len(rows),len(rows)*65536,'verified replies')
```

</details>

