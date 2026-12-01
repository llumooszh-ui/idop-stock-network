# 当前输入输出依赖表

更新：2026-11-16。路径相对于仓库根目录；示例 outputs 路径不是已附正式数据。[历史依赖调查](archive/input-output-dependencies.md)另存归档。

| 阶段 | 必要输入 | 主要产物 | 下游 |
|---|---|---|---|
| effects 重建 | 分层/阶段 effects RDS、日期与节点信息；可选日历 | 日期命名的逐日权重矩阵 RDS、验证信息 | features、无向变换 |
| 新网络训练 | 价格及分层/阶段定义、训练参数 | 阶段结果及重建产物 | 同上；正式数据版本仍需锁定 |
| 无向或相关网络 | 有向矩阵；或阶段对象、价格和节点参考 | 对应对照矩阵 RDS | 同一 features 入口 |
| 网络特征 | 矩阵、日收益宽表、Date/stock 样本键、可选日历 | network_features.csv、字段字典、质量报告及 manifest | prediction；合并特征需另行准备 |
| 预测 | 特征长表；缺标签时 target-source；可选日历 | predictions.csv、重要性、manifest | evaluation；月频可接资产定价 |
| 预测评估 | 两份同频预测宽表、真实日收益宽表 | model_summary、period_metrics、差异检验、共同样本、manifest | 模型比较报告 |
| 资产定价 | 三份月频预测、真实日收益；Alpha 另需月度风险因子 | 组合/多空/Alpha/成本/状态表图及 manifest | 经济价值分析 |
| 实验编排 | JSON 配置、准备好的特征和真实收益 | prediction、evaluation、logs、run_manifest | 不调用 R 网络或资产定价 |
| 合成示例 | 随机种子 | 三类演示特征、收益、日历、daily/monthly 配置 | 验证 Python 流程 |

## 数据契约

| 对象 | 约定 |
|---|---|
| 权重 | W[t][i,j]：行 i 为来源、列 j 为接收者；重建去自环、保留符号、层内列 L1、合并后列 L1 |
| 特征长表 | Date、stock 主键唯一；target_return 为该日小数收益；其余列全部作为数值特征 |
| 正式网络字段 | 89 项：SC 26、NP 20（含 5 中心性）、ND 38、NWR 5；加三个标识/标签列共 92 列 |
| 股票标识 | 所有文件需使用同一名称/代码体系；Python 按字符串保留前导零，不自动映射名称 |
| 收益宽表 | 首列日期，其余列股票，0.01 表示 1%；输入不得混入说明行；各入口编码参数分别配置 |
| 日频预测 | Date=t 是当日目标收益日期；特征应已在上游滞后 |
| 月频预测 | Date 是形成月首交易日；目标是同一自然月复合收益，不是后一个月 |
| 风险因子 | 月度字段与单位见 asset_pricing README；必须显式 factor-units，不推断百分比 |

## 时间和样本衔接

1. features 的主体指标滞后一次；NWR 使用 R[t−1]、W[t−2]，中心性使用前一矩阵日期。预测不再次滞后。主体按股票前一观察值滞后，在重新进入样本时不一定是前一个市场交易日。
2. 日频预测训练数据严格早于该月首个实际预测日；月频使用此前月份。预测和评估默认排除最后观察月，资产定价并不自动共享该排除规则，须对齐范围。
3. 自然月有效收益覆盖率默认 80%；预测标签来自因子表中的日收益，评估和资产定价来自独立收益宽表。数据来源和日历不同会造成标签差异，必须核对。
4. evaluation 每个配对使用共同股票—日期样本；资产定价默认各模型独立样本（per_model），提供 common 选项。两者不同是明确的研究口径，不是接口故障。
5. 完整阶段网络可能含阶段后续信息；下游滞后和共同样本比较不能消除这个限制。

模块的精确参数与文件名见各 README；正式 1210 日检查应在 network/features 层显式设置，不套用到合成示例。

## 2026-12-01 月频研究扩展

`R/asset_pricing/run_monthly_research.R` 调用 `fama_macbeth.R` 或 `univariate_portfolio.R`；共享校验位于 `research_common.R`。输入为月度预测、实际收益、RF、控制变量或市值/风险因子的命名列表 RDS；输出回归系数、NW 推断、审计或 EW/VW 组合收益、Alpha 与运行记录。来自用户提供的 FamaMacBeth_Regression.R、Univariate_Portfolio.R。详见 [数据与运行契约](../R/asset_pricing/MONTHLY_RESEARCH.md)。正式数据尚未运行。
