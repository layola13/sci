# Redis：探槽主体与键比较的独立离线归因

复用上一轮钉版的真实产品函数和同一离线夹具（../lookup-isolate），保持哈希、外层存储查找、旧整数解析和响应生成全部为原 ASM。在存储查找的唯一指定探槽调用点，比较原 ASM 与 LLVM 探槽主体；在各探槽主体的唯一指定键比较调用点，分别使用 ASM 与 LLVM 的 `view_eq_vec`。两侧探槽主体仍各自使用本侧的下游（包括混合哈希索引等）；不能把主体收益细分到某条发射规则。A/A 来自同一原版 ELF。仅对同一已核验钉版 ELF 的三个明确调用现场作离线变体，逐字节验证只有相对调用目标的字节能变。未修改生产代码或配置。

CPU 1、夹具自有线程 CPU；GET / INCR 各跑单键、128 键，10 轮交错，每臂 65,536 条。200 个窗口共 13,107,200 条已核对完整回包，逐键核对终值。只涵盖普通已存在键，不证明整机吞吐变化、其他键长度、miss、TTL 或 AOF。

每轮对原 ASM 相减后取中位，单位 ns/条；独立臂不应直接加和。

| 命令与形状 | A/A | 只换键比较 | 只换探槽主体（保留 ASM 比较） | 两者都换 |
|---|---:|---:|---:|---:|
| GET 单键 | 0.74 | 23.95 | 10.57 | 31.37 |
| GET 128 键 | -1.82 | 32.09 | 15.01 | 36.57 |
| INCR 单键 | 8.06 | 32.56 | 19.66 | 39.04 |
| INCR 128 键 | 2.59 | 20.36 | 14.02 | 39.64 |

四格中位都优先指向键比较，值得先对照两侧机器码，再设计仅覆盖该差异的候选。还不能把归因直接判给栈访问。下一步选规则前，需要不同键长和独立重复，而不是把离线归因当成已经修好。

复查：沿用 ../lookup-isolate 的两个钉版输入和动态库；OUTPUT_DIR 在工作盘预先创建。将附录保存为 `run.py`，运行 `python3 -B run.py BASE A-common OUTPUT_DIR`。

<details>
<summary>rows.csv</summary>

