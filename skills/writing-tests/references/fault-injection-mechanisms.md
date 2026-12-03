# 故障注入机制深挖（崩溃/掉电、I/O 错误、OOM、复合失败）

> SKILL.md 第 3 阶段（故障注入）的展开。以 SQLite 源码级实现（test6.c crash VFS、os.c 计数器、test_malloc.c、malloc_common.tcl faultsim 层）为解剖标本，抽出任何项目可用的注入架构；SQLite 实例仅作对照例。合并自步骤 w3-fault-injection.md（机制主源）与 w1-failure-modes.md（失效类别面）。

## 1. 定位：故障注入不是可选项

- SQLite 对"可靠"的定义里明确包含四类模拟故障测试：OS 崩溃、断电（power loss）、I/O 错误、OOM——"tests that simulate operating system crashes, power losses, I/O errors, and out-of-memory errors" 写进了 "Reliable" 的定义（与 600:1 测试配比、100% branch 覆盖同句）。官方 howtocorrupt 重复同一承诺：每版本必跑模拟电源故障/I/O 错误/OOM 测试验证无损坏；TH3 的 harness 职责声明同样写明三件套（OOM、disk I/O errors、power loss during transaction commit）。
- 异常测试（Anomaly Testing）的定义：功能完好机器 + 合法输入表现正确"相对容易"；难的是对**非法输入**、**系统故障后**仍理智应对。测试设计的重心应放在失效面。
- 动机层：SQLite 的可靠性目标源自真实故障注入——工业现场工人随手 power cycle，Informix 起不来；设计目标锚定"进程被粗暴杀死后数据不坏、服务直接恢复"。**真实用户误用模式（power cycle、拔网线、磁盘满）应固化为注入用例。**

### 1.1 为什么模拟而不等真实故障

- 真实断电不可行（不可能在 CI 里拔电源）→ 全部用模拟（插入替代 VFS 模拟崩溃后文件状态）。
- 真实 malloc 几乎不会失败：Linux 默认 overcommit，malloc 基本不返回 NULL；但嵌入式设备 OOM 极常见——OOM 路径只能人为触发。
- 磁盘满难以稳定制造（要真塞满一块盘）→ 有特化注入（伪装写了 0 字节 → 上层返回"满"类错误）。
- **损坏 vs 丢持久性的区分**（影响断言写法）：sync 若只作 I/O barrier 而非真同步，掉电可能导致已提交事务回滚（违反 durable）但**文件仍一致**——测试失败要先分类：是损坏（corruption）还是只丢持久性（loss of durability）。
- 对照基线：应用崩溃 / OS 崩溃 / 断电发生在事务中途 → 断言下次访问自动回滚。这是故障注入测试要反复验证的"承诺清单"（全表见 `failure-modes.md` 第 2 节）。

## 2. 崩溃/掉电模拟（crash VFS，src/test6.c）

### 2.1 总体模型：写先进内存日志，sync 时刻统一裁决

把"掉电"建模为"sync 时刻对写日志做随机裁决"。文件头方法注释原文：

```c
**   This layer is implemented as a wrapper around the "real"
**   sqlite3_file object for the host system. Each time data is
**   written to the file object, instead of being written to the
**   underlying file, the write operation is stored in an in-memory
**   structure (type WriteBuffer). This structure is placed at the
**   end of a global ordered list (the write-list).
**
**   When data is read from a file object, the requested region is
**   first retrieved from the real file. The write-list is then
**   traversed and data copied from any overlapping WriteBuffer ...
**
**   When a fsync() operation is performed, an operating system crash
**   may be simulated, in which case exit(-1) is called (the call to
**   xSync() never returns). Whether or not a crash is simulated,
**   the data associated with a subset of the WriteBuffer structures
**   stored in the write-list is written to the real underlying files ...
```

三条运行规则：
1. **写操作不落盘**：xWrite 被拦截，数据拷进 WriteBuffer 节点，追加到全局有序写列表（write-list）末尾。
2. **读操作读内存镜像**：文件自带整份内容的内存缓存，写的同时更新它——"写后读"永远一致，模拟"CPU/OS 缓存还在、磁盘还没刷"的状态。
3. **sync 是裁决时刻**：xSync 时遍历 write-list，对每笔写按设备特征+随机数裁决：正常落盘 / 丢弃 / 写垃圾数据。若本次 sync 被判定为崩溃点，裁决完直接 `exit(-1)`——**xSync 永不返回，进程死掉，正是断电的语义**。

崩溃时每笔写的三种结局（文件头注释原文）：

```
**     1. The buffer is correctly written to the file, just as if
**        a crash were not being simulated.
**     2. Nothing is done.
**     3. Garbage data is written to all sectors of the file that
**        overlap the region specified by the WriteBuffer. Or garbage
**        data is written to some contiguous section within the
**        overlapped sectors.
```

三个核心结构体：

```c
struct WriteBuffer {
  i64 iOffset;                 /* Byte offset of the start of this write() */
  int nBuf;                    /* Number of bytes written */
  u8 *zBuf;                    /* Pointer to copy of written data */
  CrashFile *pFile;            /* File this write() applies to */
  WriteBuffer *pNext;          /* Next in CrashGlobal.pWriteList */
};
/* zBuf==0 时表示这是 xTruncate()，iOffset 是截断后的目标大小 */

struct CrashFile {
  const sqlite3_io_methods *pMethod;   /* Must be first */
  sqlite3_file *pRealFile;             /* Underlying "real" file handle */
  char *zName;
  int flags;
  u8 *zData;                           /* 文件全内容的内存镜像 */
  int nData;                           /* zData 分配的大小 */
  i64 iSize;                           /* 逻辑文件大小 */
};

struct CrashGlobal {
  WriteBuffer *pWriteList;     /* 写列表头 */
  WriteBuffer *pWriteListEnd;  /* 写列表尾 */
  int iSectorSize;             /* 模拟的扇区大小 */
  int iDeviceCharacteristics;  /* 模拟的设备特征(IOCAP 旗标) */
  int iCrash;                  /* 第 iCrash 次 xSync() 时崩溃 */
  char zCrashFile[500];        /* 对这个文件的 xSync() 才计数 */
};
```

- `CrashGlobal` 是**全局单例**：扇区大小、设备特征、崩溃时机都是全局参数，不是每文件的。
- 整份内存镜像的存在理由：否则每次读都要回放 write-list，慢到没法用。
- 崩溃遍历**全部**写列表（掉电不分文件）；垃圾粒度是**扇区**（写区间落在哪些扇区，整扇区陪葬——同扇区相邻数据也坏）。
- 非崩溃 sync 只 flush 本文件的写——正确模拟多文件事务"A 文件 sync 了、B 文件还没"的中间态。
- 锁方法直接转发真文件——文件锁不参与掉电模拟（物理事实：掉电后锁消失，但测试单进程，锁必须在真文件上保持）；WAL 共享内存方法（xShmMap/xShmLock/xShmBarrier/xShmUnmap）也透传——crash VFS 不模拟 shm 区损坏（shm 故障注入走另一套 testvfs 的 shmfault 路径）。
- `writeDbFile()` 跳过 PENDING_BYTE 起的 512 字节锁区域（该区域永不存有效数据）。
- 开启后不能关闭（写列表全局累积，中途撤销无法还原）——自建注入层若做"可关"，要能还原全部全局状态。

### 2.2 包装手法：包装抽象层而不是改业务代码

```c
static int SQLITE_TCLAPI crashEnableCmd(...){
  static sqlite3_vfs crashVfs = {
    2, 0, 0, 0,
    "crash",            /* zName */
    0,                  /* pAppData */
    cfOpen, cfDelete, cfAccess, cfFullPathname, cfDlOpen, cfDlError,
    cfDlSym, cfDlClose, cfRandomness, cfSleep, cfCurrentTime,
    cfGetLastError, 0,
  };
  ...
  if( crashVfs.pAppData==0 ){
    sqlite3_vfs *pOriginalVfs = sqlite3_vfs_find(0);   /* 取当前默认 VFS */
    crashVfs.mxPathname = pOriginalVfs->mxPathname;
    crashVfs.pAppData = (void *)pOriginalVfs;          /* 被包装者存进 pAppData */
    crashVfs.szOsFile = sizeof(CrashFile) + pOriginalVfs->szOsFile;
    sqlite3_vfs_register(&crashVfs, isDefault);
  }else{
    crashVfs.pAppData = 0;
    sqlite3_vfs_unregister(&crashVfs);
  }
```

