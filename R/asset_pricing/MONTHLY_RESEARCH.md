# Fama–MacBeth 与单变量组合扩展

这两个模块迁自用户于 2026-12-01 提供的 `FamaMacBeth_Regression.R` 和 `Univariate_Portfolio.R`，由独立入口运行；不改变原 `run_asset_pricing.R` 的五项分析。第二个模块是组合排序检验，不是 Fama–MacBeth 回归。

## 数据契约

输入为命名数据框列表。所有 `Month` 必须为每月第一天的 R `Date`；`Stkcd` 为六位字符股票代码；股票—月份键、因子月份键必须唯一且非空。数值列允许 NA，不接受无限值；收益、预测收益、RF 和风险因子均为小数。单位由调用者确认，不自动转换。

| 分析 | 输入对象 | 必需字段（除特别说明外均含 Month、Stkcd） |
|---|---|---|
| 两者 | pred_long | PredReturn：目标月预测收益 |
| 两者 | rf_monthly | Month、RF：月无风险收益率，不含 Stkcd |
| Fama–MacBeth | returns_long | Mretwd：目标月实际收益 |
| Fama–MacBeth | beta_long / me_long | BETA / ME |
| Fama–MacBeth | mom_long / rev_long / max_long | MOM / REV / MAX |
| 单变量组合 | trd | Mretwd、Msmvosd：当月收益与月末流通市值 |
| 单变量组合 | ff3 | Month、MKT、SMB、HML |
| 单变量组合 | ff5 | Month、MKT、SMB、HML、RMW、CMA |
| 单变量组合 | carhart4 | Month、MKT、SMB、HML、UMD |

MKT 为市场超额收益。BETA 必须仅用历史信息估计；ME 是上一月末流通市值；MOM 覆盖 t−12 到 t−1；REV 为负的上一月收益；MAX 为上一月最高五个日收益的均值。这些控制变量在上游生成并对齐到目标月，本模块不会从 122 项因子中猜测映射或自动重建。

`pred_long` 的 Month 是收益所属月份。预测须在形成组合时可得；将现有预测宽表转换成长表时，应将形成日映射到所在月第一天，而非整体再移到下个月。日期转换本身不能证明信息可得性，现有完整阶段网络的前视限制仍然适用。

## 使用

安装根目录 renv.lock 的依赖后，可安全 source 模块，再调用函数（source 本身不读数据、不运行分析）：

```r
source("R/asset_pricing/fama_macbeth.R")
inputs <- list(pred_long=pred_long, returns_long=returns_long,
  rf_monthly=rf_monthly, beta_long=beta_long, me_long=me_long,
  mom_long=mom_long, rev_long=rev_long, max_long=max_long)
result <- run_fama_macbeth(inputs)
saveRDS(list(inputs=inputs, config=list(nw_lag=4L)), "fm_inputs.rds")
```

或者在仓库根目录运行，输出目录必须不存在：

```sh
Rscript R/asset_pricing/run_monthly_research.R \
  --analysis fama_macbeth --input /path/to/fm_inputs.rds \
  --output-dir outputs/fama_macbeth

Rscript R/asset_pricing/run_monthly_research.R \
  --analysis univariate_portfolio --input /path/to/portfolio_inputs.rds \
  --output-dir outputs/univariate_portfolio
```

组合输入同样通过 `saveRDS(list(inputs=list(pred_long=..., trd=..., rf_monthly=..., ff3=..., ff5=..., carhart4=...), config=list()), ...)` 准备，其中省略号须替换为实际数据框。每个预测模型单独运行；不自动混合三个模型或强制共同样本。

## 保留的统计口径

- Fama–MacBeth 默认科创板代码 688/689，每月预测变量按 1%/99% 缩尾（不足 10 个有限值不缩尾），不缩尾因变量。六个嵌套规格依次加入 PredReturn、BETA、logME、MOM、REV、MAX；每月最少 max(50, 自变量数+10) 个观测，各规格按自身完整样本回归。另提供完整控制变量下的标准化预测信号规格。
- 组合默认 10 组、每月最少 200 股，预测并列时按股票代码排序；每组少于 10 股发出警告而不删除。EW 和 VW 使用同一分组，VW 只在组内筛选有正的上一自然月末市值的股票并重新加权；不跨缺失月份滞后市值。需要在 trd 中保留首个预测月之前一个月的数据。两种权重的实际股票样本可能不同。
- 各组超额收益减 RF，多空为最高组减最低组，不再减 RF。长仓 Sharpe 用超额收益；多空用原多空收益。最大回撤包含初始净值 1。
- Newey–West 默认 lag=4、prewhite=FALSE、adjust=TRUE，沿用 lmtest 的 t 检验。均值检验至少 8 个月；因子回归至少 max(12, 因子数+5) 月。不同因子模型按各自可用样本估计。
- 新增保护：用于推断的月份不能有内部缺口，避免将不相邻月份压缩后计算 HAC。Fama–MacBeth 共线月份记入审计并跳过；因子回归共线时报错。跳过月份导致推断样本不连续时也报错，应检查数据并显式选择连续区间，不自动填充或插值。

