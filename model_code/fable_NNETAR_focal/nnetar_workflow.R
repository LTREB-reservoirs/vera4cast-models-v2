#Format data for each model and fit models from 2018-2021
#Author: Austin Delany
#Date: 15Apr2024

#Purpose:create function to create nnetar model predictions for water quality variables
#Model: fableNNETAR_focal (Temp_C_mean, DO_mgL_mean, fDOM_QSU_mean at fcre 1.6 m and bvre 1.5 m;
#Secchi_m_sample, no position)
#
#Ported to v2: makes one forecast for reference_date() (REFERENCE_DATE or today, UTC); the v1
#run_nnettar_retro.R, which re-ran dates missing from the v1 archive, is replaced by running this
#script with REFERENCE_DATE set. Targets come from v1_targets("insitu") and the forecast is
#submitted with submit_v2() (R/participant_adapter.R) instead of vera4castHelpers; days that are
#not after the reference date are dropped (v2 refuses them). Run from the repository root.

source("R/participant_adapter.R")

library(tidyverse)
library(lubridate)
library(zoo)

curr_reference_datetime <- reference_date()

#Load data formatting functions
data.format.functions <- list.files("./R/fable_NNETAR_focal")
sapply(paste0("./R/fable_NNETAR_focal/", data.format.functions),source,.GlobalEnv)

#Targets (v1 shape: depth_m)
targets <- v1_targets("insitu")

#target_variable <- 'Chla_ugL_mean'
#target_variable <- 'Temp_C_mean'
#target_variable <- 'DO_mgL_mean'
#target_variable <- 'Secchi_m_sample'

target_variables <- c('Temp_C_mean', "DO_mgL_mean", "Secchi_m_sample", "fDOM_QSU_mean")

prediction_df <- data.frame()

for (t in target_variables){
  
  print(t)
  
  #Define start and end dates (needed for interpolation)
  end_date = curr_reference_datetime
  
  #Format data
  dat_NNETAR <- format_data_NNETAR(targets = targets,
                                   target_var = t,
                                   end_date = end_date)
  
  #Set prediction window and forecast horizon
  reference_datetime <- curr_reference_datetime
  forecast_horizon = 35
  
  #Predict variable
  pred <- fableNNETAR(data = dat_NNETAR,
                      target_var = t,
                      reference_datetime = reference_datetime,
                      forecast_horizon = forecast_horizon)
  
  # calculate probability of bloom -- if target variables include chla
  if (t %in% c('Chla_ugL_mean')){
    mod <- pred %>%
      mutate(bloom = ifelse(prediction >= 20, 1, 0)) %>%
      group_by(site_id, datetime, reference_datetime, family, variable, model_id, duration, project_id, depth_m) %>%
      summarize(prediction = sum(bloom)/1000) %>%
      mutate(family = "bernoulli",
             variable = "Bloom_binary_mean") %>%
      add_column(parameter = "prob")
    
    fc <- bind_rows(pred, mod)
    
    pred <- fc
    
    print('Bloom_binary_mean')
  }
  
  prediction_df <- bind_rows(prediction_df, pred)
  
} # close variable iteration loop

# Submit forecasts (convert to v2, check and upload; DRY_RUN=true only checks)
prediction_df <- prediction_df |>
  filter(as.Date(datetime) > as.Date(reference_datetime))
submit_v2(prediction_df)