- 包装手法：`pAppData` 指向被包装的原始实现；`szOsFile = sizeof(包装结构) + 原始 szOsFile`——open 时在调用方分配的空间里放包装头，紧随其后放真正的文件对象。
- 除 open 外的所有方法（Delete/Access/FullPathname/Randomness/Sleep/...）纯转发。
- **通用化**：任何有 I/O 边界抽象（存储引擎、文件格式库、网络库）都能在其接口处包一层故障层，业务代码零改动；配套用 `#if defined(SQLITE_TEST)` 类宏把注入代码圈死，保证生产构建零开销。

### 2.3 崩溃时机判定：cfSync（原文）

```c
static int cfSync(sqlite3_file *pFile, int flags){
  CrashFile *pCrash = (CrashFile *)pFile;
  int isCrash = 0;
  const char *zName = pCrash->zName;
  const char *zCrashFile = g.zCrashFile;
  int nName = (int)strlen(zName);
  int nCrashFile = (int)strlen(zCrashFile);

  if( nCrashFile>0 && zCrashFile[nCrashFile-1]=='*' ){
    nCrashFile--;                       /* 尾部 '*' → 前缀匹配 */
    if( nName>nCrashFile ) nName = nCrashFile;
  }
  if( nName==nCrashFile && 0==memcmp(zName, zCrashFile, nName) ){
    if( (--g.iCrash)==0 ) isCrash = 1;  /* 倒计数，减到 0 就崩 */
  }
  return writeListSync(pCrash, isCrash);
}
```

崩溃参数二要素：
- `zCrashFile`：**哪个文件**的 sync 触发计数（支持尾随 `*` 前缀匹配，如 `test.db-mj*` 匹配 master journal）。
- `iCrash`：**第几次** sync 触发（驱动层的 `-delay N`）。

这样测试可以精确选择崩在提交路径的哪个 sync 上：第一次日志 sync、第 N 次日志 sync、主文件 sync、master journal sync……（注意：cfSync 拿"native 格式的完整路径"做 memcmp，路径要先转 native 格式再比对，Windows 的分隔符/大小写尤其要小心。）

### 2.4 裁决核心：writeListSync（节选）

```c
static int writeListSync(CrashFile *pFile, int isCrash){
  int rc = SQLITE_OK;
  int iDc = g.iDeviceCharacteristics;
  WriteBuffer *pWrite, **ppPtr;
  WriteBuffer *pFinal = 0;
  if( !isCrash ){
    /* 非崩溃：pFinal = 属于本文件的最后一个写 */
    for(pWrite=g.pWriteList; pWrite; pWrite=pWrite->pNext){
      if( pWrite->pFile==pFile ) pFinal = pWrite;
    }
  }else if( iDc&(SQLITE_IOCAP_SEQUENTIAL|SQLITE_IOCAP_SAFE_APPEND) ){
    /* 崩溃且设备声称顺序写/安全追加：随机挑一个位置截断写列表 */
    int nWrite = 0, iFinal;
    for(pWrite=g.pWriteList; pWrite; pWrite=pWrite->pNext) nWrite++;
    sqlite3_randomness(sizeof(int), &iFinal);
    iFinal = ((iFinal<0)?-1*iFinal:iFinal)%nWrite;
    for(pWrite=g.pWriteList; iFinal>0; pWrite=pWrite->pNext) iFinal--;
    pFinal = pWrite;
  }

  ppPtr = &g.pWriteList;
  for(pWrite=*ppPtr; rc==SQLITE_OK && pWrite; pWrite=*ppPtr){
    int eAction = 0;
    if( !isCrash ){
      eAction = 2;   /* 非崩溃默认"先不动" */
      if( (pWrite->pFile==pFile || iDc&SQLITE_IOCAP_SEQUENTIAL) ) eAction = 1;
    }else{
      char random;
      sqlite3_randomness(1, &random);            /* 每个写抽 1 字节随机数 */
      if( (iDc&SQLITE_IOCAP_ATOMIC) || (pWrite->zBuf==0) ){
        random &= 0x01;      /* ATOMIC 设备（或 truncate）：禁止选项 3 */
      }
      if( (iDc&SQLITE_IOCAP_SEQUENTIAL && pWrite!=pFinal) ){
        random = 0;          /* SEQUENTIAL：pFinal 之前必须正常写 */
      }
      if( iDc&SQLITE_IOCAP_SAFE_APPEND && pWrite->zBuf ){
        i64 iSize;
        sqlite3OsFileSize(pRealFile, &iSize);
        if( iSize==pWrite->iOffset ) random = 0;   /* 纯追加写必成功 */
      }
      if( (random&0x06)==0x06 ) eAction = 3;       /* 写垃圾 */
      else eAction = ((random&0x01)?2:1);          /* 1=落盘 2=丢弃 */
    }
    switch( eAction ){
      case 1:  /* 正常落盘（写或截断），节点移出写列表 */
        if( pWrite->zBuf ) rc = writeDbFile(pWrite->pFile, pWrite->zBuf, pWrite->nBuf, pWrite->iOffset);
        else rc = sqlite3OsTruncate(pRealFile, pWrite->iOffset);
        *ppPtr = pWrite->pNext;  crash_free(pWrite);
        break;
      case 2:  /* 什么都不做（这笔写"丢了"），节点留在写列表 */
        ppPtr = &pWrite->pNext;
        break;
      case 3: { /* 把覆盖 [iOffset, iOffset+nBuf) 的所有扇区写成随机垃圾 */
        int iFirst = (int)(pWrite->iOffset/g.iSectorSize);
        int iLast  = (int)((pWrite->iOffset+pWrite->nBuf-1)/g.iSectorSize);
        zGarbage = crash_malloc(g.iSectorSize);
        for(i=iFirst; rc==SQLITE_OK && i<=iLast; i++){
          sqlite3_randomness(g.iSectorSize, zGarbage);
          rc = writeDbFile(pWrite->pFile, zGarbage, g.iSectorSize, i*g.iSectorSize);
        }
        ppPtr = &pWrite->pNext;
        break;
      }
    }
    if( pWrite==pFinal ) break;
  }

  if( rc==SQLITE_OK && isCrash ) exit(-1);   /* ★ 模拟断电：进程直接死 */
  ...
}
```

逐段解释：
- **崩溃概率**：每笔写抽 1 字节随机数，`random&0x06==0x06`（概率 2/8）→ 写垃圾；否则 `random&0x01`（各 3/8）→ 丢弃或正常写。裁决完 `exit(-1)`。
- **IOCAP 设备特征改变裁决规则**：`ATOMIC`（atomic512…64k 全家族）禁用垃圾选项（设备保证写要么全发生要么不发生）；`SEQUENTIAL` 随机选 pFinal、其之前全部正常落盘；`SAFE_APPEND` 纯追加写必成功。**旗标不是装饰**——业务层会读设备特征优化写路径；换旗标逼它走不同优化路径再去崩，验证每条路径掉电都安全。
- 注释 vs 代码的出入：文件头注释描述 atomic512 是"每个 512 字节块独立决定"，但代码里 ATOMIC 家族统一 `random &= 0x01`（整体禁用垃圾）——注释是理想模型，代码是保守近似，读源码以代码为准。**对测试的启示：注入器自身行为也要核实，不能只信注释。**

### 2.5 参数传入与控制命令

参数设置命令（`sqlite_crashparams ?OPTIONS? DELAY CRASHFILE`）：

```c
/*
** tclcmd:   sqlite_crashparams ?OPTIONS? DELAY CRASHFILE
** Example:
**   sqlite_crashparams -sect 1024 -char {atomic sequential} ./test.db 1
*/
```

`-characteristics` 接 flag 名列表，白名单映射表（表驱动，不是裸数字）：

```c
struct DeviceFlag { char *zName; int iValue; } aFlag[] = {
  { "atomic",              SQLITE_IOCAP_ATOMIC                },
  { "atomic512",           SQLITE_IOCAP_ATOMIC512             },
  /* ... atomic1k ... atomic64k 全家族 ... */
  { "sequential",          SQLITE_IOCAP_SEQUENTIAL            },
  { "safe_append",         SQLITE_IOCAP_SAFE_APPEND           },
  { "powersafe_overwrite", SQLITE_IOCAP_POWERSAFE_OVERWRITE   },
  { "batch-atomic",        SQLITE_IOCAP_BATCH_ATOMIC          },
  { 0, 0 }
};
```

