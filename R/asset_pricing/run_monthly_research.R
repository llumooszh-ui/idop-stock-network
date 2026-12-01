#!/usr/bin/env Rscript
# Separate entry point: these analyses require additional monthly inputs.
run_monthly_research <- function(analysis, input, output_dir, module_dir) {
  if (!analysis %in% c("fama_macbeth", "univariate_portfolio")) stop("Unknown analysis")
  if (file.exists(output_dir)) stop("Output directory already exists; choose a new directory")
  bundle <- readRDS(input)
  if (!is.list(bundle) || is.null(bundle$inputs)) stop("RDS must contain inputs and optional config")
  env <- new.env(parent=globalenv())
  source(file.path(module_dir, paste0(analysis, ".R")), local=env)
  config <- if(is.null(bundle$config)) list() else bundle$config
  result <- get(paste0("run_", analysis), envir=env)(bundle$inputs, config)
  dir.create(output_dir, recursive=TRUE, showWarnings=FALSE)
  tables <- names(result)[vapply(result, is.data.frame, logical(1))]
  for (name in tables) write.csv(result[[name]], file.path(output_dir, paste0(name,".csv")), row.names=FALSE, fileEncoding="UTF-8")
  saveRDS(result, file.path(output_dir,"results.rds"))
  saveRDS(list(analysis=analysis, config=result$config, input_md5=unname(tools::md5sum(input)),
    R=as.character(getRversion()), packages=vapply(c("dplyr","tidyr","lubridate","sandwich","lmtest"), function(p) as.character(packageVersion(p)), ""),
    outputs=c(paste0(tables,".csv"),"results.rds","manifest.rds"),
    validation="User-supplied monthly tables; availability dates and units must be established upstream"),
    file.path(output_dir,"manifest.rds"))
  invisible(result)
}
monthly_research_main <- function(args=commandArgs(trailingOnly=TRUE)) {
  if ("--help" %in% args) {
    cat("Rscript R/asset_pricing/run_monthly_research.R --analysis fama_macbeth|univariate_portfolio --input bundle.rds --output-dir NEW_DIRECTORY\n")
    return(invisible(NULL))
  }
  if(length(args)!=6L) stop("Required: --analysis, --input, --output-dir; see --help")
  keys <- args[seq(1,6,2)]; values <- args[seq(2,6,2)]
  if(anyDuplicated(keys) || !setequal(keys,c("--analysis","--input","--output-dir"))) stop("Invalid arguments")
  cfg <- setNames(as.list(values), keys)
  script <- sub("^--file=", "", grep("^--file=",commandArgs(),value=TRUE)[1])
  run_monthly_research(cfg[["--analysis"]],cfg[["--input"]],cfg[["--output-dir"]],dirname(normalizePath(script)))
}
if(sys.nframe()==0L) monthly_research_main()
