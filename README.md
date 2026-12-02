# VERA models, version 2

The VERA team's own models for the [VERA Forecasting Challenge, version 2](https://github.com/LTREB-reservoirs/vera4cast-challenge):
eight statistical benchmarks and nine Open-Meteo weather models, run every day. They are
registered as ordinary models, not as the challenge's reference baselines (`climatology`,
`persistenceRW` and `mean`, which the challenge makes itself).

| Kind | Models | Needs |
|---|---|---|
| Statistical | `ETS`, `arima_no_covariate`, `fableNNETAR_benchmark`, `vera_prophet`, `EDM`, `chronos2`, `monthly_mean`, `persistence_constantSD` | the challenge's targets |
| Weather | `gfs_seamless`, `icon_seamless`, `gem_global`, `ecmwf_ifs025`, `ecmwf_aifs025`, `ukmo_global_ensemble_20km`, `ncep_aigefs025`, `google_weathernext2_ensemble` (air temperature, rain, wind and pressure only), `ecmwf_seasonal_seamless` | Open-Meteo |

The model ids are those of version 1, except: `cfs` is now `ecmwf_seasonal_seamless` (Open-Meteo's seasonal API no longer offers NOAA CFS, only ECMWF's, up to 214 days); `ecmwf_ifs04` is now `ecmwf_ifs025` (Open-Meteo no longer fills the old one); `bom_access_global_ensemble` is retired (its data stopped in June 2025); `ncep_aigefs025` and `google_weathernext2_ensemble` are new. The v1 benchmark `fableNNETAR` is `fableNNETAR_benchmark` here, because Mary Lofton's participant model has the id `fableNNETAR`. This repository holds code only: nothing is committed
as a forecast. Each run makes its forecast on the runner, has it checked and uploads it (named `<family>-<date>-<model_id>.parquet`, the bucket route's pattern) to the
challenge's organizers-only submissions folder (`challenge submit`); the challenge's submissions
stage reads it from there like any other file and deletes it once recorded.

```
challenge.yaml         which challenge (its configuration file); everything else is read from it
models.yaml            how each model runs: horizon, ensemble size, training window, shards, binary variables
challenge-model.yaml   the descriptions of the seventeen models (the challenge's model questions)
run_model.R            Rscript run_model.R <model_id> [--date | --from --to] [--shard i/n] [--force]
R/models.R             the eight statistical models, each a function of one series
R/drivers.R            the Open-Meteo downloads and their daily summaries
R/series.R, runner.R, binary.R, challenge.R   finding the series, running a model, writing the file
Dockerfile             R, Python, PyTorch (CPU) and the pretrained Chronos model
tests/                 offline tests with made-up targets
.github/workflows/     models.yml, drivers.yml (daily), image.yml, check.yml
```

## The participants' models

Eighteen more models, by members of the VERA team and their students, come from
[LTREB-reservoirs/vera4cast_models](https://github.com/LTREB-reservoirs/vera4cast_models) (v1). Each keeps its
author's code in `model_code/<folder>/` and `R/<folder>/`, changed only where v2 needs it: the v2 targets
(`z` and `z_ref` instead of `depth_m`), NOAA GEFS weather from dynamical.org instead of the FLARE GEFS files
and Open-Meteo, one forecast per run for `REFERENCE_DATE`, and `submit_v2()` instead of vera4castHelpers. The
shared pieces are in `R/participant_adapter.R`; each script's header says what changed, and the model
descriptions in `challenge-model.yaml` list the bugs fixed from the v1 submissions.

`participants.yaml` lists the scripts, their model ids, a `lag_days` for models whose inputs (another
forecast) arrive late, and the secrets a model needs. The `participants` workflow (13:17 UTC) runs one job per
script; `chla_lstm_ed` (Python) runs in its own uv environment. Run one by hand:

```sh
DRY_RUN=true Rscript model_code/fable_chla/run_workflow.R
DRY_RUN=true REFERENCE_DATE=2026-11-15 Rscript model_code/inflow_aed/inflow_aed.R
```

Secrets beyond the store's key: `CCC_GEMINI_API_KEY` (the Gemini model) and `EDI_ACCESS_KEY` (optional, the
BVR inflow chemistry of `tmwb_inflow`). Some models read forecasts of other models: `spcond_AR_abp` and
`spcond_RF_abp` read `inflow_gefsClimAED` (still from the v1 archive), and `fdom_AR_dwh`, `fDCMdepth_mp` and
`spcond_RF_abp` read FLARE's water temperature forecasts; when those are missing the model makes nothing that day.

## What is forecast

Every variable the challenge configures (`group_vars` of its target groups, daily only), at every
site and position (`z`, `z_ref`) the targets have, up to the smaller of `horizon` (models.yaml)
and the variable's `max_horizon`. A new variable in the challenge is picked up without a change
here. A series is left out when it has fewer than `min_observations` observations or its newest is
older than `max_staleness_days`, which skips variables that ended (silica, for example).

`Bloom_binary_mean` and its `_shallowest` and `_deepest` versions come from the chlorophyll forecast
(`binary:` in models.yaml): the chance that chlorophyll is above 20 ug/L, as a Bernoulli forecast
in a file of its own (a file holds one family). Other binary variables are not forecast.

## Running a model

```sh
DRY_RUN=true Rscript run_model.R monthly_mean               # today; makes and checks the file, uploads nothing
DRY_RUN=true Rscript run_model.R ETS --date 2026-11-01 --shard 1/2
Rscript run_model.R persistence_constantSD --from 2026-11-01 --to 2026-11-30   # a backfill
```

Needs R with the packages in the Dockerfile, and the Python `challenge-tools` (`PYTHON=` names the
interpreter that has it). A real upload needs `S3_ACCESS_KEY_ID` and `S3_SECRET_ACCESS_KEY`.
A forecast the challenge has already processed is skipped (`--force` makes it again); one sent twice
is harmless, the challenge keeps the first. A weather model can only be made for today: a download
is the forecast of the moment.

In Actions, `models` (12:47 UTC) and `drivers` (04:23 UTC) run every day; run them by hand from the
Actions tab with a `model`, a `date` or a `from`/`to` backfill, and `dry_run`.

## Setting up

1. Secrets (Settings, Secrets and variables, Actions): `S3_ACCESS_KEY_ID` and
   `S3_SECRET_ACCESS_KEY`, the key for the challenge's organizers-only submissions folder
   (`bio230121-bucket01/vera4cast-v2/submissions/`). Protect `main` and limit write access to the
   organizers: whoever can change the workflows can use the key.
2. Run **image** once (the build takes a while), then **check**.
3. The registry row `LTREB-reservoirs/vera4cast-models-v2,bucket` is in the challenge's
   `registry/forecast_repos.csv`.
4. Dry-run each workflow (`dry_run`), then turn it loose.

After a new engine release, change `ENGINE_REF` in the Dockerfile and push (the image rebuilds).

## Adding or changing a model

A statistical model is a function in `R/models.R`,
`model_<name>(obs, reference_date, horizon, variable, settings)`, that takes one series and returns a
tibble of `datetime`, `family`, `parameter` and `prediction` (or `NULL`). Register it in
`statistical_models`, give it an entry under `models:` in models.yaml and in challenge-model.yaml,
and add a test. Heavy models are split over parallel jobs with `shards` in models.yaml.
