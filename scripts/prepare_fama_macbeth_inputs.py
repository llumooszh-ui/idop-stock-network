#!/usr/bin/env python3
"""Validate supplied control workbooks and join the existing monthly input contract."""
import argparse
import hashlib
import json
from pathlib import Path
import numpy as np
import openpyxl
import pandas as pd


def read_sheet(path, sheet=None):
    workbook = openpyxl.load_workbook(path, read_only=True, data_only=True)
    try:
        ws = workbook[sheet] if sheet else workbook.worksheets[0]
        # Some exports declare A1:A1 despite containing a complete table.
        ws.reset_dimensions()
        rows = ws.iter_rows(values_only=True)
        columns = next(rows)
        return pd.DataFrame(rows, columns=columns).dropna(how='all')
    finally:
        workbook.close()


def check_keys(frame, stock=True):
    frame['Month'] = pd.to_datetime(frame['Month'], errors='raise')
    if frame.Month.isna().any() or (frame.Month.dt.day != 1).any():
        raise ValueError('Month must be the first day of the target month')
    keys = ['Month']
    if stock:
        if not frame.Stkcd.astype(str).str.fullmatch(r'\d{6}').all():
            raise ValueError('Stkcd must be a six-digit code')
        frame['Stkcd'] = frame.Stkcd.astype(str)
        keys.append('Stkcd')
    if frame.duplicated(keys).any():
        raise ValueError('Duplicate input keys')