函数 `config` 可覆盖原脚本参数：FM 的 `nw_lag`、`min_cross_section_obs`、`winsorize_predictors`、`winsor_p_low`、`winsor_p_high`、`keep_star_only`；组合的 `n_port`、`min_month_stocks`、`min_group_stocks`、`nw_lag`。未知参数报错。组合不自动限制科创板，需在输入中明确股票范围。

## 输出与验证

FM 输出 `fm_summary.csv`、`monthly_coefficients.csv`、`monthly_regression_audit.csv`，以及 `z_summary.csv`、`z_coefficients.csv`、`z_audit.csv` 和回归面板。组合输出 EW/VW 收益、分组明细、样本数、`portfolio_summary.csv`、`factor_coefficients.csv`、`alpha_summary.csv`。另存完整 `results.rds` 和含配置、输入 MD5、R/包版本的 `manifest.rds`。股票级面板仅保留在本地输出目录。

`Rscript tests/test_monthly_research.R .` 使用合成月度数据验证。当前公开结果为 [47 月论文 FM 诊断对照](../../results/paper_fm_trace_20261202/REPORT.md)，其原月收益和 RF 来源仍有验证边界。下述合成测试继续用于代码验证。

迁移验证：24 个目标月、220 只模拟股票，FM 系数/汇总/标准化规格及 EW/VW 收益、组合绩效、Alpha 与用户提供的原脚本在 1e-12 容差内一致。另检查直接 OLS/NW 参照、滞后市值、重复键、无限值、月份缺口、共线性、CLI 输出与禁止覆盖行为；原五项资产定价测试单独回归验证。

## 接入已整理控制变量工作簿

提供的长表已对齐目标月份，不能再整体滞后。BETA 为最多 60 个月历史、至少 24 个有效月；适配器检查估计结束时间早于目标月。ME 检查 SourceMonth 为上一个月，MOM 采用 t−12 至 t−1 的 12 月累计收益，MAX 采用 MAX5，均不自动替换成其他定义。

```sh
python3 scripts/prepare_fama_macbeth_inputs.py \
  --controls-dir /path/to/FamaMacBeth控制变量 \
  --prepared-dir /path/to/monthly_inputs \
  --output-dir outputs/fama_macbeth/inputs \
  --start-month YYYY-MM --end-month YYYY-MM
Rscript scripts/run_fama_macbeth_files.R \
  --input-dir outputs/fama_macbeth/inputs \
  --output-dir outputs/fama_macbeth/run
```

`controls-dir` 需要 `BETA/BETA_long.xlsx`、`BETA/BETA_样本覆盖与审计.xlsx`（CoverageOverview 页）、`MOM_REV_MAX/ME_long.xlsx` 和 `MOM_REV_MAX/MOM_REV_MAX_long.xlsx`。适配器读取真实单元格范围，处理某些导出文件错误声明为 A1:A1 的情况。

`prepared-dir` 需要三份 `traditional_predictions.csv` / `network_predictions.csv` / `combined_predictions.csv`（Month、Stkcd、PredReturn）、`monthly_returns.csv`（Month、Stkcd、Mretwd）、`monthly_factors.csv`（至少 Month、RF）。均为 UTF-8，日期为 YYYY-MM-01、代码六位字符、收益小数；这些正式输入不随仓库分发。每个输出目录必须不存在，不支持自动覆盖或续跑。原始控制变量、输入 RDS、股票级回归面板保存在本地 outputs；公开结果只包含汇总与逐月回归系数/样本审计。

上述日期占位符须替换为输入数据完整覆盖的起止月份。现有 47 月论文对照是诊断复算，不能在缺少完整 RF 和原月收益数据时直接作为正式超额收益输入。