```csv
round,order,command,shape,arm,ns_per_reply,verified_replies
0,0,GET,matched,old,166.5558319091797,65536
0,1,GET,matched,old-again,163.8314208984375,65536
0,2,GET,matched,eq,147.10523986816406,65536
0,3,GET,matched,body,151.72024536132812,65536
0,4,GET,matched,both,135.3585205078125,65536
0,0,GET,mixed128,old-again,188.7903289794922,65536
0,1,GET,mixed128,eq,163.59164428710938,65536
0,2,GET,mixed128,body,172.6399688720703,65536
0,3,GET,mixed128,both,141.50762939453125,65536
0,4,GET,mixed128,old,176.6985626220703,65536
0,0,INCR,matched,eq,234.46559143066406,65536
0,1,INCR,matched,body,250.00759887695312,65536
0,2,INCR,matched,both,236.96165466308594,65536
0,3,INCR,matched,old,281.52532958984375,65536
0,4,INCR,matched,old-again,268.02935791015625,65536
0,0,INCR,mixed128,body,267.59886169433594,65536
0,1,INCR,mixed128,both,224.0848846435547,65536
0,2,INCR,mixed128,old,290.8381652832031,65536
0,3,INCR,mixed128,old-again,269.59295654296875,65536
0,4,INCR,mixed128,eq,256.38916015625,65536
1,0,INCR,mixed128,old-again,261.89002990722656,65536
1,1,INCR,mixed128,eq,251.9662322998047,65536
1,2,INCR,mixed128,body,255.17640686035156,65536
1,3,INCR,mixed128,both,232.32296752929688,65536
1,4,INCR,mixed128,old,271.9988555908203,65536
1,0,INCR,matched,eq,239.1165008544922,65536
1,1,INCR,matched,body,260.6558837890625,65536
1,2,INCR,matched,both,242.51417541503906,65536
1,3,INCR,matched,old,279.03428649902344,65536
1,4,INCR,matched,old-again,267.88140869140625,65536
1,0,GET,mixed128,body,170.59820556640625,65536
1,1,GET,mixed128,both,162.25148010253906,65536
1,2,GET,mixed128,old,183.87567138671875,65536
1,3,GET,mixed128,old-again,191.24163818359375,65536
1,4,GET,mixed128,eq,156.83265686035156,65536
1,0,GET,matched,both,129.82861328125,65536
1,1,GET,matched,old,173.6112518310547,65536
1,2,GET,matched,old-again,170.91192626953125,65536
1,3,GET,matched,eq,150.8643341064453,65536
1,4,GET,matched,body,162.92050170898438,65536
2,0,GET,matched,eq,139.21038818359375,65536
2,1,GET,matched,body,181.41213989257812,65536
2,2,GET,matched,both,142.03561401367188,65536
2,3,GET,matched,old,186.57162475585938,65536
2,4,GET,matched,old-again,187.79183959960938,65536
2,0,GET,mixed128,body,175.27447509765625,65536
2,1,GET,mixed128,both,207.6903076171875,65536
2,2,GET,mixed128,old,223.2703857421875,65536
2,3,GET,mixed128,old-again,209.88397216796875,65536
2,4,GET,mixed128,eq,160.9129638671875,65536
2,0,INCR,matched,both,255.13973999023438,65536
2,1,INCR,matched,old,285.84205627441406,65536
2,2,INCR,matched,old-again,265.0691680908203,65536
2,3,INCR,matched,eq,247.71051025390625,65536
2,4,INCR,matched,body,258.363525390625,65536
2,0,INCR,mixed128,old,273.68882751464844,65536
2,1,INCR,mixed128,old-again,265.89378356933594,65536
2,2,INCR,mixed128,eq,242.95980834960938,65536
2,3,INCR,mixed128,body,261.62428283691406,65536
2,4,INCR,mixed128,both,224.38348388671875,65536
3,0,INCR,mixed128,body,251.96119689941406,65536
3,1,INCR,mixed128,both,227.38720703125,65536
3,2,INCR,mixed128,old,266.9814910888672,65536
3,3,INCR,mixed128,old-again,279.52789306640625,65536
3,4,INCR,mixed128,eq,247.10276794433594,65536
3,0,INCR,matched,both,233.9622344970703,65536
3,1,INCR,matched,old,284.6135711669922,65536
3,2,INCR,matched,old-again,264.9755096435547,65536
3,3,INCR,matched,eq,238.8394317626953,65536
3,4,INCR,matched,body,254.52833557128906,65536
3,0,GET,mixed128,old,184.4922637939453,65536
3,1,GET,mixed128,old-again,187.93519592285156,65536
3,2,GET,mixed128,eq,157.8983154296875,65536
3,3,GET,mixed128,body,169.95870971679688,65536
3,4,GET,mixed128,both,148.74234008789062,65536
3,0,GET,matched,old-again,170.0433349609375,65536
3,1,GET,matched,eq,138.38531494140625,65536
3,2,GET,matched,body,153.14981079101562,65536
3,3,GET,matched,both,132.2455291748047,65536
3,4,GET,matched,old,163.6000518798828,65536
4,0,GET,matched,both,154.1140899658203,65536
4,1,GET,matched,old,177.880126953125,65536
4,2,GET,matched,old-again,167.55032348632812,65536
4,3,GET,matched,eq,136.1815948486328,65536
4,4,GET,matched,body,162.86807250976562,65536
4,0,GET,mixed128,old,209.58705139160156,65536
4,1,GET,mixed128,old-again,197.416259765625,65536
4,2,GET,mixed128,eq,165.7420654296875,65536
4,3,GET,mixed128,body,192.39492797851562,65536
4,4,GET,mixed128,both,157.22630310058594,65536
4,0,INCR,matched,old-again,274.4246520996094,65536
4,1,INCR,matched,eq,255.99183654785156,65536
4,2,INCR,matched,body,266.0794372558594,65536
4,3,INCR,matched,both,245.91477966308594,65536
4,4,INCR,matched,old,278.3813171386719,65536
4,0,INCR,mixed128,eq,275.51329040527344,65536
4,1,INCR,mixed128,body,266.06370544433594,65536
4,2,INCR,mixed128,both,242.98484802246094,65536
4,3,INCR,mixed128,old,290.83067321777344,65536
4,4,INCR,mixed128,old-again,277.3323974609375,65536
5,0,INCR,mixed128,both,255.22683715820312,65536
5,1,INCR,mixed128,body,277.3466033935547,65536
5,2,INCR,mixed128,eq,263.66847229003906,65536
5,3,INCR,mixed128,old-again,286.5945129394531,65536
5,4,INCR,mixed128,old,284.3607940673828,65536
5,0,INCR,matched,old,282.5316162109375,65536
5,1,INCR,matched,both,242.70933532714844,65536
5,2,INCR,matched,body,282.2774963378906,65536
5,3,INCR,matched,eq,266.6343078613281,65536
5,4,INCR,matched,old-again,288.885498046875,65536
5,0,GET,mixed128,old-again,189.22494506835938,65536
5,1,GET,mixed128,old,196.6478271484375,65536
5,2,GET,mixed128,both,153.3594970703125,65536
5,3,GET,mixed128,body,170.5872039794922,65536
5,4,GET,mixed128,eq,162.6668243408203,65536
5,0,GET,matched,eq,137.2725067138672,65536
5,1,GET,matched,old-again,176.51197814941406,65536
5,2,GET,matched,old,174.2671356201172,65536
5,3,GET,matched,both,141.8844757080078,65536
5,4,GET,matched,body,162.71939086914062,65536
6,0,GET,matched,old,169.43359375,65536
6,1,GET,matched,both,138.14785766601562,65536
6,2,GET,matched,body,154.76507568359375,65536
6,3,GET,matched,eq,157.34474182128906,65536
6,4,GET,matched,old-again,175.72622680664062,65536
6,0,GET,mixed128,old-again,191.80812072753906,65536
6,1,GET,mixed128,old,205.0106964111328,65536
6,2,GET,mixed128,both,161.43955993652344,65536
6,3,GET,mixed128,body,189.51988220214844,65536
6,4,GET,mixed128,eq,166.71746826171875,65536
6,0,INCR,matched,eq,250.40415954589844,65536
6,1,INCR,matched,old-again,279.72120666503906,65536
6,2,INCR,matched,old,277.3858947753906,65536
6,3,INCR,matched,both,242.7055206298828,65536
6,4,INCR,matched,body,256.4464569091797,65536
6,0,INCR,mixed128,body,273.2030487060547,65536
6,1,INCR,mixed128,eq,266.7757873535156,65536
6,2,INCR,mixed128,old-again,288.5807800292969,65536
6,3,INCR,mixed128,old,289.67218017578125,65536
6,4,INCR,mixed128,both,257.48023986816406,65536
7,0,INCR,mixed128,old-again,291.7789001464844,65536
7,1,INCR,mixed128,old,286.2410430908203,65536
7,2,INCR,mixed128,both,306.9449920654297,65536
7,3,INCR,mixed128,body,279.63624572753906,65536
7,4,INCR,mixed128,eq,270.08746337890625,65536
7,0,INCR,matched,eq,252.22471618652344,65536
7,1,INCR,matched,old-again,281.4700164794922,65536
7,2,INCR,matched,old,295.00160217285156,65536
7,3,INCR,matched,both,244.7721710205078,65536
7,4,INCR,matched,body,270.6941223144531,65536
7,0,GET,mixed128,body,191.24880981445312,65536
7,1,GET,mixed128,eq,168.37733459472656,65536
7,2,GET,mixed128,old-again,199.45741271972656,65536
7,3,GET,mixed128,old,199.26258850097656,65536
7,4,GET,mixed128,both,161.86668395996094,65536
7,0,GET,matched,both,159.19287109375,65536
7,1,GET,matched,body,169.07357788085938,65536
7,2,GET,matched,eq,169.2118682861328,65536
7,3,GET,matched,old-again,175.32247924804688,65536
7,4,GET,matched,old,178.7522430419922,65536
8,0,GET,matched,eq,151.8287353515625,65536
8,1,GET,matched,old-again,178.55484008789062,65536
8,2,GET,matched,old,176.9805145263672,65536
8,3,GET,matched,both,144.80857849121094,65536
8,4,GET,matched,body,193.09146118164062,65536
8,0,GET,mixed128,body,191.91067504882812,65536
8,1,GET,mixed128,eq,166.39122009277344,65536
8,2,GET,mixed128,old-again,244.45980834960938,65536
8,3,GET,mixed128,old,199.68218994140625,65536
8,4,GET,mixed128,both,155.47244262695312,65536
8,0,INCR,matched,both,238.32337951660156,65536
8,1,INCR,matched,body,266.35984802246094,65536
8,2,INCR,matched,eq,251.98960876464844,65536
8,3,INCR,matched,old-again,271.95729064941406,65536
8,4,INCR,matched,old,276.9234619140625,65536
8,0,INCR,mixed128,old,263.1884765625,65536
8,1,INCR,mixed128,both,225.1021728515625,65536
8,2,INCR,mixed128,body,251.75503540039062,65536
8,3,INCR,mixed128,eq,246.66661071777344,65536
8,4,INCR,mixed128,old-again,273.5863037109375,65536
9,0,INCR,mixed128,body,262.7034606933594,65536
9,1,INCR,mixed128,eq,254.0526123046875,65536
9,2,INCR,mixed128,old-again,271.62017822265625,65536
9,3,INCR,mixed128,old,275.71531677246094,65536
9,4,INCR,mixed128,both,225.7316131591797,65536
9,0,INCR,matched,both,225.72535705566406,65536
9,1,INCR,matched,body,261.5906524658203,65536
9,2,INCR,matched,eq,249.2607879638672,65536
9,3,INCR,matched,old-again,281.42950439453125,65536
9,4,INCR,matched,old,265.20289611816406,65536
9,0,GET,mixed128,old,181.84092712402344,65536
9,1,GET,mixed128,both,150.18875122070312,65536
9,2,GET,mixed128,body,166.35638427734375,65536
9,3,GET,mixed128,eq,160.18984985351562,65536
9,4,GET,mixed128,old-again,194.9087371826172,65536
9,0,GET,matched,old-again,161.12767028808594,65536
9,1,GET,matched,old,165.34596252441406,65536
9,2,GET,matched,both,133.9520263671875,65536
9,3,GET,matched,body,161.40472412109375,65536
9,4,GET,matched,eq,145.47119140625,65536
```

