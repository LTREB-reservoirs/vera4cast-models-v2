#Format data for each model and fit models from 2018-2021
#Author: Mary Lofton
#Date: 26SEP23

#Purpose: format historical FCR + BVR data for input into forecast models
#Ported to v2: targets come from v1_targets("insitu") (R/participant_adapter.R) instead of the
#v1 daily-insitu-targets.csv.gz; the formatted data stay in memory instead of being written to
#model_output/fable_chla/processed_targets/*.csv and read back by 03_predict.R. The binary data
#(format_data_binary) were formatted but never used, so are no longer formatted.

library(tidyverse)
library(lubridate)

#Load data formatting functions
data.format.functions <- list.files("./R/fable_chla/function_library/format_data")
sapply(paste0("./R/fable_chla/function_library/format_data/", data.format.functions),source,.GlobalEnv)

#Targets (v1 shape: depth_m; Chla_ugL_mean is at fcre 1.6 m and bvre 1.5 m)
targets <- v1_targets("insitu")

#Define start and end dates (needed for interpolation)
end_date = curr_reference_datetime

#Format data
dat_ETS <- format_data_ETS(targets = targets,
                           end_date = end_date)
dat_ARIMA <- format_data_ARIMA(targets = targets,
                           end_date = end_date)
dat_NNETAR <- format_data_NNETAR(targets = targets,
                           end_date = end_date)
