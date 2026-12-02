# Run fdom model and submit to VERA forecasting challenge
#Author: DWH (organized be ADD)
#Date: 29July2024

#Purpose:create function to create nnetar model predictions for water quality variables

# Ported to v2: one forecast for the reference date; by default yesterday (UTC), as in v1, because
# the FLARE water temperature forecast of the day is usually not out yet when this runs; set
# REFERENCE_DATE to forecast another day. Targets come from v1_targets("insitu"), weather from
# dynamical.org (see R/fdom_dwh/helper_functions.R) and the forecast is submitted with submit_v2()
# instead of vera4castHelpers. Both sites go in one file; a site that fails is logged, the other
# is still submitted, and the script fails at the end. The day-0 rows (initial conditions on the
# reference date) are not submitted (v2 refuses them). Positions: fcre 1.6 m, bvre 1.5 m
# (fDOM_QSU_mean and DOC_mgL_sample). Run from the repository root.

source("R/participant_adapter.R")

library(tidyverse)
library(lubridate)
library(zoo)

curr_reference_datetime <- if (nzchar(Sys.getenv("REFERENCE_DATE"))) reference_date() else reference_date() - 1

#Load data formatting functions
helper.functions <- list.files("./R/fdom_dwh")
sapply(paste0("./R/fdom_dwh/", helper.functions),source,.GlobalEnv)


#### set function inputs
## CHANGE FIRST TWO
forecast_date <- curr_reference_datetime
sites <- c("fcre","bvre")
forecast_depths <- 'focal'

forecast_horizon <- 34
n_members <- 31
calibration_start_date <- ymd("2022-11-11")
model_id <- "fdom_AR_dwh"
targets <- v1_targets("insitu")

water_temp_4cast_old_url <- "bio230121-bucket01/vt_backup/forecasts/parquet/"

#water_temp_4cast_new_url <- 'focal' 


var <- "fDOM_QSU_mean"
project_id <- "vera4cast"


all_output <- list()
failed <- character()

for (i in sites){
  
  site <- i
  print(site)
  
  ##run function
  forecast_output <- tryCatch(
    generate_fDOM_forecast(forecast_date = forecast_date, 
                           forecast_horizon = forecast_horizon, 
                           n_members = n_members,
                           output_folder = NULL, 
                           model_id = model_id, 
                           targets = targets,
                           water_temp_4cast_old_url = water_temp_4cast_old_url,
                           var = var,
                           site = site, 
                           forecast_depths = forecast_depths, 
                           project_id = project_id, 
                           calibration_start_date = calibration_start_date ),
    error = function(e) { message(site, ": ", conditionMessage(e)); NULL })
  if (is.null(forecast_output)) { failed <- c(failed, site); next }
  if (all(is.na(forecast_output$prediction))) {
    # the initial condition is the observation of the day before forecast_date; without it every
    # member is NA
    message(site, ": no ", var, " observation on ", forecast_date - 1, ", so no forecast")
    failed <- c(failed, site); next
  }
  
  doc_output <- forecast_output |> 
    mutate(variable = 'DOC_mgL_sample',
           prediction = ((0.2697*prediction) + 0.4675))
  
  all_output[[site]] <- dplyr::bind_rows(forecast_output, doc_output)
  
} # end loop

## convert to v2, check and submit (DRY_RUN=true only checks)
if (length(all_output) > 0) {
  fdom_doc_output <- dplyr::bind_rows(all_output) |>
    filter(as.Date(datetime) > as.Date(reference_datetime))
  submit_v2(fdom_doc_output)
}
if (length(failed) > 0) stop("No forecast for: ", paste(failed, collapse = ", "))