test6.c 注册的全部控制命令：

| 命令 | 作用 |
|---|---|
| `sqlite3_crash_enable ENABLE ?DEFAULT?` | 注册/注销 "crash" 包装层；DEFAULT=1 时设为默认 |
| `sqlite3_crashparams ?-sectorsize N? ?-characteristics LIST? DELAY CRASHFILE` | 设崩溃参数：第 DELAY 次 CRASHFILE 的 sync 时崩 |
| `sqlite3_crash_now` | 立即模拟崩溃（不返回） |
| `sqlite3_simulate_device -sectorsize N -characteristics LIST` | 注册设备特征（**不崩溃**，只改返回值），配套 `unregister_devsim` |
| `sqlite3_crash_on_write N` | "writecrash" 变体：第 N 次写时崩 |
| `register_jt_vfs ?-default? PARENT` / `unregister_jt_vfs` | 注册 journal 次序断言 VFS（见第 6.2 节） |

### 2.6 驱动层：crashsql（生成子脚本 → exec 子进程）

用法：`crashsql -delay CRASHDELAY -file CRASHFILE ?-blocksize BLOCKSIZE? $sql`

| 参数 | 默认 | 作用 |
|---|---|---|
| `-delay N` | 1 | 第 N 次 sync 时崩 |
| `-file F` | 必填 | 崩在哪个文件的 sync 上（日志/主文件/master journal 通配） |
| `-blocksize B` | — | 模拟扇区大小 |
| `-characteristics LIST` | — | IOCAP 设备特征列表 |
| `-seed N` | 0 | PRNG 种子：先在子进程里消耗 N%10007+1 个随机字节 |
| `-tclbody SCRIPT` | — | SQL 之前跑的脚本 |
| `-opendb SCRIPT` | 默认以 crash 层打开 | 覆盖子进程开库方式 |
| `-dfltvfs B` | 0 | crash 层是否设为默认 |

proc 生成的子脚本要点（节选）：

```tcl
  set f [open crash.tcl w]
  puts $f "sqlite3_initialize ; sqlite3_shutdown"
  puts $f "catch { install_malloc_faultsim 1 }"        ;# 顺带装上 OOM 注入层
  puts $f "sqlite3_crash_enable 1 $dfltvfs"
  puts $f "sqlite3_crashparams $blocksize $dc $crashdelay $cfile"

  # 主库 cache 固定 10 页 —— 保证 cache spill 一定发生
  puts $f $opendb                    ;# 默认: sqlite3 db test.db -vfs crash
  puts $f {set bt [btree_from_db db]}
  puts $f {btree_set_cache_size $bt 10}

  if {$prngseed} {
    set seed [expr {$prngseed%10007+1}]
    puts $f "db eval {SELECT randomblob($seed)}"     ;# 用掉确定性数量的随机数
  }
  ...tclbody...
  close $f
  set r [catch { exec ... crash.tcl } msg]
```

要点：
1. **子进程隔离**：崩溃 = 子进程 exit(-1)，父测试进程毫发无损。exec 抛错，消息归一化为 `child process exited abnormally`（Windows 的 `child killed: unknown signal` 和 LeakSanitizer 报错都映射回标准消息）。
2. **cache_size=10 是精心设计的**：强制 cache 远小于库文件 ⇒ 事务中途必然 cache spill（脏页提前写主文件）⇒ 覆盖"页已落盘但事务未提交"这种最危险的掉电场景。**强制踩进危险区，不等它偶尔发生。**
3. 返回值：`{1 {child process exited abnormally}}`（崩溃成功）或 `{0 {}}`（SQL 正常跑完、没触发崩溃——delay 太大时发生，见 2.7 的 fin 技巧）。

### 2.7 用例组织：crash.test 的"制造状态 → 崩 → 验不变量"节奏

指纹 proc：

```tcl
# signature = 表内容的指纹（count + 每列 md5sum）
proc signature {} {
  return [db eval {SELECT count(*), md5sum(a), md5sum(b), md5sum(c) FROM abc}]
}
```

基本节奏与**三层断言**：

```tcl
do_test crash-1.1 {
  execsql { CREATE TABLE abc(a, b, c); INSERT INTO abc VALUES(1,2,3); ... }
  set ::sig [signature]           ;# 记住崩前状态
  expr 0
} {0}
for {set i 0} {$i<10} {incr i} {
  set seed [expr {int(abs(rand()*10000))}]        ;# 每轮换一个种子
  do_test crash-1.2.$i {
    crashsql -delay 1 -file test.db-journal -seed $seed {
      DELETE FROM abc WHERE a = 1;
    }
  } {1 {child process exited abnormally}}         ;# 断言1: 确实崩了
  do_test crash-1.3.$i {
    signature                                     ;# 断言2: 崩后状态 == 崩前
  } $::sig
}
```

三层断言模式：
1. **崩没崩**：crashsql 必须返回标准崩溃消息（"注入器确实触发了"也是断言）。
2. **状态不变量**：重开库后 signature 必须等于崩前（未提交事务必须回滚）。
3. **结构完整性检查**（integrity_check 类）：结构层无损坏。

崩点枚举维度（(delay, file, seed) 三维循环）：
- **crash-1.x**：同一个 DELETE，分别崩在第 1 次日志 sync、第 1 次主文件 sync、第 2 次日志 sync、第 3 次日志 sync、第 2 次主文件 sync……crash-1.8/1.10 反向验证"崩点超过实际 sync 次数"时事务正常完成且数据真的变了。
- **crash-2.x**：先灌 1000 行（>16KB，远大于 10 页 cache）再做大事务，崩在日志 sync / 主文件 sync（cache spill 场景）。
- **crash-3.x**：库扩到 >450KB，循环 100 次（`set repeats 100`，旁边注释 `#set repeats 10` 留日常开发调小的档），每轮 `-delay [expr $i%5 + 1]` 换崩点 + 换 seed + SQL 里夹带 `SELECT random() FROM abc LIMIT $i` 微调 PRNG。
- **crash-4.x**：多文件事务，三个崩溃目标分别枚举：主文件日志、附属文件日志、master journal（`-file test.db-mj*` 通配）。每轮同时校验两个文件的 signature。
- **crash-5.x**：注释完整记录当年 auto-vacuum 一个 bug 的复现路径（事务内 DELETE→INSERT→CREATE TABLE → 页移动 → cache 压力迫使第 4 页在日志 sync 前写主文件 → 崩）——**bug 复现脚本永久留在测试文件里**。
- **crash-6.x**：DROP TABLE 回滚后所有页都已入日志（截断场景）。
- **crash-7.1**：手工二进制破坏——崩后直接在日志尾部改写 master journal 名的 checksum 4 字节，验证"日志损坏必须靠 checksum 检出"：

```tcl
  set f [open test.db-journal a]
  fconfigure $f -translation binary
  seek $f [expr [file size test.db-journal] - 12]
  puts -nonewline $f "\00\00\00\00"
  close $f
```

**fin 技巧**（"delay 太大没崩"的处理）：delay 从 1 递增，某轮不再崩（返回 `{0 {}}`）说明后面没有更多 sync 点 → 把返回值改写成"算崩过"让本轮断言通过，然后 break：

```tcl
    do_test crash-4.1.$i.1 {
       set c [crashsql -delay $i -file test.db-journal -seed $::seed "..."]
       if { $c == {0 {}} } {
         set ::fin 1
         set c {1 {child process exited abnormally}}
       }
       set c
    } {1 {child process exited abnormally}}
    if {$::fin} break
```

**这把"事务里有几次 sync"变成了被测事实**，不需要写死。

**crash2.test 的独特价值：非整数块文件**：

```tcl
# 3KB 文件 × 2KB 模拟扇区：文件大小不是扇区整数倍
do_test crash2-1.1 {
  crashsql -delay 500 -file test.db -blocksize 2048 { ... }
  file size test.db
} {3072}
```

- `-delay 500`（超过实际 sync 数）⇒ 事务完整跑完，专测注入层自身在"非整数块"时 flushed 结果的正确性。
- 后续循环对同一库用不同 seed 重放并做完整性检查——页 1、4 被改而 blocksize 2048 / page 1024 意味着同扇区的页 2、3 也必须进日志，否则写垃圾时库就坏了；扇区大小 1024→8192 轮换，分别崩在日志 sync 和主文件 sync。

