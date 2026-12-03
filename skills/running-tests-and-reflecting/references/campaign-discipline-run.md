# 战役级执行纪律（多平台/多配置验证战役的跑法）

来源：`S:\apps\llm\agentwork\leveldb-validation\`（SOP v1.2，2026-11-05；本笔记 2026-11-14 提取执行侧）。出处：SOP.md §0/§1/§2/§5（准备卡 S00–S09）/§6（E4/E6）。姊妹文件：writing-tests skill 的 `references/campaign-discipline.md`（设计侧：结论边界、八态语义、门禁红例、故障保真度、oracle 细则、PRNG gotcha）——本文件只写**执行与收尾**侧。

## 一、准备段成套动作（开跑前，S00–S09 精华）

按序完成，缺卡不进长测：

1. **S00 冻结被测对象**：源码包/二进制/补丁各自记 SHA，源码树 HEAD+tree 哈希落档；共享工作树上的未暂存改动如实记录（"这是采样事实，执行时重新冻结"）。
2. **S02 能力自测**："存在可执行文件 ≠ 对应 OS 能启动"——QEMU/固件/故障后端/软件 TPM 逐项验证，采样时没有的进程每次执行前重新确认。
3. **S04 干净母盘**：每份下载介质单独存放记 URL/SHA256；系统母盘关机制作、只读。
4. **S05 控制链自测**：控制器记录每个 QEMU 进程 PID/run-id/镜像路径/QMP 端口；**故障终止只按 PID，禁止按名字全杀**（`taskkill /IM qemu-system-*` 禁）。
5. **S06 按客体 ABI 构建基线**：每 guest 用与库一致的工具链编出可用基线，不假设宿主工具链通用。
6. **S07 harness 缺口先修**：已知 harness 缺口（oracle/注入器）修正并**红绿校准先于长测**——"旧的循环跑完不等于已证明数据正确"。
7. **S09 校准时长与停止条件**：长测的时长预算和停止判据预先校准，不靠跑到崩。

## 二、每轮执行卫生（§2 规则）

- **每轮新 overlay**：系统 overlay、测试盘副本、UEFI VARS 副本全部新建；母盘离线哈希前后相等。
- **持久性测试禁用 `-snapshot`**（unsafe 缓存）；`cache=unsafe`/`no-flush` 只能当**有标签反例**，不进支持矩阵。
- 测试 VM 只接镜像文件；宿主物理盘/现有分区/无关磁盘禁止透传。
- 每批收尾：只剩控制器允许的进程、端口/临时文件/挂载已释放；**失败磁盘与复现输入不删除**。

## 三、八态状态机的执行侧用法

每条任务（923 步级别）必须落在：NOT_RUN / PASS / FAIL_CODE / FAIL_HARNESS / BLOCKED_ENV / NEEDS_PORT / UNSUPPORTED / EXCLUDED 之一。

- 失败先分账：FAIL_CODE（代码的错）vs FAIL_HARNESS（测试的错）——定性动作与主 SKILL.md 阶段④第 1 步同源，但这里**必须落进状态字段**，不允许"红了但没定性"。
- NEEDS_PORT（能跑但库待移植）**不算已测**，不计入任何通过率。
- "本轮完成"允许保留 BLOCKED/UNSUPPORTED/EXCLUDED，但**公开计数与原因**；"所有目标通过"= 目标集合里一个这些状态都没有。
- 准入（E0）未闭合时，后续卡引用同一 blocker 保持 BLOCKED，**收尾仍归档**（缺席显式化，不静默消失）。

## 四、截断申报

每类故障点设预算上限（该 SOP 取 10000/类）：达到上限仍有未覆盖点时，该类标注**"截断"**并写明剩余未覆盖规模——**不称穷尽**。与主 SKILL.md 阶段②"自然终止"的关系：自然终止=穷举完毕的停法；截断=预算到顶的停法，两者产出不同结论，标签必须区分。

## 五、证据目录契约（每轮 run-id 固定布局）

```
runs/<run-id>/
  guest.json      # OS、内核、驱动、编译器、FS 参数
  command.json    # 实际 argv、cwd、可公开的环境变量
  source.json     # commit、tree、源码包哈希、补丁哈希
  system-overlay.qcow2 / data.raw   # 本轮独占
  trace/          # API／块 I/O／flush／FUA 事件
  oracle/         # 宿主已发操作、已收 ACK、模型期望
  stdout.log / stderr.log / results.json
  evidence/       # 失败磁盘、复现输入、转储、文件清单
```

配套规则：worker 首行输出环境指纹与 controller 的 run-record **对拍**；命令与路径显式传参（"不接受自动猜路径、复用上轮目录"）；通过盘删除前只保留可再生成输入+原始输出+哈希，确认无失败引用。

## 六、收尾产出 = 支持矩阵一行

每个配置收尾（E6）输出**分级支持等级**：`compat-only / functional / process-crash / power-model-M0 / power-model-M1 / unsupported / blocked`，填进矩阵该行；"不同层的 PASS 不混加"。战役的最终交付物是这张矩阵 + 公开的 BLOCKED/UNSUPPORTED/EXCLUDED 计数，不是通过率。

## 七、执行清单（战役级）

- [ ] 开跑前：结论边界书面化、被测对象与环境冻结、停止条件校准、harness 缺口红绿修完
- [ ] 每轮：新 overlay、环境指纹对拍、oracle 记录先落盘再继续、只按 PID 终止
- [ ] 每类：结果落八态之一，截断显式申报，NEEDS_PORT 不计已测
- [ ] 收尾：支持等级入矩阵、失败证据保全、母盘哈希核验、进程/端口/挂载清零
