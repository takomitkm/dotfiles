# Method: Differential Testing（差分测试）

来源：Cedar（AWS）的 DRT 实践，见 `sources/prior-art.md`。

## When to use
- 有两个**独立实现**（新/旧版本、两种语言、参考模型 vs 生产实现）。
- 有形式化的可执行规格（spec 本身就是参考实现）。
- 正在重写/移植一个已有实现，需要证明行为等价。

## Preconditions
- 一个可独立运行的参考实现（或可执行模型）。
- 同一输入能喂给两边（输入表示可等价转换）。
- 输出可归一化后比较（见「Limitations」：不能直接 diff 原始输出）。

## Procedure
1. 定义两边等价的输入表示（同一份输入语料，或同一生成器）。
2. 生成输入：有效输入 + 边界 + 随机（种子固定）。
3. 两边各跑一遍，收集输出。
4. **归一化后比较**：去掉时间戳、地址、随机 ID、行序、浮点尾差。
5. 不一致即候选缺陷；先判"伪差异"（见 Limitations）再报。
6. 对真实差异**最小化输入**（delta debugging），存成回归语料。
7. 把最小化语料加入 CI 常跑集（`golden-and-regression.md`）。

## CI integration
- 小规模差分（固定种子 + 关键边界）：PR 每次跑。
- 大规模随机差分（数千输入）：nightly 或按变更触发。

## Limitations
- **伪差异来源**：时间、RNG、哈希顺序、浮点、locale、并发调度——先归一化再比。
- 两边共享同一段代码时差分意义下降（同一 bug 两边都错）。
- 参考实现本身可能错：差分证明"一致"，不证明"正确"；正确性要靠 spec/性质测试。
- 没有第二实现时不要硬造——改用 property-based。

## Expected artifacts
- 输入生成器（种子可复现）
- 差异报告（归一化后 diff + 原始输出）
- 最小化失败输入 → 回归语料

## Examples
Cedar：随机生成授权请求，分别跑生产实现与可执行 spec，比较决策；缩减后的不一致用例收进 CI 语料。`ip route get` 也可看作"内核实现 vs 测试预期"的差分（见 simulation-and-oracles）。
