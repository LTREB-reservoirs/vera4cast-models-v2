# Workflow script
# Author: Mary Lofton
# Date: 12OCT23

# Purpose: run forecasting workflow for VERA
# Models: fableETS, fableARIMA, fableNNETAR (Chla_ugL_mean and Bloom_binary_mean at fcre 1.6 m
# and bvre 1.5 m)
#
# Ported to v2: makes one forecast for reference_date() (REFERENCE_DATE or today, UTC); the v1
# run_retro_workflow.R, which re-ran dates missing from the v1 archive, is replaced by running
# this script with REFERENCE_DATE set. Package installs and vera4castHelpers are removed; targets
# and submission go through R/participant_adapter.R. Run from the repository root.

source("R/participant_adapter.R")

curr_reference_datetime <- reference_date()

source("./R/fable_chla/workflow_scripts/01_format_data.R")
source("./R/fable_chla/workflow_scripts/03_predict.R")
