args <- commandArgs(trailingOnly=TRUE)
root <- normalizePath(if(length(args)) args[1] else '.')
source(file.path(root,'R/asset_pricing/fama_macbeth.R'))
source(file.path(root,'R/asset_pricing/univariate_portfolio.R'))
source(file.path(root,'R/asset_pricing/run_monthly_research.R'))
set.seed(112)
months <- seq(as.Date('2019-01-01'),by='month',length.out=25)
panel <- expand.grid(Stkcd=sprintf('688%03d',1:220),Month=months,stringsAsFactors=FALSE)
n <- nrow(panel)
panel$PredReturn <- rnorm(n,0,.03)
panel$Mretwd <- .005+.5*panel$PredReturn+rnorm(n,0,.05)
panel$Msmvosd <- exp(rnorm(n,10,1))
pred <- panel[panel$Month>months[1],c('Month','Stkcd','PredReturn')]
rf <- data.frame(Month=months,RF=.002)
factors <- data.frame(Month=months,MKT=rnorm(25,0,.03),SMB=rnorm(25,0,.02),HML=rnorm(25,0,.02),RMW=rnorm(25,0,.02),CMA=rnorm(25,0,.02),UMD=rnorm(25,0,.02))
fm_inputs <- list(pred_long=pred,returns_long=panel[c('Month','Stkcd','Mretwd')],rf_monthly=rf)
for(pair in list(c('beta_long','BETA'),c('me_long','ME'),c('mom_long','MOM'),c('rev_long','REV'),c('max_long','MAX'))) {
 d <- panel[c('Month','Stkcd')]; d[[pair[2]]] <- if(pair[2]=='ME')panel$Msmvosd else rnorm(n)
 fm_inputs[[pair[1]]] <- d
}
p_inputs <- list(pred_long=pred,trd=panel[c('Month','Stkcd','Mretwd','Msmvosd')],rf_monthly=rf,ff3=factors,ff5=factors,carhart4=factors)
f <- run_fama_macbeth(fm_inputs)
p <- run_univariate_portfolio(p_inputs)
stopifnot(nrow(f$fm_summary)==27L,nrow(f$z_summary)==7L,all(f$monthly_regression_audit$Status=='OK'),nrow(p$alpha_summary)==88L)
# Direct OLS and NW reference for the first specification.
first <- f$fm_panel[f$fm_panel$Month==months[2],]
reference <- coef(lm(ExcessRet~PredReturn_w,data=first))
actual <- subset(f$monthly_coefficients,Month==months[2] & Model=='M1')
stopifnot(isTRUE(all.equal(unname(reference),actual$Coefficient)))
x <- subset(f$monthly_coefficients,Model=='M1' & Term=='PredReturn_w')$Coefficient
fit <- lm(x~1); ref <- lmtest::coeftest(fit,vcov.=sandwich::NeweyWest(fit,lag=4,prewhite=FALSE,adjust=TRUE))
stopifnot(abs(subset(f$fm_summary,Model=='M1' & Term=='PredReturn_w')$NW_SE-ref[1,2])<1e-12)
# Independently check first-month EW/VW and lagged market cap.
a <- subset(p$assigned_panel,Month==months[2] & Decile==1)
w <- panel$Msmvosd[match(paste(a$Stkcd,months[1]),paste(panel$Stkcd,panel$Month))]
stopifnot(abs(p$ew_returns$G1[1]-mean(a$Mretwd))<1e-12,abs(p$vw_returns$G1[1]-weighted.mean(a$Mretwd,w))<1e-12,
 all(abs(p$ew_returns$LS-(p$ew_returns$G10-p$ew_returns$G1))<1e-12),all(p$ew_returns$LS_excess==p$ew_returns$LS))
expect_error <- function(expr) stopifnot(inherits(tryCatch({force(expr);NULL},error=function(e)e),'error'))
bad <- fm_inputs; bad$pred_long <- rbind(pred,pred[1,]); expect_error(run_fama_macbeth(bad))
bad <- fm_inputs; bad$pred_long$PredReturn[1] <- Inf; expect_error(run_fama_macbeth(bad))
expect_error(run_fama_macbeth(fm_inputs,list(unknown=TRUE)))
bad <- fm_inputs; bad$pred_long <- subset(pred,Month!=months[12]); expect_error(run_fama_macbeth(bad))
bad <- fm_inputs; bad$beta_long$BETA <- 1
rank_result <- run_fama_macbeth(bad)
stopifnot(any(rank_result$monthly_regression_audit$Status=='Skipped: rank deficient'))
# Missing preceding month must not borrow an older market capitalization.
bad <- p_inputs; bad$trd <- subset(bad$trd,!(Stkcd=='688001' & Month==months[1]))
missing_cap <- run_univariate_portfolio(bad)
stopifnot(is.na(subset(missing_cap$assigned_panel,Month==months[2] & Stkcd=='688001')$Msmvosd_lag1))
tmp <- tempfile('monthly-research-');dir.create(tmp)
saveRDS(list(inputs=fm_inputs),file.path(tmp,'fm.rds'))
saveRDS(list(inputs=p_inputs),file.path(tmp,'portfolio.rds'))
for(analysis in c('fama_macbeth','univariate_portfolio')) {
 input <- file.path(tmp,if(analysis=='fama_macbeth')'fm.rds' else 'portfolio.rds')
 output <- file.path(tmp,analysis)
 status <- system2(file.path(R.home('bin'),'Rscript'),c(shQuote(file.path(root,'R/asset_pricing/run_monthly_research.R')),'--analysis',analysis,'--input',shQuote(input),'--output-dir',shQuote(output)))
 stopifnot(status==0,file.exists(file.path(output,'manifest.rds')))
 expect_error(run_monthly_research(analysis,input,output,file.path(root,'R/asset_pricing')))
}
# Optional local migration audit against supplied originals (not required by CI).
if(length(args)>1) {
 for(item in list(list(file='FamaMacBeth_Regression.R',inputs=fm_inputs,result=f,fields=c('fm_summary','monthly_coefficients','z_summary')),list(file='Univariate_Portfolio.R',inputs=p_inputs,result=p,fields=c('portfolio_summary','alpha_summary','ew_returns','vw_returns')))) {
  e <- list2env(item$inputs,parent=globalenv());source(file.path(args[2],item$file),local=e)
  for(name in item$fields) stopifnot(isTRUE(all.equal(as.data.frame(item$result[[name]]),as.data.frame(e[[name]]),tolerance=1e-12)))
 }
 cat('Original scripts parity passed.\n')
}
unlink(tmp,recursive=TRUE)
cat('Monthly research tests passed.\n')
