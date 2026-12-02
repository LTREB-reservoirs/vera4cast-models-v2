# CO2 forecast at FCR, 0.1 m (model_id co2_insitu_lm_Dom): see R/co2_insitu_lm_Dom/CO2_model_function.R.
#
# Ported to v2: the forecast is made for reference_date() (REFERENCE_DATE or today; v1 used
# Sys.Date() - 1 and its schedule was off); targets and NOAA GEFS weather (dynamical.org) are read
# through R/participant_adapter.R inside the model function; submission uses submit_v2() instead
# of writing a CSV and vera4castHelpers::forecast_output_validator()/submit(). The forecast is at
# depth_m 0.1, which the v2 targets have for fcre CO2_umolL_sample (z = 0.1, z_ref = depth_m).
# The method is unchanged.
#
# Run from the repository root: Rscript model_code/co2_insitu_lm_Dom/co2_insitu_lm_Dom.R

source("R/participant_adapter.R")
suppressPackageStartupMessages({
  library(tidyverse)
  library(lubridate)
})

# 2. Set arguments
my_forecast_date <- reference_date()
my_model_id <- 'co2_insitu_lm_Dom'

# 3. Source the math function from your R folder
source('R/co2_insitu_lm_Dom/CO2_model_function.R')

# 4. Run the function!
final_forecast <- Dom_CO2model_function(forecast_date = my_forecast_date, model_id = my_model_id)
if (is.null(final_forecast)) {
  message("The GEFS run for ", my_forecast_date, " is not complete yet; no forecast made.")
  quit(save = "no", status = 0)
}

# check and submit
submit_v2(final_forecast)
