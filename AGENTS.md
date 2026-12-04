# AGENTS.md

Guidance for anyone (human or AI agent) changing this repository: the VERA team's statistical and
weather models for the VERA Forecasting Challenge v2. Read README.md first.

- **Nothing here decides what is forecast.** Variables, sites, positions and horizons come from the
  challenge's configuration through challengetools; never hard-code them. Run settings are in
  models.yaml.
- **Never upload outside a dry run unless asked.** Uploads go through `submit_file()`, which honours
  `DRY_RUN=true`. Never read or print the S3 key; it is only in the repository's secrets.
- **Forecasts are not committed.** `forecasts/` is ignored; the challenge reads the uploads.
- **One family per file.** A model that makes binary variables writes a second file.
- **Quantile forecasts** (`chronos2_quantile`): at least nine levels including 0.5, values not decreasing with the
  level, and only levels the model was trained on (Chronos clamps beyond them). The challenge's check
  enforces the first two.
- **File names are `<family>[_s<shard>]-<date>-<model_id>.parquet`.** The challenge's bucket route reads the model from the name (`<theme>-<date>-<model_id>`, the first part without `-`); a name that ends in anything else is refused as `invalid`.
- **Model ids are the v1 ids** and are registered in the challenge: do not rename them.
- **Reforecasts train on the set's train file only** (`reforecast_train()`, one reference date at a time), never
  on the real-time targets or another reference date's files: those hold the future. They go under
  `reforecasts/<set id>/` with `submit_file(path, reforecast = id)`, never to the real-time folder.
  Every row has a `reforecast_id` column naming the set (the challenge refuses a reforecast without it).
- A series that fails is logged and skipped; the run fails only when it makes nothing or most
  series fail.
- Tests (`Rscript tests/testthat.R`) run offline on made-up targets. prophet, rEDM and Chronos
  tests skip when their packages are missing; they run in the image.
- The image is built from the Dockerfile; after changing R or Python dependencies, rebuild it
  (`image` workflow) before the daily runs use it.
