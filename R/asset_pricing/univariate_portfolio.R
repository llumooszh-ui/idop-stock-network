# Adapted from user-supplied Univariate_Portfolio.R; see THIRD_PARTY_NOTICES.md.
local({
  files <- Filter(Negate(is.null), lapply(sys.frames(), function(f) get0("ofile", envir=f, inherits=FALSE)))
  if (!length(files)) stop("Load this module with source() or use run_monthly_research.R")
  source(file.path(dirname(normalizePath(tail(files, 1)[[1]])), "research_common.R"), local=parent.env(environment()))
})
run_univariate_portfolio <- function(inputs, config=list()) {
  schema <- list(pred_long=c("Month","Stkcd","PredReturn"), trd=c("Month","Stkcd","Mretwd","Msmvosd"), rf_monthly=c("Month","RF"), ff3=c("Month","MKT","SMB","HML"), ff5=c("Month","MKT","SMB","HML","RMW","CMA"), carhart4=c("Month","MKT","SMB","HML","UMD"))
  validate_research_inputs(inputs, schema)
  cfg <- check_research_config(config, list(n_port=10L,min_month_stocks=200L,min_group_stocks=10L,nw_lag=4L))
  list2env(inputs[names(schema)], envir=environment())
  list2env(cfg, envir=environment())
  suppressPackageStartupMessages({library(dplyr); library(tidyr); library(lubridate); library(sandwich); library(lmtest)})
# 1. Monthly decile portfolios (EW and VW)
stopifnot(!anyDuplicated(pred_long[c("Month", "Stkcd")]),
          !anyDuplicated(trd[c("Month", "Stkcd")]),
          !anyDuplicated(rf_monthly["Month"]))

trd <- trd %>%
  arrange(Stkcd, Month) %>%
  group_by(Stkcd) %>%
  mutate(
    PrevMonth = lag(Month),
    Msmvosd_lag_raw = lag(Msmvosd),
    Msmvosd_lag1 = ifelse(
      !is.na(PrevMonth) &
        PrevMonth == (Month %m-% months(1)),
      Msmvosd_lag_raw,
      NA_real_
    )
  ) %>%
  ungroup() %>%
  select(-PrevMonth, -Msmvosd_lag_raw)

panel <- pred_long %>%
  left_join(trd %>% select(Month, Stkcd, Mretwd, Msmvosd_lag1),
            by = c("Month", "Stkcd"))

sort_panel <- panel %>%
  filter(
    !is.na(PredReturn),
    !is.na(Mretwd)
  )

valid_months <- sort_panel %>%
  count(Month, name = "n") %>%
  filter(n >= min_month_stocks) %>%
  pull(Month)

sort_panel <- sort_panel %>%
  filter(Month %in% valid_months)

sort_panel <- sort_panel %>%
  group_by(Month) %>%
  arrange(PredReturn, Stkcd, .by_group = TRUE) %>%
  mutate(
    Decile = ntile(row_number(), n_port)
  ) %>%
  ungroup()

group_counts <- sort_panel %>%
  count(Month, Decile, name = "n_stocks")

if (any(group_counts$n_stocks < min_group_stocks)) {
  warning("Some portfolios contain fewer than the minimum group size.")
}

ew_long <- sort_panel %>%
  group_by(Month, Decile) %>%
  summarise(
    Return = mean(Mretwd, na.rm = TRUE),
    MeanSignal = mean(PredReturn, na.rm = TRUE),
    N = sum(is.finite(Mretwd)),
    .groups = "drop"
  )

ew_returns <- ew_long %>%
  select(Month, Decile, Return) %>%
  pivot_wider(
    names_from = Decile,
    values_from = Return,
    names_prefix = "G"
  ) %>%
  arrange(Month)

for (g in paste0("G", 1:n_port)) {
  if (!(g %in% names(ew_returns))) ew_returns[[g]] <- NA_real_
}

ew_returns <- ew_returns %>%
  mutate(
    LS = .data[[paste0("G", n_port)]] - G1
  ) %>%
  select(
    Month,
    all_of(paste0("G", 1:n_port)),
    LS
  ) %>%
  left_join(rf_monthly %>% select(Month, RF), by = "Month")

for (g in paste0("G", 1:n_port)) {
  ew_returns[[paste0(g, "_excess")]] <-
    ew_returns[[g]] - ew_returns$RF
}

ew_returns$LS_excess <- ew_returns$LS

if (!any(is.finite(ew_returns$LS))) stop("No valid EW long-short returns.")

vw_long <- sort_panel %>%
  filter(
    !is.na(Msmvosd_lag1),
    Msmvosd_lag1 > 0
  ) %>%
  group_by(Month, Decile) %>%
  summarise(
    Return = weighted.mean(
      Mretwd,
      w = Msmvosd_lag1,
      na.rm = TRUE
    ),
    MeanSignal = weighted.mean(
      PredReturn,
      w = Msmvosd_lag1,
      na.rm = TRUE
    ),
    N = sum(is.finite(Mretwd) & is.finite(Msmvosd_lag1)),
    SumLagFloatME = sum(Msmvosd_lag1, na.rm = TRUE),
    .groups = "drop"
  )

vw_returns <- vw_long %>%
  select(Month, Decile, Return) %>%
  pivot_wider(
    names_from = Decile,
    values_from = Return,
    names_prefix = "G"
  ) %>%
  arrange(Month)

for (g in paste0("G", 1:n_port)) {
  if (!(g %in% names(vw_returns))) vw_returns[[g]] <- NA_real_
}

vw_returns <- vw_returns %>%
  mutate(
    LS = .data[[paste0("G", n_port)]] - G1
  ) %>%
  select(
    Month,
    all_of(paste0("G", 1:n_port)),
    LS
  ) %>%
  left_join(rf_monthly %>% select(Month, RF), by = "Month")

for (g in paste0("G", 1:n_port)) {
  vw_returns[[paste0(g, "_excess")]] <-
    vw_returns[[g]] - vw_returns$RF
}

vw_returns$LS_excess <- vw_returns$LS

if (!any(is.finite(vw_returns$LS))) warning("No valid VW long-short returns.")

check_research_months(ew_returns$Month)
check_research_months(vw_returns$Month)

# 2. Newey-West mean tests and portfolio performance
nw_mean_test <- function(x, lag = 4L) {
  x <- as.numeric(x)
  valid_idx <- which(is.finite(x))
  if(length(valid_idx)>1L && any(diff(valid_idx)!=1L)) stop("Internal missing months in inference series")
  x <- x[is.finite(x)]

  if (length(x) < 8) {
    return(
      data.frame(
        mean = NA_real_,
        se = NA_real_,
        t = NA_real_,
        p = NA_real_,
        n = length(x)
      )
    )
  }

  fit <- lm(x ~ 1)

  V <- sandwich::NeweyWest(
    fit,
    lag = lag,
    prewhite = FALSE,
    adjust = TRUE
  )

  ct <- lmtest::coeftest(fit, vcov. = V)

  data.frame(
    mean = unname(coef(fit)[1]),
    se   = unname(sqrt(diag(V))[1]),
    t    = unname(ct[1, "t value"]),
    p    = unname(ct[1, "Pr(>|t|)"]),
    n    = length(x)
  )
}

max_drawdown <- function(r) {
  r <- as.numeric(r)
  r <- r[is.finite(r)]

  if (length(r) == 0) return(NA_real_)

  wealth <- cumprod(1 + r)
  peak <- cummax(c(1, wealth))[-1]
  dd <- wealth / peak - 1

  min(dd, na.rm = TRUE)
}

portfolio_performance <- function(r, rf = NULL, zero_cost = FALSE) {
  r <- as.numeric(r)

  if (zero_cost) {
    valid <- is.finite(r)
    rr <- r[valid]
    er <- rr
  } else {
    if (is.null(rf)) stop("RF is required for long-only Sharpe ratios.")

    rf <- as.numeric(rf)
    valid <- is.finite(r) & is.finite(rf)
    rr <- r[valid]
    er <- rr - rf[valid]
  }

  n <- length(rr)

  if (n == 0) {
    return(
      data.frame(
        n = 0,
        mean_monthly_return = NA,
        cumulative_return = NA,
        annualized_return_CAGR = NA,
        annualized_volatility = NA,
        annualized_sharpe = NA,
        maximum_drawdown = NA,
        positive_return_ratio = NA
      )
    )
  }

  cumulative_return <- prod(1 + rr) - 1

  annualized_return_CAGR <-
    ifelse(
      prod(1 + rr) > 0,
      prod(1 + rr)^(12 / n) - 1,
      NA_real_
    )

  annualized_volatility <-
    ifelse(n > 1, sd(rr, na.rm = TRUE) * sqrt(12), NA_real_)

  annualized_sharpe <-
    ifelse(
      length(er) > 1 && sd(er, na.rm = TRUE) > 0,
      mean(er, na.rm = TRUE) / sd(er, na.rm = TRUE) * sqrt(12),
      NA_real_
    )

  data.frame(
    n = n,
    mean_monthly_return = mean(rr, na.rm = TRUE),
    cumulative_return = cumulative_return,
    annualized_return_CAGR = annualized_return_CAGR,
    annualized_volatility = annualized_volatility,
    annualized_sharpe = annualized_sharpe,
    maximum_drawdown = max_drawdown(rr),
    positive_return_ratio = mean(rr > 0, na.rm = TRUE)
  )
}

summarise_portfolios <- function(port_returns, weighting) {

  portfolios <- c(paste0("G", 1:n_port), "LS")

  out <- list()

  for (pname in portfolios) {

    raw_r <- port_returns[[pname]]

    if (pname == "LS") {
      excess_r <- raw_r
      zero_cost <- TRUE
    } else {
      excess_r <- raw_r - port_returns$RF
      zero_cost <- FALSE
    }

    raw_test <- nw_mean_test(raw_r, lag = nw_lag)
    excess_test <- nw_mean_test(excess_r, lag = nw_lag)

    perf <- portfolio_performance(
      r = raw_r,
      rf = if (zero_cost) NULL else port_returns$RF,
      zero_cost = zero_cost
    )

    out[[pname]] <- data.frame(
      Weighting = weighting,
      Portfolio = pname,

      MeanRawReturn = raw_test$mean,
      NW_SE_Raw = raw_test$se,
      NW_t_Raw = raw_test$t,
      NW_p_Raw = raw_test$p,

      MeanExcessReturn = excess_test$mean,
      NW_SE_Excess = excess_test$se,
      NW_t_Excess = excess_test$t,
      NW_p_Excess = excess_test$p,

      N_months = perf$n,
      CumulativeReturn = perf$cumulative_return,
      AnnualizedReturn_CAGR = perf$annualized_return_CAGR,
      AnnualizedVolatility = perf$annualized_volatility,
      AnnualizedSharpe = perf$annualized_sharpe,
      MaximumDrawdown = perf$maximum_drawdown,
      PositiveReturnRatio = perf$positive_return_ratio
    )
  }

  bind_rows(out)
}

summary_ew <- summarise_portfolios(ew_returns, "EW")
summary_vw <- summarise_portfolios(vw_returns, "VW")

portfolio_summary <- bind_rows(summary_ew, summary_vw)

# 3. Risk adjustment: CAPM, FF3, FF5 and Carhart4
run_factor_model <- function(port_returns, factors, rhs_vars,
                             model_name, weighting, lag = 4L) {
  stopifnot(!anyDuplicated(factors["Month"]))
  portfolios <- c(paste0("G", 1:n_port), "LS")
  dat <- port_returns %>%
    select(Month, all_of(portfolios), RF) %>%
    left_join(factors %>% select(Month, all_of(rhs_vars)), by = "Month") %>%
    arrange(Month)

  out <- list()
  for (pname in portfolios) {
    y <- if (pname == "LS") dat[[pname]] else dat[[pname]] - dat$RF
    reg_dat <- data.frame(y = y, dat[, rhs_vars, drop = FALSE])
    valid <- complete.cases(reg_dat)
    check_research_months(dat$Month[valid])
    reg_dat <- reg_dat[valid, , drop = FALSE]
    if (nrow(reg_dat) < max(12L, length(rhs_vars) + 5L)) next

    fit <- lm(reformulate(rhs_vars, response = "y"), data = reg_dat)
    if(fit$rank < length(coef(fit))) stop("Rank-deficient factor regression: ", model_name, "/", pname)
    V <- NeweyWest(fit, lag = min(lag, nobs(fit) - 1L),
                  prewhite = FALSE, adjust = TRUE)
    ct <- coeftest(fit, vcov. = V)

    out[[pname]] <- data.frame(
      Weighting = weighting, Model = model_name, Portfolio = pname,
      Term = rownames(ct), Estimate = as.numeric(ct[, 1]),
      NW_SE = as.numeric(ct[, 2]), NW_t = as.numeric(ct[, 3]),
      NW_p = as.numeric(ct[, 4]), N = nobs(fit),
      Adj_R2 = summary(fit)$adj.r.squared, row.names = NULL
    )
  }
  bind_rows(out)
}

models <- list(
  CAPM = list(data = ff3, vars = c("MKT")),
  FF3 = list(data = ff3, vars = c("MKT", "SMB", "HML")),
  FF5 = list(data = ff5, vars = c("MKT", "SMB", "HML", "RMW", "CMA")),
  Carhart4 = list(data = carhart4, vars = c("MKT", "SMB", "HML", "UMD"))
)

returns <- list(EW = ew_returns, VW = vw_returns)
results <- list()
for (w in names(returns)) {
  for (m in names(models)) {
    results[[paste(w, m, sep = "_")]] <- run_factor_model(
      returns[[w]], models[[m]]$data, models[[m]]$vars, m, w, nw_lag
    )
  }
}
factor_coefficients <- bind_rows(results)
if (nrow(factor_coefficients) == 0L) stop("No valid factor regressions.")

alpha_summary <- factor_coefficients %>%
  filter(Term == "(Intercept)") %>%
  transmute(Weighting, Model, Portfolio, Alpha = Estimate,
            NW_SE, NW_t, NW_p, N, Adj_R2)

  list(portfolio_summary=portfolio_summary, alpha_summary=alpha_summary, factor_coefficients=factor_coefficients, ew_returns=ew_returns, vw_returns=vw_returns, ew_groups=ew_long, vw_groups=vw_long, group_counts=group_counts, assigned_panel=sort_panel, config=cfg)
}