### 2.8 无子进程的替代：TH3 内存 VFS 快照路线

嵌入式系统不一定能 spawn 子进程，TH3 用内存 VFS：
- 内存 VFS 可设定在若干次 I/O 操作后对**整个文件系统做快照**。
- 崩溃测试在循环中跑：每轮把**快照点后移**，直到被测操作完整跑完一次而不触发快照。
- 循环体内：操作完成后，把文件系统**回滚到快照**，然后引入**随机的、符合断电后特征类型**的文件损坏；再打开验证格式完好、事务要么完成要么完全回滚。
- 对每个快照，用**不同的随机损坏**重复多次。

与子进程路线互为补充：子进程靠"真死一个进程"获得断电语义；快照路线靠"快照+回滚+注入断电型损坏"在同一进程内获得等价覆盖。两者验收标准一致：**要么全做完、要么全回滚 + 结构检查通过**。

### 2.9 顺序违例的独立断言器：journal-test VFS

监视主文件与回滚日志之间的**所有磁盘 I/O 流量**，断言任何内容**先写入并 sync 到日志之后**才进主文件，违者断言失败。定位：崩溃测试之外对"事务跨崩溃/断电原子性"的额外双重检查。通用化：对"顺序必须如此"的资源操作（日志先于数据、元数据先于内容）写一个顺序监视器。

## 3. I/O 错误注入（计数器 + 宏 + 遍历驱动）

### 3.1 C 侧计数器状态机

```c
#if defined(SQLITE_TEST)
int sqlite3_io_error_hit = 0;            /* Total number of I/O Errors */
int sqlite3_io_error_hardhit = 0;        /* Number of non-benign errors */
int sqlite3_io_error_pending = 0;        /* Count down to first I/O error */
int sqlite3_io_error_persist = 0;        /* True if I/O errors persist */
int sqlite3_io_error_benign = 0;         /* True if errors are benign */
int sqlite3_diskfull_pending = 0;
int sqlite3_diskfull = 0;
#endif
```

这 5+2 个全局变量就是全部状态机。脚本侧通过变量直接映射（Tcl_LinkVar）读写——**没有专门命令，变量即接口**。

### 3.2 触发点：SimulateIOError 宏（埋在每个 OS 层方法里）

```c
#define SimulateIOErrorBenign(X) sqlite3_io_error_benign=(X)
#define SimulateIOError(CODE)  \
  if( (sqlite3_io_error_persist && sqlite3_io_error_hit) \
       || sqlite3_io_error_pending-- == 1 )  \
              { local_ioerr(); CODE; }
static void local_ioerr(){
  IOTRACE(("IOERR\n"));
  sqlite3_io_error_hit++;
  if( !sqlite3_io_error_benign ) sqlite3_io_error_hardhit++;
}
#define SimulateDiskfullError(CODE) \
   if( sqlite3_diskfull_pending ){ \
     if( sqlite3_diskfull_pending == 1 ){ \
       local_ioerr(); sqlite3_diskfull = 1; sqlite3_io_error_hit = 1; CODE; \
     }else{ sqlite3_diskfull_pending--; ...
```

机制拆解：
- 宏埋在 OS 层每个方法实现里。例：写方法末尾 `SimulateIOError(( wrote=(-1), amt=1 ));`——把"写成功量"改坏，让后续真实错误分支自然返回写失败错误码。**注入的不是异常，而是让真实错误处理代码路径以为底层失败了。**
- **两档**：transient（`pending-- == 1` 只在倒数到 1 的那一次为真——第 N 次 OS 层调用失败一次，之后恢复）/ persistent（命中一次后条件恒真——从此每次 OS 调用都失败，模拟磁盘真坏了/一直满）。
- **benign 模式**：`SimulateIOErrorBenign(1)` 包住"允许失败、库会自己处理"的探测性调用（如写之前读旧计数器判断是否并发写）。benign 失败计入 hit 但不计入 hardhit——**硬失败 = hit − benign**，测试框架据此放宽断言。
- **磁盘满**是特化版：第 N 次调用时把 write 伪装成写了 0 字节 → 上层返回"满"类错误。
- **闸门**：业务层有 disable/enable_simulated_io_errors() 开关，用于"我们不关心错误"的代码区段。

### 3.3 驱动：do_ioerr_test（"第 N 次"遍历循环）

选项表：

| 选项 | 默认 | 作用 |
|---|---|---|
| `-start` | 1 | 第一个被注入失败的 IO 序号 N |
| `-count` | 100000000 | 最多跑多少轮（安全阀） |
| `-persist` | **1** | 默认**持续失败**模式（注意！与 faultsim 层的 ioerr-transient 相反——显式传参，别依赖默认） |
| `-exclude LIST` | — | 跳过这些 N（已知会被上层吞掉的错误点） |
| `-erc` | 0 | 启用扩展结果码断言（当前版本被临时强制为 0） |
| `-cksum` | 0 | 失败后校验数据库 checksum ∈ 合法集合 |
| `-ckrefcount` | 0 | 检查引用计数无泄漏 |
| `-restoreprng` | 1 | 每轮恢复 PRNG 状态 |
| 四段式 | — | prep 造状态 / body 被轰击代码 |

主循环骨架（节选）：

```tcl
  for {set n $::ioerropts(-start)} {$::go} {incr n} {
    if {$::ioerropts(-restoreprng)} { restore_prng_state }
    do_test $testname.$n.1 { run_ioerr_prep } {0}      ;# 删库重建 + 跑 prep
    if {$::ioerropts(-cksum)} { set ::checksum [cksum] }

    # 设"第 N 次 IO 失败"
    do_test $testname.$n.2 [subst {
      set ::sqlite_io_error_persist $::ioerropts(-persist)
      set ::sqlite_io_error_pending $n
    }] $n

    # 跑 body，断言两种结局必居其一
    do_test $testname.$n.3 {
      set ::sqlite_io_error_hit 0
      set ::sqlite_io_error_hardhit 0
      set r [catch $::ioerrorbody msg]
      ...
      # pending 仍 >0 ⇒ 这次 IO 序号根本不存在 ⇒ 不用再试更大的 n 了
      if {$::sqlite_io_error_pending>0} {
        set ::go 0
        set ::sqlite_io_error_pending 0
      }
      set s [expr $::sqlite_io_error_hit==0]
      if {$::sqlite_io_error_hit>$::sqlite_io_error_hardhit && $r==0} { set r 1 }
      # One of two things must have happened:
      #   1. We never hit the IO error and the SQL returned OK
      #   2. An IO error was hit and the SQL failed
      expr { ($s && !$r && !$q) || (!$s && $r && $q) }
    } {1}
```

- **核心不变量**：要么错误从未触发且脚本成功，要么错误触发且脚本失败——不允许"底层失败上层报成功"，也不允许"没失败却报错"。若失败全是 benign（hit>hardhit）而 body 返回成功，强制按失败算。
- **终止条件极巧**：pending 减完仍 >0 = body 的 IO 调用总数 < N = 更大 N 也不可能失败 → 循环自然收敛，**无需预知 IO 次数**。
- **收尾不变量**：`-ckrefcount`（引用计数必须为 0 无事务/1 有事务，且特定状态下 state 为 0——兜底检查释放失败把锁留在文件上）；`-cksum`（失败后重开库取 checksum，必须 ∈ {注入前 checksum, 无故障跑完的 checksum}——**写失败后状态必须还是两个合法状态之一**；循环前先无故障跑一遍记录"好 checksum"）。

### 3.4 用例样例（断言风格）