def prepare(controls_dir, prepared_dir, output_dir, start, end):
    if output_dir.exists():
        raise FileExistsError(output_dir)
    sources = {}
    def xlsx(relative, sheet=None):
        p = controls_dir / relative
        sources[relative] = hashlib.sha256(p.read_bytes()).hexdigest()
        return read_sheet(p, sheet)
    beta = xlsx('BETA/BETA_long.xlsx')
    me = xlsx('MOM_REV_MAX/ME_long.xlsx')
    other = xlsx('MOM_REV_MAX/MOM_REV_MAX_long.xlsx')
    overview = xlsx('BETA/BETA_样本覆盖与审计.xlsx', 'CoverageOverview')
    definitions = dict(zip(overview.Item, overview.Value))
    if int(definitions['Lookback months']) != 60 or int(definitions['Minimum observations']) != 24:
        raise ValueError('This adapter expects the documented 60-month / 24-observation BETA contract')
    for d in (beta, me, other):
        check_keys(d)
    valid = beta.BETA.notna()
    for col in ['EstimationStart', 'EstimationEnd', 'WindowStart', 'WindowEnd']:
        beta[col] = pd.to_datetime(beta[col])
    prior = beta.Month - pd.offsets.MonthBegin(1)
    if not (beta.WindowEnd == prior).all() or not (beta.WindowStart == beta.Month - pd.DateOffset(months=60)).all():
        raise ValueError('Unexpected BETA target-month alignment')
    if not (beta.loc[valid, 'Nobs'].between(24,60).all() and
            (beta.loc[valid,'EstimationEnd'] < beta.loc[valid,'Month']).all() and
            (beta.loc[valid,'EstimationStart'] >= beta.loc[valid,'WindowStart']).all() and
            (beta.loc[valid,'EstimationEnd'] >= beta.loc[valid,'EstimationStart']).all()):
        raise ValueError('Invalid BETA historical estimation window')
    if not (pd.to_datetime(me.SourceMonth) == me.Month - pd.offsets.MonthBegin(1)).all():
        raise ValueError('ME must already be aligned from the previous month')
    if not np.allclose(other.REV, -other.PreviousMonthReturn, equal_nan=True):
        raise ValueError('REV definition mismatch')
    if not np.allclose(other.MAX, other.MAX5, equal_nan=True):
        raise ValueError('MAX must use the top-five average, not MAX1')
    valid_mom = other.MOM.notna()
    if not ((other.loc[valid_mom,'N_MOM']==12).all() and
            (pd.to_datetime(other.loc[valid_mom,'MOM_End']) == other.loc[valid_mom,'Month']-pd.offsets.MonthBegin(1)).all() and
            (pd.to_datetime(other.loc[valid_mom,'MOM_Start']) == other.loc[valid_mom,'Month']-pd.DateOffset(months=12)).all()):
        raise ValueError('MOM definition/window mismatch')
    if not (other.loc[other.MAX.notna(), 'N_Daily_MAX'] >= 5).all():
        raise ValueError('MAX requires at least five daily returns')
    tables = {'beta_long':beta[['Month','Stkcd','BETA']], 'me_long':me[['Month','Stkcd','ME']]}
    for name in ['MOM','REV','MAX']:
        tables[name.lower()+'_long'] = other[['Month','Stkcd',name]]
    def csv(name):
        p = prepared_dir/name
        sources[name] = hashlib.sha256(p.read_bytes()).hexdigest()
        return pd.read_csv(p,dtype={'Stkcd':str})
    tables['returns_long'] = csv('monthly_returns.csv')
    tables['rf_monthly'] = csv('monthly_factors.csv')[['Month','RF']]
    for name in ['traditional','network','combined']:
        tables[name+'_predictions'] = csv(name+'_predictions.csv')
    expected = pd.date_range(start,end,freq='MS')
    coverage = []
    for name,d in tables.items():
        d = d.copy()
        check_keys(d,stock=name!='rf_monthly')
        d = d.loc[d.Month.between(start,end)].copy()
        if d.empty:
            raise ValueError('Empty selected table: '+name)
        numeric = d.columns.difference(['Month','Stkcd'])
        for col in numeric:
            d[col] = pd.to_numeric(d[col],errors='raise')
            if np.isinf(d[col]).any():raise ValueError('Infinite values: '+name)
        if name=='me_long' and (d.ME.dropna()<=0).any():raise ValueError('Nonpositive ME')
        if name=='rf_monthly' or name.endswith('_predictions'):
            if set(d.Month)!=set(expected):raise ValueError('Incomplete target months: '+name)
        if name=='rf_monthly' and d.RF.isna().any():raise ValueError('Missing RF')
        tables[name]=d
        for month,group in d.groupby('Month'):
            coverage.append({'input':name,'Month':month.strftime('%Y-%m-%d'),'rows':len(group),'complete_rows':int(group[numeric].notna().all(axis=1).sum())})
    output_dir.mkdir(parents=True)
    for name,d in tables.items():d.to_csv(output_dir/(name+'.csv'),index=False)
    pd.DataFrame(coverage).to_csv(output_dir/'input_coverage.csv',index=False)
    audit = {'start':start,'end':end,'months':len(expected),'sources_sha256':sources,
             'beta_lookback_months':60,'beta_min_observations':24,'beta_reestimated':False,
             'control_alignment':'Already target-month aligned; no second lag',
             'MOM':'t-12 through t-1, 12 complete months','REV':'negative previous-month return',
             'MAX':'previous-month top-five average','ME':'supplied prior-month market cap; no rescaling',
             'source_limit':'Historical BETA regression checked through supplied audit fields, not reestimated from its raw RF/market series',
             'outputs':list(tables)}
    (output_dir/'preparation.json').write_text(json.dumps(audit,ensure_ascii=False,indent=2)+'\n')
    return audit

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    for key in ['controls-dir','prepared-dir','output-dir']:parser.add_argument('--'+key,type=Path,required=True)
    parser.add_argument('--start-month',default='2022-04')
    parser.add_argument('--end-month',default='2025-04')
    args=parser.parse_args()
    start=pd.Period(args.start_month,freq='M').start_time
    end=pd.Period(args.end_month,freq='M').start_time
    if start>end:parser.error('start-month must not follow end-month')
    result=prepare(args.controls_dir,args.prepared_dir,args.output_dir,start.strftime('%Y-%m-%d'),end.strftime('%Y-%m-%d'))
    print('Prepared',result['months'],'months:',args.output_dir)
