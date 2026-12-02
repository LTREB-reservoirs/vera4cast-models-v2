#Predict chl-a
#Author: Mary Lofton
#Date: 26SEP23

#Purpose: predict EXO chl-a 30 days into future at FCR and BVR
#Ported to v2: uses dat_ETS/dat_ARIMA/dat_NNETAR from 01_format_data.R (in memory) and submits
#each model with submit_v2() (R/participant_adapter.R) instead of writing a CSV and calling
#vera4castHelpers::forecast_output_validator()/submit(). Positions (fcre 1.6 m, bvre 1.5 m) and
#the bloom probability are unchanged.

library(tidyverse)
library(lubridate)

#Load prediction functions
data.format.functions <- list.files("./R/fable_chla/function_library/predict")
sapply(paste0("./R/fable_chla/function_library/predict/", data.format.functions),source,.GlobalEnv)

#Set prediction window and forecast horizon
reference_datetime <- curr_reference_datetime
forecast_horizon = 35
pred <- list()

#Predict chl-a
pred[[1]] <- fableETS(data = dat_ETS,
                     reference_datetime = reference_datetime,
                     forecast_horizon = forecast_horizon)
pred[[2]] <- fableARIMA(data = dat_ARIMA,
                     reference_datetime = reference_datetime,
                     forecast_horizon = forecast_horizon)
pred[[3]] <- fableNNETAR(data = dat_NNETAR,
                     reference_datetime = reference_datetime,
                     forecast_horizon = forecast_horizon)

# Submit chl-a forecasts
forecast_models <- c("fableETS","fableARIMA","fableNNETAR")

failed <- character()
for(i in 1:length(forecast_models)){

# calculate probability of bloom
# (the share of members at or above 20 ug/L; v1 divided the count by 1000 although there are 500
# members, so the probability could not exceed 0.5: fixed in the port)
mod <- pred[[i]] %>%
  mutate(bloom = ifelse(prediction >= 20, 1, 0)) %>%
  group_by(site_id, datetime, reference_datetime, family, variable, model_id, duration, project_id, depth_m) %>%
  summarize(prediction = mean(bloom), .groups = "drop") %>%
  mutate(family = "bernoulli",
         variable = "Bloom_binary_mean") %>%
  add_column(parameter = "prob")

fc <- bind_rows(pred[[i]],mod) %>%
  # v2 refuses a file with a day that is not after the reference date; v1 forecasts started on it
  filter(as.Date(datetime) > as.Date(reference_datetime))

# convert to v2, check and submit (DRY_RUN=true only checks)
ok <- tryCatch({ submit_v2(fc); TRUE },
               error = function(e) { message(forecast_models[i], ": ", conditionMessage(e)); FALSE })
if (!ok) failed <- c(failed, forecast_models[i])
}
if (length(failed) > 0) stop("Submission failed for: ", paste(failed, collapse = ", "))
