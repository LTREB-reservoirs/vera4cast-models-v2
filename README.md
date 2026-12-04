# VERA models, version 2

The VERA team's own models for the [VERA Forecasting Challenge, version 2](https://github.com/LTREB-reservoirs/vera4cast-challenge):
nine statistical benchmarks and nine weather models, run every day. They are
registered as ordinary models, not as the challenge's reference baselines (`climatology`,
`persistenceRW` and `mean`, which the challenge makes itself).

| Kind | Models | Needs |
|---|---|---|
| Statistical | `ETS`, `arima_no_covariate`, `fableNNETAR_benchmark`, `vera_prophet`, `EDM`, `chronos2`, `chronos2_quantile`, `monthly_mean`, `persistence_constantSD` | the challenge's targets |
| Weather | `gfs_seamless`, `icon_seamless`, `gem_global`, `ecmwf_ifs025`, `ecmwf_aifs025`, `ukmo_global_ensemble_20km`, `ncep_aigefs025`, `google_weathernext2_ensemble` (air temperature, rain, wind and pressure only), `ecmwf_seasonal_seamless`; and `noaa_gefs_dynamical`, NOAA GEFS from dynamical.org (its own workflow, `gefs.yml`, and backfills) | Open-Meteo |

The model ids are those of version 1, except: `cfs` is now `ecmwf_seasonal_seamless` (Open-Meteo's seasonal API no longer offers NOAA CFS, only ECMWF's, up to 214 days); `ecmwf_ifs04` is now `ecmwf_ifs025` (Open-Meteo no longer fills the old one); `bom_access_global_ensemble` is retired (its data stopped in June 2025); `ncep_aigefs025` and `google_weathernext2_ensemble` are new. The v1 benchmark `fableNNETAR` is `fableNNETAR_benchmark` here, because Mary Lofton's participant model has the id `fableNNETAR`. This repository holds code only: nothing is committed
as a forecast. Each run makes its forecast on the runner, has it checked and uploads it (named `<family>-<date>-<model_id>.parquet`, the bucket route's pattern) to the
challenge's organizers-only submissions folder (`challenge submit`); the challenge's submissions
stage reads it from there like any other file and deletes it once recorded.

```
challenge.yaml         which challenge (its configuration file); everything else is read from it
models.yaml            how each model runs: horizon, ensemble size, training window, shards, binary variables
challenge-model.yaml   the descriptions of the eighteen models (the challenge's model questions)
run_model.R            Rscript run_model.R <model_id> [--date | --from --to] [--shard i/n] [--force]
R/models.R             the nine statistical models, each a function of one series
R/drivers.R            the Open-Meteo downloads and their daily summaries
R/series.R, runner.R, binary.R, challenge.R   finding the series, running a model, writing the file
R/reforecast.R         reforecast sets: their reference dates and the train file of a reference date
Dockerfile             R, Python, PyTorch (CPU) and the pretrained Chronos models
tests/                 offline tests with made-up targets
.github/workflows/     models.yml, drivers.yml (daily), image.yml, check.yml, reforecasts.yml (manual)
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

Secrets beyond the store's key: `CCC_GEMINI_API_KEY` (the Gemini model) and `EDI_ACCESS_KEY` (the FCR
bathymetry of `fDCMdepth_mp`, and the BVR inflow chemistry of `tmwb_inflow`, which leaves it out without the key). Some models read forecasts of other models: `spcond_AR_abp` and
`spcond_RF_abp` read `inflow_gefsClimAED` (still from the v1 archive), and `fdom_AR_dwh`, `fDCMdepth_mp` and
`spcond_RF_abp` read FLARE's water temperature forecasts; when those are missing the model makes nothing that day.

## Reforecasts

The challenge's reforecast sets (`reforecasts` in its configuration, e.g. `vera-water-2024-v1`: weekly
reference dates in 2024) are past dates for which the models forecast from only what was known then. The
`reforecasts` workflow (manual) runs the statistical models for a set: each reference date from the set's
`train` file (the targets the challenge published as known at that reference date, not the real-time targets),
uploaded with `challenge submit --reforecast` to the submissions folder under `reforecasts/<set id>/`.
The challenge scores them on the set's eval files and shows them on its Reforecasts page, and flags a
model whose real-time skill later falls below its reforecast skill. The weather models are not
reforecast: an Open-Meteo forecast cannot be made for a past date.

```sh
DRY_RUN=true Rscript run_model.R ETS --reforecast vera-water-2024-v1 --reference-dates 2024-07-07
Rscript run_model.R monthly_mean --reforecast vera-water-2024-v1 --chunk 1/4   # a quarter of the reference dates
```

The workflow's inputs: the set, a model (blank: all), reference dates (blank: all), `chunks` (reference dates are split
over that many jobs per model and shard, so heavy models stay inside the 6-hour limit), `dry_run` and
`force` (a reference date the challenge has processed is skipped otherwise). Run it after the challenge has
built the set (its `reforecast` workflow), and again after changing a model; the challenge uses each
model's newest submission for each reference date.

## What is forecast

Every variable the challenge configures (`group_vars` of its target groups, daily only), at every
site and position (`z`, `z_ref`) the targets have, up to the smaller of `horizon` (models.yaml)
and the variable's `max_horizon`. A new variable in the challenge is picked up without a change
here. A series is left out when it has fewer than `min_observations` observations or its newest is
older than `max_staleness_days`, which skips variables that ended (silica, for example).

`Bloom_binary_mean` and its `_shallowest` and `_deepest` versions come from the chlorophyll forecast
(`binary:` in models.yaml): the chance that chlorophyll is above 20 ug/L, as a Bernoulli forecast
in a file of its own (a file holds one family). From a quantile forecast (`chronos2_quantile`) the chance is read
from the distribution the challenge scores it with (`quantile_cdf()` in R/binary.R). These variables are never forecast
from their own 0/1 series in the targets (`made_by_conversion()`). Other binary variables are not forecast.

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

## Adding a model

There are three ways in, by how much of the model is yours:

| Kind | You write | Runs in |
|---|---|---|
| A **statistical model of one series** | one R function | the `models` workflow, for every configured variable, site and position |
| A **weather model** from Open-Meteo | a line in models.yaml | the `drivers` workflow |
| **Your own script** (any model, R or Python) | a script that makes one forecast | the `participants` workflow |

Whichever you choose, the model needs an id, a description and a test before it runs every day.

### 1. Choose a model id

Short, with letters, digits, `_`, `.` or `-` (for example `chla_gam_jk`). It must not be the id of another
model in this repository or of a model registered elsewhere in the challenge: ids are compared ignoring case,
`_`, `.` and `-`, so `ETS2` and `ets-2` are the same id, and `fableNNETAR_benchmark` exists so that
`fableNNETAR` could stay with its author. The challenge's baselines (`climatology`, `persistenceRW`, `mean`)
are taken too. An id containing `example` is treated as a test and kept out of the catalog and analyses.

### 2. Describe it in challenge-model.yaml

Add an entry under `models:` (copy one of the same kind): `model_id`, `long_name`, a `description` that says
what the model does, `code_url`, `public_contact`, and the answers to the challenge's questions
(`model_type`, `dynamic`, the sources of uncertainty, ...). The challenge reads this file to describe the
model; a model that is not in it is not accepted. Check it:

```sh
python -m challenge_tools check-model challenge-model.yaml    # "no errors found"
python -m challenge_tools check-model --questions             # the questions and their valid answers
```

### 3a. A statistical model of one series

Write `model_<name>(obs, reference_date, horizon, variable, settings)` in `R/models.R`. It is given one
series: `obs` has the daily observations before the reference date (`datetime`, a Date, and
`observation`); it returns a tibble with `datetime` (the days after the reference date), `family`,
`parameter` and `prediction`, or `NULL` when it cannot forecast the series. Use `normal_rows()` for a
normal distribution (`mu`, `sigma`), `ensemble_rows()` for members, or `quantile_rows()` for quantiles
(`parameter` the level, e.g. `"0.5"`; at least nine levels, including 0.5, with values that do not
decrease as the level increases; see `model_chronos_quantile()`). The runner does the rest: it finds the
series (every daily variable the challenge configures, at every site and position), adds the site, variable,
`z` and `z_ref`, makes the binary variables (`binary:` in models.yaml), writes the file and submits it.

Then add the function to `statistical_models` at the bottom of `R/models.R`, and give the model an entry under
`models:` in models.yaml for anything it does differently from `defaults:` (`horizon`, `n_members`,
`train_days`, `min_observations`, ...). A slow model gets `shards: N`, which splits its series over N
parallel jobs; each job must finish well within GitHub's 6 hours. Add a test to `tests/testthat/test-models.R`.

### 3b. A weather model

Add it under `drivers:` in models.yaml with the Open-Meteo model name as its id and its `horizon` in days
(`product: seasonal` for the seasonal API). A model that lacks some variables needs no setting: variables it
gives only as missing values are left out. To submit only some, list them in `variables:` (the challenge's
names, as for `google_weathernext2_ensemble`). Check the name first: Open-Meteo's models change, and one that
returns nothing for the site fails the job with "No complete forecast days".

### 3c. Your own script

For a model with its own code: put the code in `model_code/<folder>/` (and helpers in `R/<folder>/`), and
make the script do this, from the repository's top folder:

1. `source("R/participant_adapter.R")`, which gives:
   - `reference_date()`: the day to forecast from (`REFERENCE_DATE`, else today). Make **one** forecast for
     it; backfills are made by running the script again for other dates.
   - `v2_targets("Water")` / `v2_targets("Meteorology")`: the targets as published (`z`, `z_ref`), or
     `v1_targets("insitu" | "met" | "inflow")` in the v1 shape (`depth_m`). Use only observations from
     before the reference date.
   - `weather_past(sites, end, days)` and `weather_future(sites, reference, horizon)`: NOAA GEFS from
     dynamical.org, daily, 31 members for the forecast (or `challengetools::weather_history()` and
     `weather_forecast()` for other GEFS variables). `weather_future()` returns `NULL` before the day's run
     is complete: then make nothing and exit quietly.
2. Make a data frame with `model_id`, `reference_datetime`, `datetime`, `site_id`, `variable`, `family`,
   `parameter` and `prediction`, plus the position: `z` and `z_ref` (both, or neither for a variable with no
   position), or a v1 `depth_m`. Rows must be for days **after** the reference date (a row on the reference
   date makes the challenge refuse the file). One family per call.
3. `submit_v2(forecast)`: writes `forecasts/<family>-<date>-<model_id>.parquet`, has the challenge check it
   and uploads it (`DRY_RUN=true` checks only).

Then add an entry to participants.yaml: a `name`, the `script`, its `models`, a `lag_days` if it needs inputs
that are published late (another model's forecast), and the `secrets` it needs. A Python model writes the same
file itself and submits it with `python -m challenge_tools submit <file>` (see `chla_lstm_ed`, which has its
own uv environment and its own job in `.github/workflows/participants.yml`).

### 4. Packages and secrets

An R package the image does not have goes in the Dockerfile (the `install2.r` line). The image's CRAN is a
snapshot from early 2025: a package that needs a newer version is installed the way `ellmer` is. After a
Dockerfile change, wait for the `image` workflow before running the model on GitHub, or the job pulls the old
image. A model that needs a key (an API, EDI) gets a repository secret, passed to its job only: see
`CCC_GEMINI_API_KEY` in `.github/workflows/participants.yml`.

### 5. Test it, then let it run

```sh
export PYTHON=<a Python with challenge-tools>                  # see "Running a model"
DRY_RUN=true Rscript run_model.R <model_id>                       # a statistical or weather model
DRY_RUN=true Rscript model_code/<folder>/<script>.R               # your own script
DRY_RUN=true REFERENCE_DATE=2026-11-15 Rscript model_code/<folder>/<script>.R   # a past date
Rscript tests/testthat.R
```

Each file must end with "no problems found" and "dry run: would upload ...", with the rows you expect kept.
Then open a pull request; after it is merged, dry-run it on GitHub
(`gh workflow run participants -f name=<name> -f dry_run=true`, or `models -f model=<model_id>`) and look at
the job's log. From the next scheduled run it is submitted every day.

## Changing or removing a model

- **Changing a model** changes its forecasts from the next run on; say what changed in its description in
  challenge-model.yaml ("Changes from ...") so its scores can be read in context. Its id stays the same; a
  different model needs a new id.
- **Removing a model**: delete its entry from models.yaml, participants.yaml or `drivers:`, and from
  challenge-model.yaml. Its past forecasts and scores stay in the challenge.
