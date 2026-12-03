# Method: Property-Based Testing（属性测试）

来源：Cedar 的 PBT、QuickCheck（收缩）、SQLite 的 dbsqlfuzz（语料变异）。见 `sources/prior-art.md`。

## When to use
- 没有完整参考实现，但能说清"任何合法输出都应满足的性质"。
- 输入空间大（解析器、序列化、状态机、算法），手写用例覆盖不全。
- 需要发现"边界组合"类缺陷。

## Preconditions
- 能定义**性质**（invariant / relation / roundtrip），且性质可自动判定。
- 有输入生成器（generator/arbitrary），能生成合法 + 边界 + 畸形输入。
- 失败时需要**收缩（shrink）**机制把反例缩到最小。

## Procedure
1. 写出性质清单（每条一句可判定的断言）：
   - roundtrip：parse(print(x)) == x
   - 不变量：size ≤ cap、排序后有序、无过期项被返回
   - 幂等：f(f(x)) == f(x)
   - 单调/关系：缩短搜索范围 ⇒ 结果集是原结果的子集（蜕变关系）
2. 写生成器：覆盖合法输入、边界值（空/最大/最小）、畸形输入（截断/乱序/超长）。
3. 固定种子跑；失败时记录种子 + 反例。
4. **收缩**：把反例缩到最小失败输入（QuickCheck 式）。
5. 最小反例转成**确定性回归用例**（不再依赖随机）。
6. 大输入空间配 fuzzing（覆盖率引导）扩面。

## CI integration
- 性质测试的固定种子子集：PR 每次跑。
- 大规模随机（百万级输入、多 seed）：nightly。

## Limitations
- 性质写错比没写更糟：性质若过弱，测试恒绿（见 Iron Law：必须见过它红一次）。
- 收缩器缺失时反例巨大、不可调试——先确保能 shrink。
- 不适合"必须精确匹配某个输出"的场景（那是 golden/差分）。
- 生成器偏置会漏掉真实分布（例：只生成小整数，漏大数溢出）。

## Expected artifacts
- 性质清单（每条对应一个测试名）
- 生成器（种子、分布说明）
- 最小反例 + 种子
- 回归用例（确定性）

## Examples
Cedar：对授权决策写性质（如"显式 deny 永不被 allow 覆盖"）。缓存系统：任意操作序列后容量约束与 TTL 不变量成立。
