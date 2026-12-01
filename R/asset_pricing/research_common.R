# Shared contract for the supplied monthly research extensions.
validate_research_inputs <- function(inputs, schema) {
  if (!is.list(inputs) || is.null(names(inputs)) || anyDuplicated(names(inputs))) stop("inputs must be a uniquely named list")
  for (name in names(schema)) {
    d <- inputs[[name]]; cols <- schema[[name]]
    if (!is.data.frame(d) || !all(cols %in% names(d)) || !nrow(d))
      stop("Missing/nonempty table or required columns: ", name)
    if (!inherits(d$Month, "Date") || anyNA(d$Month) || any(format(d$Month, "%d") != "01"))
      stop(name, ": Month must be Date, first day of month")
    keys <- intersect(c("Month", "Stkcd"), cols)
    if (anyNA(d[keys]) || anyDuplicated(d[keys])) stop(name, ": missing or duplicate keys")
    if ("Stkcd" %in% cols && (!is.character(d$Stkcd) || any(!grepl("^[0-9]{6}$", d$Stkcd))))
      stop(name, ": Stkcd must be six-character stock codes")
    for (v in setdiff(cols, keys))
      if (!is.numeric(d[[v]]) || any(is.infinite(d[[v]]))) stop(name, ": invalid numeric column ", v)
  }
  invisible(TRUE)
}
check_research_months <- function(months) {
  months <- sort(unique(months))
  serial <- as.integer(format(months, "%Y"))*12L + as.integer(format(months, "%m"))
  if (length(serial)>1L && any(diff(serial)!=1L))
    stop("Non-consecutive inference months; choose a contiguous valid sample; gaps must not be compressed")
}
check_research_config <- function(config, defaults) {
  if (!is.list(config) || (length(config) && (is.null(names(config)) || anyDuplicated(names(config)) ||
      any(!names(config) %in% names(defaults))))) stop("Unknown/duplicate configuration option")
  cfg <- modifyList(defaults, config)
  for (n in intersect(names(cfg), c("nw_lag", "min_cross_section_obs", "n_port", "min_month_stocks", "min_group_stocks"))) {
    v <- cfg[[n]]
    if (!is.numeric(v) || length(v)!=1L || !is.finite(v) || v!=floor(v) || v < if(n=="nw_lag")0 else 1)
      stop("Invalid integer: ", n)
  }
  for(n in intersect(names(cfg), c("keep_star_only", "winsorize_predictors")))
    if(!is.logical(cfg[[n]]) || length(cfg[[n]])!=1L || is.na(cfg[[n]])) stop("Invalid flag: ",n)
  if("n_port" %in% names(cfg) && (cfg$n_port<2 || cfg$min_month_stocks<cfg$n_port)) stop("Invalid portfolio sizes")
  if("winsor_p_low" %in% names(cfg) &&
     (!is.numeric(cfg$winsor_p_low) || !is.numeric(cfg$winsor_p_high) ||
      length(cfg$winsor_p_low)!=1L || length(cfg$winsor_p_high)!=1L ||
      !is.finite(cfg$winsor_p_low) || !is.finite(cfg$winsor_p_high) ||
      cfg$winsor_p_low<0 || cfg$winsor_p_high>1 || cfg$winsor_p_low>=cfg$winsor_p_high)) stop("Invalid winsorization probabilities")
  cfg
}