```tcl
# ioerr-1：基本形态。-exclude 把"已知上层会吞掉的错误点"排除
# （注释解释：某次 IO 是读不存在的页，业务层检测到后主动吞掉 OS 层错误）
do_ioerr_test ioerr-1 -erc 1 -ckrefcount 1 -sqlprep { ... } -sqlbody { ... }

# ioerr-6：故障注入组合技——先用 crashsql 制造一个热日志，
# 再对"回放热日志"的恢复过程注入 IO 错误（崩溃恢复 × IO 错误）
do_ioerr_test ioerr-6 -ckrefcount true -tclprep {
  set rc [crashsql -delay 2 -file test2.db-journal { ...COMMIT; }]
  if {$rc!="1 {child process exited abnormally}"} { error "Wrong error message: $rc" }
} -sqlbody { ... }

# ioerr-10：断言具体错误文本（不是断言"错了"而是"报的是这个错"）
do_ioerr_test ioerr-10 -ckrefcount true -tclbody {
  catch {execsql { ... }} msg
  if {$msg != "UNIQUE constraint failed: t1.a"} { error $msg }
}

# ioerr-12：设备模拟与 IO 错误叠加——2048 扇区下"新页与已有页同扇区"必须连坐入日志
sqlite3_simulate_device -char {} -sectorsize 2048
do_ioerr_test ioerr-12 -ckrefcount true -erc 1 -tclprep { ... } -tclbody { ... }
sqlite3_simulate_device -char {} -sectorsize 0
unregister_devsim
```

ioerr-12 的设备模拟走 **devsym VFS**（src/test_devsym.c，device simulate）：只覆盖 `xSectorSize`/`xDeviceCharacteristics` 返回值的薄包装，不崩溃；`sqlite3_simulate_device` 往 devsym 注册特征、`unregister_devsim` 注销。

`-exclude` 的存在本身就是文档：**哪些错误点会被上层合法吞掉，是靠测试跑出来的知识，用 exclude 表 + 注释固化**；一类系统性失败（某个 N 开始全挂）通常就是吞错点移位了。

## 4. OOM 注入（替换分配器 + 倒计时）

### 4.1 C 侧：MemFault 状态机

```c
static struct MemFault {
  int iCountdown;         /* Number of pending successes before a failure */
  int nRepeat;            /* Number of times to repeat the failure */
  int nBenign;            /* Number of benign failures seen since last config */
  int nFail;              /* Number of failures seen since last config */
  u8 enable;              /* True if enabled */
  int isBenignMode;       /* True if malloc failures are considered benign */
  sqlite3_mem_methods m;  /* 'Real' malloc implementation */
} memfault;
```

安装：通过配置接口把 xMalloc/xRealloc 换成 faultsim 版（**xFree 不换**——失败只是返回 NULL，free 照常）；同时注册 benign 区间钩子。每步判定：

```c
static int faultsimStep(void){
  if( likely(!memfault.enable) ){ return 0; }
  if( memfault.iCountdown>0 ){ memfault.iCountdown--; return 0; }
  memfault.nFail++;
  if( memfault.isBenignMode>0 ) memfault.nBenign++;
  memfault.nRepeat--;
  if( memfault.nRepeat<=0 ) memfault.enable = 0;
  return 1;                                       /* 1 = 这次 malloc 返回 NULL */
}
```

上面节选省略的两个断点函数：`sqlite3FirstFault()`（只在第一次失败时停）、`sqlite3Fault()`（每次失败都停）——调试时手动下断点用。

脚本接口：`sqlite3_memdebug_fail COUNTER ?-repeat N? ?-benigncnt VAR?`——"成功 COUNTER 次分配之后"开始失败 N 次（负值关闭）；**返回自上次调用以来发生的失败总数**（被测试用作循环推进/终止依据）；`-benigncnt VAR` 回填 benign 计数。

- `nRepeat=1` → 瞬态（失败一次后恢复）；`nRepeat=10000000` → 实际等于持续失败。
- **nFail = 全部注入失败数；nBenign = 发生在"库承诺自行处理"代码区的失败数；硬失败 = nFail − nBenign**。

### 4.2 驱动：do_malloc_test（每个失败点跑瞬态/持续两遍）

```tcl
proc do_malloc_test {tn args} {
  ...
  save_prng_state
  foreach ::iRepeat {0 10000000} {        ;# 第一遍瞬态，第二遍持续
    for {set ::n $start} {$::go && $::n <= $end} {incr ::n} {
      restore_prng_state
      do_test ${tn}.${zRepeat}.${::n} {
        catch {db close}
        sqlite3_extended_result_codes db 1
        sqlite3_db_config_lookaside db 0 0 0     ;# 关 lookaside 免得分配走缓存
        # -tclprep / -sqlprep ...
        sqlite3_memdebug_fail $::n -repeat $::iRepeat   ;# ★ 配置第 n 次失败
        set isFail [catch $::mallocbody msg]
        set nFail [sqlite3_memdebug_fail -1 -benigncnt nBenign]  ;# 取回失败计数并关闭
        set go [expr {$nFail>0}]                 ;# 一次都没失败 ⇒ 收工
        # ... 判定逻辑，预期结果恒为 {1 1}
      } {1 1}
    }
  }
  sqlite3_memdebug_fail -1
}
```

判定逻辑翻译成**四条不变量**：
1. **无硬失败（nFail−nBenign==0）⇒ body 必须成功**（报错即挂，包括脚本自身的语义错误——保证测试自身健康）；
2. **有硬失败 ⇒ body 必须以 OOM 族错误失败**：资源错误码、"out of memory" 消息、或句柄已被销毁；
3. 有硬故障却成功 ⇒ 测试失败；报了别的错 ⇒ 测试失败；
4. 每轮测试名带 `${zRepeat}.${::n}`（如 `malloc-1.transient.57`）——**失败定位信息直接编码进测试名**。

每轮删库重建 + **关 lookaside**（防止旁路缓存吸收分配使计数不稳——与"禁用对象池再上内存调试工具"同一动机）。

### 4.3 OOM 后不变量检查

- **fd 泄漏**：每组测试后全局 fd 计数必须为 0（malloc-1.X ~ malloc-5.X 全是这个模式）。
- **数据不变量**：辅助 proc 在每次注入 trial 后用 md5sum 校验表内容——**写语句 OOM 后，要么写成功，要么语句无效果/事务回滚**（注释原文列了 1/2a/2b/2c 四种合法结局）；只读语句的合法结局 = 正确结果或资源错误二选一。

### 4.4 strict 版白名单断言

```tcl
proc faultsim_test_result_int_strict {args} {
  upvar testrc testrc testresult testresult testnfail testnfail
  set t [list $testrc $testresult]
  set r $args
  set nFail [expr $testnfail - $::oom_nbenign]
  set idx [lsearch -exact $r $t]
  if {($nFail==0 && $idx!=0) || ($nFail>0 && $idx<=0)} {
    error "nfail=$nFail nbenign=... rc=$testrc result=$testresult list=$r"
  }
}
```

语义：可接受结果列表 $r 的**第一个元素必须是"无故障时的正确结果"**。无硬故障 ⇒ 结果必须精确等于它；有硬故障 ⇒ 结果可以是列表里任何一项但**不能是第一项**（有故障却拿到无故障结果 ⇒ 可疑）。宽松版只要求：无故障时等于第一项，有故障时落在列表内。

## 5. faultsim 统一层：故障类型注册表 + 统一骨架

### 5.1 FAULTSIM 注册表（9 类）

每种故障 = 一个注册项 = 注入 start/stop/install/uninstall 回调 + **合法错误消息表**（定义在故障类型上，而不是散在 100 个测试里）：

```tcl
set FAULTSIM(oom-transient) [list \
  -injectstart   {oom_injectstart 0}        \
  -injectstop    oom_injectstop             \
  -injecterrlist {{1 {out of memory}}}      \
]
set FAULTSIM(oom-persistent)     [list -injectstart {oom_injectstart 1000000} ...]
set FAULTSIM(ioerr-transient)    [list -injectstart {ioerr_injectstart 0} ... \
                                      -injecterrlist {{1 {disk I/O error}}}]
set FAULTSIM(ioerr-persistent)   [list ...]
set FAULTSIM(full)               [list -injectinstall fullerr_injectinstall ...]   ;# SQLITE_FULL，恒持续
set FAULTSIM(shmerr-transient)   [list -injectinstall shmerr_injectinstall ...]    ;# 共享内存方法注错
set FAULTSIM(shmerr-persistent)  [list ...]
set FAULTSIM(cantopen-transient) [list ...]
set FAULTSIM(cantopen-persistent)[list ...]
set FAULTSIM(interrupt)          [list ... -injecterrlist {{1 interrupted} {1 interrupt}}]
```

注入器后端映射：

| 故障类型 | 注入动作 |
|---|---|
| oom-* | 分配器倒计时：`memdebug_fail [expr $iFail-1] -repeat $nRepeat` |
| ioerr-* | 计数器：`pending $iFail` + persist 旗标 |
| shmerr-* | 可编程测试 VFS 对共享内存方法注错 |
| full | 同上 VFS 的"满"模式 |
| cantopen-* | 同上 VFS 的"打不开"模式 |
| interrupt | 中断计数器 |

