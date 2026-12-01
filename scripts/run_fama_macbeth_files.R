#!/usr/bin/env Rscript
# Consume CSVs from scripts/prepare_fama_macbeth_inputs.py; keep all raw panels local.
args <- commandArgs(trailingOnly=TRUE)
if ('--help' %in% args) {
  cat('Rscript scripts/run_fama_macbeth_files.R --input-dir PREPARED_DIR --output-dir NEW_DIR\n')
  quit(status=0)
}
if(length(args)!=4L || !setequal(args[c(1,3)],c('--input-dir','--output-dir'))) stop('Required --input-dir and --output-dir; see --help')
cfg <- setNames(as.list(args[c(2,4)]),args[c(1,3)])
input_dir <- normalizePath(cfg[['--input-dir']],mustWork=TRUE)
output_dir <- cfg[['--output-dir']]
if(file.exists(output_dir))stop('Output directory exists')
script <- sub('^--file=','',grep('^--file=',commandArgs(),value=TRUE)[1])
module_dir <- file.path(dirname(dirname(normalizePath(script))),'R','asset_pricing')
source(file.path(module_dir,'run_monthly_research.R'))
read_input <- function(name) {
  path <- file.path(input_dir,paste0(name,'.csv'))
  header <- names(read.csv(path,nrows=0,check.names=FALSE))
  types <- if('Stkcd' %in% header)c(Stkcd='character')else NA
  d <- read.csv(path,colClasses=types,check.names=FALSE)
  d$Month <- as.Date(d$Month)
  d
}
inputs <- setNames(lapply(c('returns_long','rf_monthly','beta_long','me_long','mom_long','rev_long','max_long'),read_input),
  c('returns_long','rf_monthly','beta_long','me_long','mom_long','rev_long','max_long'))
# Output root is created only after all required input tables have been read.
predictions <- setNames(lapply(c('traditional','network','combined'),function(m)read_input(paste0(m,'_predictions'))),c('traditional','network','combined'))
dir.create(output_dir,recursive=TRUE)
for(model in names(predictions)) {
  inputs$pred_long <- predictions[[model]]
  bundle <- file.path(output_dir,paste0(model,'_inputs.rds'))
  saveRDS(list(inputs=inputs,config=list()),bundle)
  run_monthly_research('fama_macbeth',bundle,file.path(output_dir,model),module_dir)
  cat(model,'Fama-MacBeth completed\n')
}
file.copy(file.path(input_dir,'preparation.json'),file.path(output_dir,'preparation.json'))
cat('All three models completed:',output_dir,'\n')
