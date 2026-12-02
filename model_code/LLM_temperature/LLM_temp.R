# Water temperature at FCR, 1.6 m (model_id llm.gemini2.5flash.ccc): Google Gemini 2.5 Flash
# (through ellmer) is asked 8 times for a 35-day temperature forecast given the last three
# observations; the forecast is the median (mu) and standard deviation (sigma) of the 8 answers.
#
# Ported to v2: the observations come from the v2 targets through R/participant_adapter.R
# (v1_targets("insitu"), fcre Temp_C_mean at depth 1.6 m, which v2 has as z = 1.6, z_ref = depth_m);
# the forecast is made for reference_date() (REFERENCE_DATE or today) instead of Sys.Date(), so
# "today" in the prompt is the day before the reference date as before; submission uses
# submit_v2() instead of writing a CSV and vera4castHelpers::forecast_output_validator()/submit().
# The script stops with a clear message before calling Gemini when CCC_GEMINI_API_KEY is not set.
# v2 only takes days after the reference date, so the day-0 rows are dropped. The prompt and
# method are unchanged.
#
# Needs the secret CCC_GEMINI_API_KEY and the R packages ellmer and glue.
# Run from the repository root: Rscript model_code/LLM_temperature/LLM_temp.R

source("R/participant_adapter.R")
suppressPackageStartupMessages({
  library(tidyverse)
  library(ellmer)
  library(glue)
})

if (!nzchar(Sys.getenv("CCC_GEMINI_API_KEY"))) {
  stop("CCC_GEMINI_API_KEY is not set: this model needs a Google Gemini API key (the repository ",
       "secret CCC_GEMINI_API_KEY) to make a forecast.", call. = FALSE)
}
Sys.setenv("GEMINI_API_KEY" = Sys.getenv("CCC_GEMINI_API_KEY"))

forecast_date <- reference_date()

#need to train LLM
targets <- v1_targets("insitu") %>%
  filter(site_id == 'fcre', variable=="Temp_C_mean", depth_m==1.6,
         datetime < lubridate::as_datetime(forecast_date)) |>
  mutate(datetime = as.Date(datetime))

current_obs <- targets |>
  filter(datetime == forecast_date-1) |>
  select(observation)

yesterday_obs <- targets |>
  filter(datetime == forecast_date-2) |>
  select(observation)

previous_obs <- targets |>
  filter(datetime == forecast_date-3) |>
  select(observation)

my_prompt <- glue::glue("data with 35 rows and 2 columns, x and y. x should be water temperature for a lake in Vinton, Virginia this month and y should have standard deviation of the prediction. Each row is a sequential day of data. Use the air temperature forecast for Vinton in degrees Celsius to make the water temperature forecast in degrees Celsius. The water temperature today is {current_obs}. Yesterday's temperature is {yesterday_obs}. The day before's temperature is {previous_obs}.")

#ensemble<- 10 #testing the number of ensemble members
ensemble <- 8
forecast<-as.data.frame(matrix(data=NA,nrow=35,ncol=ensemble))
#creating a dataframe to collect the forecasts

for(i in 1:ensemble){
  print(i)

  chat <- chat_google_gemini(
    model = "gemini-2.5-flash",
    system_prompt = "Given a description, generate structured data."
  )

  response <-
    chat$chat(
      my_prompt,
      echo = FALSE
    )

  df <-
    chat$chat_structured(
      response,
      type = type_array(
        items = type_object(
          x = type_number(),
          y = type_string()
        )
      )
    )

  forecast[,i] <- df[,1]
}

forecast <- forecast |>
  mutate(datetime = forecast_date + row_number() - 1)

#format forecast for submission
forecast_formatted <- forecast |>
  rowwise() %>%
  mutate(
    mu = median(c_across(where(is.numeric)), na.rm = TRUE), #note that I'm doing medians (not means!) to control for ensemble members that went awry
    sigma = sd(c_across(where(is.numeric)), na.rm = TRUE)) %>%
  ungroup() |> #calculate the mean prediction + SD across forecasts
  mutate(project_id = "vera4cast",
         model_id = "llm.gemini2.5flash.ccc",
         reference_datetime = lubridate::as_datetime(forecast_date),
         duration = "P1D",
         site_id = "fcre",
         depth_m = 1.6,
         family = "normal",
         variable = "Temp_C_mean",
         datetime = lubridate::as_datetime(datetime)) |>
  pivot_longer(
    cols = c(mu, sigma), #the columns to combine
    names_to = "parameter", #becomes "mu" or "sigma"
    values_to = "prediction" #the numeric values
  ) |>
  select(model_id, datetime, reference_datetime, site_id, variable, family, parameter, prediction, depth_m, project_id, duration)

forecast_formatted |>
  filter(datetime > reference_datetime) |>
  submit_v2()