要点：**同一骨架、N 种后端**——OOM 走分配器层、IO 错误走全局计数器、shm/full/cantopen 走测试 VFS、中断走计数器，但使用者接口完全一致；需要 VFS 的类型有 install/uninstall 回调，计数器型不需要。

### 5.2 统一驱动骨架：do_one_faultsim_test

```tcl
proc do_one_faultsim_test {testname args} {
  # 选项: -injectstart/-injectstop/-injecterrlist/-injectinstall/... -prep/-body/-test/-start/-end
  ...
  for {set iFail $O(-start)} {!$stop && ($O(-end)==0 || $iFail<=$O(-end))} {incr iFail} {
    eval $O(-prep)                       ;# 每轮重置环境
    set ::oom_nbenign 0
    eval $O(-injectstart) $iFail         ;# ★ 注入第 iFail 个故障
    set rc [catch $O(-body) res]         ;# 跑被测代码
    set nfail [eval $O(-injectstop)]     ;# 取回实际发生故障数
    # -test 脚本拿 (rc, res, nfail) 做断言
    set rc [catch [list faultsim_test_proc $rc $res $nfail] res]
    do_test $testname.$iFail [list list $rc $res] {0 ok}
    if {$nfail==0} { set stop 1 }        ;# 这次没注入成功 ⇒ 到头了，停
  }
  ...
}
```

这是 IO 错误/OOM 两套老驱动的**泛化版**：同样的"第 N 次失败遍历"循环、同样的 prep/body/test 三段、同样的自然终止条件（nfail==0 停）。差别只在故障后端被抽象掉了。

### 5.3 文件系统快照原语

```tcl
proc db_save {} {
  foreach f [glob -nocomplain sv_test.db*] { forcedelete $f }
  foreach f [glob -nocomplain test.db*] { set f2 "sv_$f"; forcecopy $f $f2 }
}
proc db_restore_and_reopen {{dbfile test.db}} {
  catch { db close }; db_restore; sqlite3 db $dbfile
}
# faultsim_* 是 db_* 的语义别名 + reopen 后的固定加固：
proc faultsim_restore_and_reopen {args} {
  uplevel db_restore_and_reopen $args
  sqlite3_extended_result_codes db 1
  sqlite3_db_config_lookaside db 0 0 0
}
proc faultsim_integrity_check {{db db}} {
  set ic [$db eval { PRAGMA integrity_check }]
  if {$ic != "ok"} { error "Integrity check: $ic" }
}
```

快照 = 把状态文件**全家**（含日志/WAL）拷到前缀目录；恢复 = 拷回来 + 重开。这让"每个故障点从同一磁盘状态出发"成为一行代码。（**通配必须含日志文件**——只拷主文件会把热日志状态弄丢。）

### 5.4 glob 选择与自动命名

```tcl
do_faultsim_test 1 -faults oom* -prep { ... } -body { ... } -test { ... }
```

- `oom*` 按 glob 匹配注册表展开为 oom-transient + oom-persistent；默认跑全部类型（interrupt 除外）。
- 测试名自动变成 `$name-$faulttype-$iFail`（如 `1-oom-transient-57`）。
- 新故障类型 = 注册一个新数组元素，老测试零改动（shmerr/full/cantopen/interrupt 就是这样后加的）。

### 5.5 复用规模与最小示例

- 文件名含 "fault" 的测试文件有 **51 个**（insertfault / pagerfault×3 / sortfault / fts3fault×3 / snapshot_fault / alterfault...），全部构建在统一骨架上；再算上直接用两套老驱动的家族，这套基建支撑上百个测试文件。
- 最小示例（insertfault.test 全文核心仅 879 字节）：

```tcl
do_execsql_test 1.0 {
  CREATE TABLE t1(a INTEGER PRIMARY KEY, b, c, d DEFAULT true);
  INSERT INTO t1 DEFAULT VALUES;
  SELECT * FROM t1;
} {1 {} {} 1}
faultsim_save_and_close                        ;# 存下这个磁盘状态

do_faultsim_test 1 -faults oom* -prep {
  faultsim_restore_and_reopen                  ;# 每轮恢复同一状态
  db eval { SELECT * FROM sqlite_master }
} -body {
  execsql { SELECT * FROM t1 }                 ;# 被故障轰击的代码
} -test {
  faultsim_test_result {0 {1 {} {} 1}}         ;# 第一项=无故障正确结果；其余可接受错误由注册表合入
}
```

7 行完成"对一条查询做全部 OOM 故障点遍历"。

## 6. 复合失败（compound failure）

- 官方定位：**多种失败叠加**（从上一次崩溃恢复的过程中又发生 I/O 错误或 OOM）是官方测试套件明确列出的一类——错误路径的错误路径，最深缺陷聚集地。
- 实现没有独立引擎，靠各注入层**正交叠加**：
  - 崩溃子进程里顺带装 OOM 注入层（crashsql 子脚本 `catch { install_malloc_faultsim 1 }`）；
  - crashsql 制造热日志 → IO 错误遍历轰击恢复路径（ioerr-6 模式）；
  - 设备特征模拟（扇区大小/IOCAP）× IO 错误遍历（ioerr-12 模式）。
- 组合矩阵设计素材（怎么选组合）：
  - sync 关闭 × {应用崩溃, OS 崩溃, 断电}（对应用崩溃安全、对其余不安全——三态都要测出差别）；
  - 日志关闭/内存化 × 写事务中途崩溃；
  - WAL 类机制 × sync 失败时机：提交期失败（只丢 durability）vs 检查点期失败（可损坏）——**把 checkpoint 列为关键注入点**；
  - 获取锁路径 I/O 错误 × 并发（锁被拒安全、I/O 错误危险——这个真实 bug 就是在模拟 I/O 错误的压测 harness 里发现的）；
  - sync 谎报/乱序持久化 × {回滚日志模式, WAL 模式}。
- 组合时注意：每轮 prep 要把环境重置到同一状态；每个子层各自确定（N 次失败 + seed 三元组），组合仍是确定的重放；不变量集合取"最严的那个层"。

## 7. fuzz 侧的注入与环境加固

- **OOM 注入做成 PRAGMA 参数**：`PRAGMA oom=N` 接到 oomCounter + oomMalloc 分配器——每个 fuzz 用例可以自带注入配置。
- **泄漏即失败**：每个用例跑完检查内存归零，不为零则打印 "Memory leak: %lld bytes in %d allocations" 并 exit(1)。
- **内存 VFS 隔离**：最多 10 个文件、单文件 10MB 上限，数据库经 deserialize 注入——被测引擎完全摸不到真实磁盘。
- **环境加固清单**（fuzz 输入不可信，逃逸面必须先封死，否则收获全是 harness 层假阳性）：authorizer 黑名单（ATTACH 只许内存库、拒绝调试 PRAGMA、busy_timeout 超 100ms 拒绝）、超时 progress handler、字节码操作数/表达式深度/LIKE 长度/硬堆上限。
- **重放器与 fuzzer 分离**：fuzzer 只管发现；重放器把产物收进用例库长期回归，叠加不变量检查与 recovery 检查——fuzzer 找到的每个 crash 都沉淀为永久回归资产。
- **崩溃定位**：全局变量记录崩溃时正在跑的用例组合；`--script` 把任一用例导出成可直接重放的脚本。
- **受控扩展面**：fuzzcheck 挂载 vt02、randomjson、series、base64、base85、completion、decimal、ieee、regexp、shathree、stmtrand 等扩展，并用 `sqlite3_carray_bind` 绑定 `$carray_*` 参数——扩大用例可触及的 API 表面，同时保持输入可由文本构造；`--oss-fuzz` 开关启用 OSS-Fuzz 测试模式。

## 8. 确定性重放：seed 与 PRNG 管理

crash 类注入里"哪些写丢、哪些写坏"靠随机数，要让断言稳定必须让随机序列确定：