</details>

<details>
<summary>activation.json</summary>

```json
{
  "paths": {
    "old": "ASM probe + ASM comparison",
    "eq": "ASM probe + LLVM comparison",
    "body": "LLVM probe + ASM comparison",
    "both": "LLVM probe + LLVM comparison"
  },
  "checked_rel32_offsets": {
    "probe_entry": 642106,
    "cmp_in_A": 638257,
    "cmp_in_L": 1454046
  },
  "sha256": {
    "old": "f25edc7791ea2c9ca6ac4e84700ea5ea6c2d076b833b806b4424b1a0f65d5b5f",
    "old-again": "f25edc7791ea2c9ca6ac4e84700ea5ea6c2d076b833b806b4424b1a0f65d5b5f",
    "eq": "2c47d81e85480ff9cbe0b237e3c73641be9f36b1df8073977f93a0f71b58cf99",
    "body": "490dbebbe15b8d94ffe355a33eebe61421f2f62dc900fa87c951ec488fc72a3d",
    "both": "f5dfb54014ea30019446cc3e545c35c8c3ed0f8c4b8cf2fbf28d320a9e1cf164"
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

def syms(path):
    return {f[0]:int(f[2],16) for line in subprocess.check_output(['nm','-P',path],text=True).splitlines() if len(f:=line.split())>=3 and re.fullmatch('[0-9a-fA-F]+',f[2])}
sy=syms(old)
addr, off, size=s['.text']
asm_idx=sy['sla__idx_probe_view__sret']
llvm_idx=sy['sadiag_l_sla__idx_probe_view__sret']
asm_eq=sy['sla__view_eq_vec']
llvm_eq=sy['sadiag_l_sla__view_eq_vec']
def edge(site, before, after):
    i=site-addr+off
    assert 0<=i-off<size-5 and a[i]==0xe8
    assert site+5+int.from_bytes(a[i+1:i+5],'little',signed=True)==before
    return i+1,(after-site-5).to_bytes(4,'little',signed=True)
wrapper=sy['sadiag_a_sla__store_find_slot_view__sret']
entry=edge(wrapper+0x40,asm_idx,llvm_idx)
compare_a=edge(asm_idx+0x4a5,asm_eq,llvm_eq)
compare_l=edge(llvm_idx+0x12d,llvm_eq,asm_eq)
def emit(tag, edits):
    v=bytearray(a)
    allowed=set()
    for i, data in edits:
        assert not allowed.intersection(range(i,i+len(data)))
        allowed.update(range(i,i+len(data)))
        v[i:i+len(data)]=data
    # Only editing the displacement bytes of the independently checked direct calls.
    assert all(v[i]==a[i] for i in range(len(a)) if i not in allowed)
    p=out/tag
    p.write_bytes(v); p.chmod(0o700)
    return p
by={'old':old,'old-again':old,
    'eq':emit('eq',[compare_a]),
    'body':emit('body',[entry,compare_l]),
    'both':emit('both',[entry])}
(out/'activation.json').write_text(json.dumps({'paths':{'old':'ASM probe + ASM comparison','eq':'ASM probe + LLVM comparison','body':'LLVM probe + ASM comparison','both':'LLVM probe + LLVM comparison'},'checked_rel32_offsets':{'probe_entry':entry[0],'cmp_in_A':compare_a[0],'cmp_in_L':compare_l[0]},'sha256':{k:sha(p) for k,p in by.items()}},indent=2))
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

