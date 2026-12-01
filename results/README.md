# 正式实验发布结果

包含 2026-11-17 完成的日频预测/评估、月频预测/资产定价与共同样本稳健性检验。

- [日频报告](formal_20261117_daily/REPORT.md)
- [月频报告](formal_20261117_monthly/REPORT.md)
- [共同样本报告](formal_20261117_monthly/asset_pricing_common/ROBUSTNESS_REPORT.md)

保留预测宽表、因子重要性、逐期汇总指标、组合层级结果、回归结果、图形及清理过路径的 JSON 记录。release-files.json 记录发布副本的 SHA256。

不分发原始行情/因子表、逐股票真实收益样本、组合个股分配表、包含原始风险因子的回归样本和本地 RDS manifest。报告中若提及这些文件，它们仅在原本机 outputs 目录中存在。本机绝对路径已在 JSON 副本中替换；这些配置用于记录参数，运行前须指定本地授权数据路径。原模块 manifest 内的文件哈希对应原运行产物；发布副本以 release-files.json 为准。

完整阶段网络的前视、事后样本筛选和成本模型限制仍然适用，不将回测结果表述为可直接实现的交易收益。

- [正式无向与相关网络对照（2026-11-19）](network_benchmarks_20261119/REPORT.md)：保存输入审计、四模型重训和四组共同样本评价；含线程差异诊断，未重算完整上游特征。

- [正式 Fama–MacBeth 与单变量组合（2026-12-01）](monthly_research_20261201/REPORT.md)：2022-04—2025-04 的三模型 FM、EW/VW 与 CAPM/FF3/FF5/Carhart4；使用用户提供的正式控制变量。