1. **显式 seed 参数**（没有 set-seed API 就用"消耗固定数量的随机数"实现）：子进程开库后先执行消耗确定数量随机数的操作，把 PRNG 推进到确定状态。crashsql 用 `SELECT randomblob($N%10007+1)`。
2. **SQL 内夹带随机消耗微调**：`SELECT random() FROM abc LIMIT $i` 或 `SELECT randstr($i,$i) FROM abc LIMIT $i`——让每轮 i 得到不同的崩溃形态（随机性只扩覆盖面，不决定结果）。
3. **每轮 trial 前 PRNG 存档/恢复**：`save_prng_state` / `restore_prng_state`（实现为 TESTCTRL_PRNG_SAVE/RESTORE；`reset_prng_state` 是整体重置，实现为 `sqlite3_randomness(0,0)`）；ioerr-5 特意用 `-restoreprng 0` 关掉恢复，覆盖"PRNG 状态影响 IO 次序"的场景。
4. **外层循环自己掷 seed 显式传入**，测试名/循环变量保留 seed 供复现。

整个 **(操作序列, 故障点参数, seed) 三元组固定 ⇒ 磁盘终态确定 ⇒ 断言稳定**。

**确定性重放的极限**（自建时必查）：三元组只保证"注入决策"确定；若被测代码自身行为依赖未固定的外部随机源（时间、调度），终态仍可能漂移——SQLite 靠单进程+单线程+固定 cache 规避，自建时要自己找出这类隐藏随机源。反方向的环境加固是把非确定性函数/开关黑名单化（见 `invariants-catalog.md` 第 3.4 节），因为"结果可复现"是对拍前提。

## 9. 四类注入速查表

| 维度 | 崩溃/掉电 | I/O 错误 | OOM | 复合失败 |
|---|---|---|---|---|
| 实现位置 | 文件层包装 VFS（test6.c）+ 子进程驱动 | OS 层计数器 + 宏（os.c/os_common.h） | 分配器替换（test_malloc.c） | 各层正交叠加，无独立引擎 |
| 控制参数 | (delay, crashfile, sectorsize, IOCAP 特征, seed) | pending / persist / benign / diskfull | countdown / repeat / benigncnt | 各层参数照常生效 |
| 确定性 | (SQL, delay, seed) 三元组 + PRNG 恢复 | 失败点 N 显式指定 + 每轮 restore PRNG | 失败点 = 第 n 次分配 | 每子层各自确定 |
| 单次 vs 持续 | 天然单次（exit 不可恢复）；"持续"维度由 IOCAP 特征承担 | transient/persistent 两档都要 | 每个失败点跑 {0, 10^7} 两遍 | 组合两档 |
| 核心不变量 | 三层断言：崩没崩/状态指纹/结构检查；合法结局 {保留, 回滚} | {未触发∧成功} ∪ {触发∧失败}；cksum ∈ {旧值, 完整值}；引用归零 | 无硬失败⇒必成功；有硬失败⇒报资源错误；fd 归零；内容 ∈ {成功, 无效果, 回滚} | 取最严层的不变量集合 |
| 关键工程决策 | 崩溃必须发生在子进程；强制 cache spill；fin 技巧 | 变量即接口；benign 分账；exclude 表 | 关 lookaside；返回值当循环终止依据 | prep 重置到同一状态 |

## 10. 可迁移设计模式（脱离 SQLite 也能抄的 21 条注入架构决策）

1. **在 OS 抽象层/资源边界注入，而不是改业务代码**。包装 I/O 接口、替换分配器、在系统调用边界埋计数器——业务层对故障毫不知情。配套：`#ifdef TEST` 圈死注入代码，生产构建零开销。
2. **把 sync 变成可编程裁决点，写先进内存日志**。模拟掉电的本质问题"断电瞬间磁盘到底是什么样"，解法是拦截所有写、在 sync 时刻统一决定每笔写的结局（落盘/丢失/扇区垃圾）。任何"掉电安全"类测试都可抄这个 write-list + sync-time adjudication 模型。
3. **崩溃必须发生在子进程**。exit(-1) 语义只能用进程边界承载；父进程负责重开文件验证恢复。生成脚本→exec 子进程→解析退出方式（异常退出消息归一化）。没有子进程能力时，退到快照路线（见 2.8）。
4. **"第 N 次失败"遍历代替随机轰炸**。故障点 N 从 1 递增循环，直到某轮没触发任何故障自然停止（nfail==0 / pending>0 / 返回 0）。覆盖穷举、结果可复现，还顺带测出"这段代码到底有多少个故障点"。
5. **瞬态/持续双模式必须都有**。单次失败考验"报错路径"，持续失败考验"降级/锁死路径"。两档成本只是参数差。**注意不同驱动默认值可以相反**——显式传参，别依赖默认。
6. **benign 故障单独归类计数**。"允许失败的探测性调用"与硬失败分开计数，断言时扣除（硬失败 = nFail − nBenign）——否则要么误报要么漏测。
7. **断言不变量集合，而不是断言具体结局**。掉电后合法结局 = {效果保留, 回滚}；IO 失败后 checksum ∈ {旧值, 完整执行后的值}；OOM 后 ∈ {正确结果, 资源错误}。白名单模板化：**首项必须是无故障正确结果，有故障却拿到无故障结果即可疑**（strict 版）。
8. **确定性重放靠 seed 三件套**：显式 seed（没有 set-seed API 就用"消耗固定数量随机数"实现）、每轮 trial 前 PRNG 存档/恢复、测试名保留 seed。随机性只扩覆盖面，不决定结果。
9. **故障参数组合用循环展开，参数即测试名**。(delay, file, seed) 三维循环；测试名直接编码崩点类别/模式/轮次——挂了以后从名字就能人工复现。
10. **文件系统快照/恢复原语**。拷贝"状态全家"（**通配必须含日志**），配合恢复后的固定加固。任何需要在 N 个故障点上重放同一前置状态的测试都值得先造这两个 proc。
11. **故障类型注册表 + glob 选择 + 统一骨架**。把"注入启动/停止/安装/卸载/合法错误表"封装成数据；骨架写一次；新故障类型 = 注册一个新条目，老测试零改动。这是整套基建最值得抄的结构决策。
12. **强制测试路径踩进危险区**。硬编码小 cache 强制 spill、选数据量 >cache、扇区大小与页大小错位、多文件事务——主动制造危险状态，不等它偶尔发生。
13. **泄漏计数器做每组收尾检查**。fd 数、内存用量、引用计数——故障处理代码最常见的 bug 不是崩溃而是资源泄漏；每组 trial 后一个 `count == 0` 断言成本极低。
14. **上层吞错点用 exclude 表固化**。已知"第 N 次错误会被上层主动吞掉"写成 exclude + 注释原因；系统性失败先查吞错点移位。
15. **注入层之间保持正交可叠加**。崩溃子进程里顺带装 OOM 层；设备特征与 IO 错误遍历叠加；注入基建互相不假设对方存在，只通过"状态+计数器"组合。
16. **注入点参数白名单表驱动**。名字→枚举映射表，让测试脚本用可读字符串声明设备模型，而不是裸数字；新增特征只加表行。
17. **把"次数"变成被测事实**。fin 技巧：delay 递增到某轮不再崩就 break——事务里有几次 sync 是测试跑出来的知识，不是写死的。
18. **bug 复现脚本永久留在测试文件里**。注入测试文件带叙事性注释，记录当年是哪个真实 bug 导致这个用例存在。
19. **故障注入红绿校准**（实战教训）：新写的注入测试要先在"确定失败注入点"上对拍——注入关→过，注入开→红——证明注入真的生效了；环境性失败要与代码失败区分统计。
20. **真实用户误用即注入用例**。power cycle、拔网线、磁盘满这类现场事故应固化为测试用例。
21. **fuzz 产物与注入框架合流**。fuzzer 找到的 crash 进入用例库后，可以在其上叠加注入长期回归——注入基建与 fuzz 基建共用同一套 harness。

## 11. 自建故障注入的最小配方（14 步）

给"没有现成基建"的项目，从零搭一个最简注入层（每步标注 SQLite 原型）：

