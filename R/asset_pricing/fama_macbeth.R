# Adapted from user-supplied FamaMacBeth_Regression.R; see THIRD_PARTY_NOTICES.md.
local({
  files <- Filter(Negate(is.null), lapply(sys.frames(), function(f) get0("ofile", envir=f, inherits=FALSE)))
  if (!length(files)) stop("Load this module with source() or use run_monthly_research.R")
  source(file.path(dirname(normalizePath(tail(files, 1)[[1]])), "research_common.R"), local=parent.env(environment()))
})
run_fama_macbeth <- function(inputs, config=list()) {
  schema <- list(pred_long=c("Month","Stkcd","PredReturn"), returns_long=c("Month","Stkcd","Mretwd"), rf_monthly=c("Month","RF"), beta_long=c("Month","Stkcd","BETA"), me_long=c("Month","Stkcd","ME"), mom_long=c("Month","Stkcd","MOM"), rev_long=c("Month","Stkcd","REV"), max_long=c("Month","Stkcd","MAX"))
  validate_research_inputs(inputs, schema)
  cfg <- check_research_config(config, list(nw_lag=4L,min_cross_section_obs=50L,winsorize_predictors=TRUE,winsor_p_low=0.01,winsor_p_high=0.99,keep_star_only=TRUE))
  list2env(inputs[names(schema)], envir=environment())
  list2env(cfg, envir=environment())
  suppressPackageStartupMessages({library(dplyr); library(tidyr); library(lubridate); library(sandwich); library(lmtest)})
# 1. Panel construction
stock_inputs <- list(pred_long, returns_long, beta_long, me_long,
                     mom_long, rev_long, max_long)
keys <- c("Month", "Stkcd")
for (dat in stock_inputs) {
  stopifnot(!anyNA(dat[keys]), !anyDuplicated(dat[keys]))
}
stopifnot(!anyNA(rf_monthly$Month), !anyDuplicated(rf_monthly$Month))

pred_long <- pred_long %>%
  select(Month, Stkcd, PredReturn) %>%
  filter(is.finite(PredReturn))
if (keep_star_only) {
  pred_long <- pred_long %>% filter(grepl("^(688|689)[0-9]{3}$", Stkcd))
}

excess_return_long <- returns_long %>%
  select(Month, Stkcd, Mretwd) %>%
  filter(is.finite(Mretwd)) %>%
  left_join(select(rf_monthly, Month, RF), by = "Month") %>%
  mutate(ExcessRet = Mretwd - RF)

fm_panel <- pred_long %>%
  left_join(excess_return_long, by = keys) %>%
  left_join(select(beta_long, all_of(keys), BETA), by = keys) %>%
  left_join(select(me_long, all_of(keys), ME), by = keys) %>%
  left_join(select(mom_long, all_of(keys), MOM), by = keys) %>%
  left_join(select(rev_long, all_of(keys), REV), by = keys) %>%
  left_join(select(max_long, all_of(keys), MAX), by = keys) %>%
  mutate(logME = log(ifelse(is.finite(ME) & ME > 0, ME, NA_real_))) %>%
  arrange(Month, Stkcd)

# 2. Monthly cross-sectional winsorization (predictors only)
winsor_vec <- function(x, p_low = 0.01, p_high = 0.99) {
  x <- as.numeric(x)
  valid <- is.finite(x)
  if (sum(valid) < 10L) return(x)
  q <- quantile(x[valid], c(p_low, p_high), na.rm = TRUE, names = FALSE)
  x[valid] <- pmin(pmax(x[valid], q[1]), q[2])
  x
}

predictors <- c("PredReturn", "BETA", "logME", "MOM", "REV", "MAX")
fm_panel <- fm_panel %>%
  group_by(Month) %>%
  mutate(across(all_of(predictors),
                ~ if (winsorize_predictors) {
                  winsor_vec(.x, winsor_p_low, winsor_p_high)
                } else .x,
                .names = "{.col}_w")) %>%
  ungroup()

# 3. Nested model specifications
reg_vars <- paste0(predictors, "_w")
model_specs <- setNames(lapply(seq_along(reg_vars),
                              function(k) reg_vars[seq_len(k)]),
                        paste0("M", seq_along(reg_vars)))

# 4. First stage: monthly cross-sectional OLS
run_monthly_cross_sections <- function(panel, x_vars, model_name) {
  months <- sort(unique(panel$Month))
  coef_list <- audit_list <- vector("list", length(months))
  fml <- reformulate(x_vars, response = "ExcessRet")
  min_required <- max(min_cross_section_obs, length(x_vars) + 10L)

  for (tt in seq_along(months)) {
    month_t <- months[tt]
    dat <- panel %>%
      filter(Month == month_t) %>%
      select(Month, Stkcd, ExcessRet, all_of(x_vars)) %>%
      filter(complete.cases(.))
    n_reg <- nrow(dat)

    if (n_reg < min_required) {
      audit_list[[tt]] <- data.frame(Month = month_t, Model = model_name,
        N = n_reg, Adj_R2 = NA_real_, Status = "Skipped: insufficient N")
      next
    }

    fit <- lm(fml, data = dat)
    if (fit$rank < length(coef(fit))) {
      audit_list[[tt]] <- data.frame(Month=month_t, Model=model_name, N=n_reg, Adj_R2=NA_real_, Status="Skipped: rank deficient")
      next
    }
    coefs <- coef(fit)
    adj_r2 <- summary(fit)$adj.r.squared
    coef_list[[tt]] <- data.frame(Month = month_t, Model = model_name,
      Term = names(coefs), Coefficient = as.numeric(coefs),
      N = n_reg, Adj_R2 = adj_r2)
    audit_list[[tt]] <- data.frame(Month = month_t, Model = model_name,
      N = n_reg, Adj_R2 = adj_r2, Status = "OK")
  }

  list(coefficients = bind_rows(coef_list), audit = bind_rows(audit_list))
}

fm_first_stage <- lapply(names(model_specs), function(m) {
  run_monthly_cross_sections(fm_panel, model_specs[[m]], m)
})
names(fm_first_stage) <- names(model_specs)
monthly_coefficients <- bind_rows(lapply(fm_first_stage, `[[`, "coefficients"))
monthly_regression_audit <- bind_rows(lapply(fm_first_stage, `[[`, "audit"))
if (!nrow(monthly_coefficients)) stop("No valid monthly cross-sectional regressions; check universe, sample size and rank")

# 5. Second stage: mean coefficients and Newey-West inference
nw_mean_test <- function(x, lag = 4L) {
  x <- as.numeric(x)
  x <- x[is.finite(x)]
  if (length(x) < 8L) {
    return(data.frame(Estimate = NA_real_, NW_SE = NA_real_,
      NW_t = NA_real_, NW_p = NA_real_, N_months = length(x)))
  }
  fit <- lm(x ~ 1)
  V <- NeweyWest(fit, lag = min(as.integer(lag), length(x) - 1L),
                 prewhite = FALSE, adjust = TRUE)
  ct <- coeftest(fit, vcov. = V)
  data.frame(Estimate = unname(coef(fit)[1]), NW_SE = sqrt(V[1, 1]),
    NW_t = unname(ct[1, 3]), NW_p = unname(ct[1, 4]), N_months = length(x))
}

summarise_fm_model <- function(coef_df, audit_df, model_name, lag = 4L) {
  if (nrow(coef_df) == 0L) return(data.frame())
  model_coef <- coef_df %>% filter(Model == model_name) %>% arrange(Month)
  if (nrow(model_coef) == 0L) return(data.frame())
  model_audit <- audit_df %>% filter(Model == model_name, Status == "OK")

  result <- bind_rows(lapply(unique(model_coef$Term), function(term_i) {
    term_data <- model_coef %>% filter(Term == term_i)
    check_research_months(term_data$Month[is.finite(term_data$Coefficient)])
    x <- term_data$Coefficient
    cbind(data.frame(Model = model_name, Term = term_i), nw_mean_test(x, lag))
  }))
  result$Mean_Adj_R2 <- mean(model_audit$Adj_R2, na.rm = TRUE)
  result$Mean_N <- mean(model_audit$N, na.rm = TRUE)
  result
}

fm_summary <- bind_rows(lapply(names(model_specs), function(m) {
  summarise_fm_model(monthly_coefficients, monthly_regression_audit, m, nw_lag)
}))

# 6. Supplementary specification: standardized prediction signal
fm_panel_z <- fm_panel %>%
  group_by(Month) %>%
  mutate(Pred_z = ifelse(is.finite(PredReturn_w) &
                          sd(PredReturn_w, na.rm = TRUE) > 0,
                        (PredReturn_w - mean(PredReturn_w, na.rm = TRUE)) /
                          sd(PredReturn_w, na.rm = TRUE), NA_real_)) %>%
  ungroup()

z_spec <- c("Pred_z", reg_vars[-1])
z_first_stage <- run_monthly_cross_sections(fm_panel_z, z_spec, "M6_ZscorePred")
z_summary <- summarise_fm_model(z_first_stage$coefficients,
                                z_first_stage$audit, "M6_ZscorePred", nw_lag)

  list(fm_summary=fm_summary, monthly_coefficients=monthly_coefficients, monthly_regression_audit=monthly_regression_audit, z_summary=z_summary, z_coefficients=z_first_stage$coefficients, z_audit=z_first_stage$audit, fm_panel=fm_panel, config=cfg)
}
