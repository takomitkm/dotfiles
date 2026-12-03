# Method: Concurrency & State Testing（并发与共享状态）

来源：PostgreSQL Isolation Tester 的 session/step/permutation 模型。见 `sources/prior-art.md`。

## When to use
- 有锁、事务、共享可变状态、读写交错。
- 有"同一资源被两个操作同时改动"的场景（缓存淘汰、连接池、文件锁）。
- 需要证明特定**执行顺序**下的行为，而不只是"加压跑很多遍"。

## Preconditions
- 能把每个并发参与方建模为独立 session。
- 能把操作拆成可单独调度的 step。
- 能控制（或至少固定）执行顺序 / 调度点。

## Procedure
1. 建模：session（参与者）× step（操作）× permutation（交错顺序）。
2. 写**确定性交错**：明确"session A 的 step1 → session B 的 step1 → A 的 step2"，而不是随机压力。
3. 每步后断言：可见状态、锁状态、不变量；阻塞点显式声明。
4. 关键交错集：写-写、写-读、读-读、加锁-解锁边界、回滚。
5. 随机压力只作补充面，不作主证据（压力跑绿 ≠ 无竞态）。
6. 失败时固定交错序列 + 种子，存回归。

## CI integration
- 关键交错集（少量、确定性）：PR。
- 随机压力 / 长序列：nightly。

## Limitations
- 交错空间不可穷举：覆盖"关键交错"而非全部。
- 线程调度不可控时，"确定性交错"退化为"固定种子 + 有限控制"；结论强度要相应降低。
- 数据库/存储层并发还要看隔离级别与事务语义，见 golden-and-regression 的环境差异。

## Expected artifacts
- session/step/permutation 定义文件（可评审）
- 交错序列 + 种子
- 竞态报告（含复现命令）

## Examples
PostgreSQL Isolation Tester：`.spec` 文件声明 setup、多个 session 的 step、预期阻塞与结果，按 permutation 执行。缓存淘汰：两线程同时触发 evict，断言不会双删/漏删。