1. **找到注入缝**。列出系统的资源边界：文件 I/O 层、内存分配器、时钟/调度器、网络层。注入层只建在这些缝上，业务代码零改动。（原型：VFS / mem_methods）
2. **加编译开关**。所有注入代码包在 `#ifdef TEST` 类宏里；提供运行期 enable/disable。（原型：SQLITE_TEST；注意带全局状态的注入一旦开启要能还原全部状态）
3. **先做计数器型故障（最便宜）**：两个全局变量 `pending`（倒数到 1 触发）+ `persist`（命中后是否持续），一个宏埋进每个 I/O 函数末尾，命中时走真实错误分支。脚本直接写变量配置注入。（原型：os.c 计数器 + SimulateIOError）
4. **加 N 次失败遍历驱动**：for n=1..，每轮设 pending=n、重置环境、跑 body、读回实际失败数；失败数==0 即自然终止。（原型：do_ioerr_test 主循环）
5. **加 OOM 注入**：包装分配器（只拦 malloc/realloc，free 不拦），同样的 countdown+repeat 结构；失败单纯返回 NULL。（原型：MemFault/faultsimStep）
6. **加崩溃注入（若进程可 spawn）**：包装文件层，写进内存 write-list（同时维护内存镜像供读），sync 时刻对每笔写裁决（落盘/丢/扇区垃圾），判崩则裁决完 `exit(-1)`；驱动端生成子脚本、exec 子进程、把"异常退出"归一化成一个标准消息。（原型：test6.c + crashsql）
7. **若进程不可 spawn**：文件层改为"内存镜像 + 快照点"——第 K 次 I/O 时拍全文件系统快照，操作完成后回滚快照、注入断电型损坏（随机截断/随机扇区垃圾/丢部分写），再重开验证。（原型：TH3 内存 VFS）
8. **加确定性设施**：一个进程内 PRNG（自持种子，不依赖系统随机）；提供 save/restore/reset 三个原语，每轮 trial 前 restore；跨进程用"消耗固定数量随机数"代替播种。（原型：save_prng_state / crashsql -seed）
9. **加快照原语**：把"状态全家"（主文件+日志+一切伴生文件）拷到前缀目录/恢复回来的两个 proc；恢复后固定做加固。（原型：db_save/faultsim_restore_and_reopen）
10. **建注册表**：`FAULTSIM[类型] = {injectstart, injectstop, 合法错误表}`，统一驱动读表执行；transient/persistent 是同一后端的两个注册项。（原型：FAULTSIM 数组 + do_one_faultsim_test）
11. **定断言集**：每类故障写死合法结局集合（成功路径/错误白名单/状态恢复原样/结构等价），写一个 `test_result {首项=无故障正确结果, 其余=合法错误}` 的通用断言 proc；benign 失败从硬失败中扣除。（原型：faultsim_test_result_int_strict）
12. **校准（红绿对拍）**：先造一个"确定该红"的场景验证注入生效：注入关→绿，注入开→红。没做过这一步的注入测试可能在静默地什么都没注入。
13. **补收尾检查**：每组 trial 后断言资源归零（fd 数、内存用量、连接数）。（原型：malloc-1.X / fuzzcheck exit(1)）
14. **维护 exclude 表**：上层合法吞掉的故障点记入 exclude + 注释原因；系统性失败先查吞错点移位。（原型：do_ioerr_test -exclude）

**最小可用内核是 1+3+4+12 四步**——一个计数器、一个遍历循环、一次红绿校准，就足以开始给错误处理路径施压；其余逐步加厚。

## 12. 写故障注入测试的分步清单（18 步）

**选型与准备**
1. 按失效模式清单决定要注入的故障类别：崩溃/掉电、I/O 错误、OOM、复合。
2. 确认被测构建具备注入能力（编译开关/capability 探测），测试文件开头做能力检查，缺能力就优雅跳过。
3. 用配置矩阵明确变量：日志模式（WAL 类必须把 checkpoint 当注入点）、sync 级别、页大小 vs 模拟扇区大小（故意错位）、cache size（故意调小强制 spill）。

**造状态**
4. 先跑一个无故障用例造前置状态，然后存快照；或每轮 prep 里恢复快照。快照必须含日志文件全家。
5. 主动把系统推进危险区：数据量 > cache、跨扇区写、多文件事务——不要等危险状态自然发生。

**注入**
6. 崩溃类：对 (delay=1..K, file∈{各日志, 主文件, master 日志}, seed) 循环；delay 递增到某轮不崩就 break（fin 技巧）；每轮换 seed（外层生成、显式传入、测试名记录）。
7. I/O 错误类：对 N=1.. 循环，每轮设 pending=N + persist（两模式都跑）、restore PRNG、重跑 prep、跑 body；pending>0 即终止；exclude 表带上已知吞错点。
8. OOM 类：对 n=0.. 循环，每轮跑瞬态+持续两遍；关对象池缓存；返回 0 即终止。
9. 复合类：至少写一条组合用例——恢复路径 × IO 错误、或崩溃子进程内叠 OOM、或设备特征 × IO 错误。

**断言**
10. 断言"注入生效"：崩溃类必须返回标准崩溃消息；计数器类用返回的失败计数证明失败真的发生了（nFail>0）。
11. 断言不变量集合：状态指纹 ∈ 合法集合；错误族正确（资源错误/指定错误文本）；结果白名单首项=无故障正确结果（strict 模式）；benign 扣除后强断言。
12. 结构完整性收尾：每轮/每组后跑 integrity_check 类自检。
13. 资源泄漏收尾：fd 计数、引用计数、内存归零断言。

**确定性与可复现**
14. 固定三元组 (操作序列, 故障点参数, seed)；每轮 restore PRNG；测试名编码全部参数；文件路径转 native 格式再比对。
15. 换 seed 重复多轮扩覆盖（随机性只扩面、不判结果）；大循环的 repeats 留可调参数（100/10 两档）。

**反思与沉淀**
16. 失败先分类：环境性失败与代码失败分开统计；一类系统性失败先查吞错点移位，更新 exclude 表。
17. 每个新发现的 bug：复现脚本固化为永久注入测试文件，注释记录当年故障机理。
18. 版本库溯源问句：这个故障是何时、由哪次提交引入的？——配合测试名参数直接复跑。

## 13. 工程事实与已知坑（保留自步骤源的边界与未决）

- TCL 封装实际在 `malloc_common.tcl`（tester.tcl source 进来）；`test/faultsim.tcl`、`test/common_prng.tcl`、`test/permutations.tcl` 在 master 分支不存在（404）。save/restore_prng_state 实为 src/test1.c 注册的 TCL 命令，走 SQLITE_TESTCTRL_PRNG_SAVE/RESTORE。引用文件名以 malloc_common.tcl 为准。
- 这套故障注入基建已经 15+ 年基本没动过（crash.test 停在 2008、ioerr.test 停在 2009、malloc_common.tcl 停在 2008 的版本标记），是教科书级的稳定设计；后加的故障类型全靠注册表吸收，老测试零改动。
- 注入能力的编译期开关用 capability 探测（`ifcapable crashtest` / `ifcapable builtin_test` 模式）；崩溃类需要测试构建编入 crash VFS（SQLITE_TEST 且非 SQLITE_OMIT_DISKIO），OOM 类需要 builtin_test。
- malloc.test 全文 954 行，步骤源只精读了前 210 行；之后结构与前 200 行同构，个别特例可能漏收。
- ATOMIC 注释与代码不一致：注释说"每个 512 字节块独立决定"，代码是保守近似（整体禁 trash）——注入器自身行为也要核实。
- TH3 内存 VFS 快照只有方法论级描述（闭源），快照粒度、损坏生成器的具体形态不可考。
- **sync 谎报（track buffer/乱序持久化）没有现成 harness 组件**：howtocorrupt 把它列为可测试条目，但源码里没有它的注入实现（IOCAP 家族里没有"乱序持久化"旗标——POWERSAFE_OVERWRITE 只是声明旗标）。自建时需要新写一个"重排完成序"的包装层——这是明确的空白。
- crash VFS 不模拟 shm 区域（xShm 方法透传）：WAL 共享内存的故障注入走 testvfs 的 shmfault 路径，两者覆盖面不重叠。
- do_ioerr_test 的 `-erc`（扩展结果码断言）当前版本被临时强制为 0——上游自己也在降级某条断言，原因未展开。
- 转录的 ioerr-6 代码里崩溃消息写作 "exited abnormalally"（多一个 al），与标准消息 "abnormally" 不符——复用该断言以 crashsql 实际返回为准。
- fuzz 侧 OOM 注入只有轮廓（PRAGMA oom=N → oomCounter → 分配失败），与 test_malloc.c 的 benign/repeat 全功能集是否等价未比对。
- 复合失败没有"全组合自动展开"的驱动：统一驱动的 -faults glob 只展开故障类型，不展开层间组合——组合矩阵要靠测试作者自己排。
