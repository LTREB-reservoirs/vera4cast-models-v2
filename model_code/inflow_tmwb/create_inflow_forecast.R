# function to use noaa forecasts to drive TWMB watershed model and produce ensemble forecasts for BVR inflows

# forecast_date <- Sys.Date()
# inflow_obs <- 'model_output/inflow_tmwb/Flow_calcs_met.csv'
# site_id <- 'bvre'
# noaa_date <- Sys.Date() - lubridate::days(1)
# soil_file_dir <- './model_code/inflow_tmwb/TMWB_data/'
# forecast_start_day <- Sys.Date() - lubridate::days(1)
# output_dir <- 'model_output/inflow_tmwb/'
# inflow_model <- 'tmwb_hw'
# inflow_process_uncertainty = TRUE # true of false (I removed this for my forecasting purposes)
# config = NULL
# s3_mode = FALSE
# bucket = NULL

create_inflow_forecast <- function(noaa_met, # daily GEFS forecast (dynamical.org), see tmwb_inflow.R
                                 site_id, # 4 digit side code, can come from config
                                 model_name, #name of your inflow model, goes into file name
                                 forecast_date,
                                 forecast_start_day # day forecasts start
                                 ) {
  
  # Ported to v2: the NOAA GEFS forecast is passed in (daily values from dynamical.org) instead of
  # read from the FLARE stage2 bucket (hourly). v1 grouped the hourly values by hour, so each
  # "day" of the water balance was one hour with MaxTemp = MinTemp = that hour's temperature, and
  # the lags ran across ensemble members. Here each row is a day: AirTemp is the daily mean, Max/Min
  # the GEFS daily maximum and minimum 2 m temperature, Rain the daily total (mm/day), and the lags
  # are the previous day of the same member. The unused observed-inflow file (inflow_obs) and the
  # unused output_dir/config/s3 arguments are gone.
  noaa_future_met <- noaa_met |> 
    dplyr::transmute(date = as.Date(date),
                     datetime = date,
                     ensemble = as.integer(ensemble_member),
                     AirTemp = temperature_2m, # degC
                     Rain = precipitation_surface * (60 * 60 * 24), # kg m-2 s-1 (mm/second) to mm/day
                     MaxTemp_C = maximum_temperature_2m,
                     MinTemp_C = minimum_temperature_2m) |> 
    dplyr::arrange(ensemble, date) |> 
    dplyr::group_by(ensemble) |> 
    dplyr::mutate(AirTemp_lag1 = dplyr::lag(AirTemp, 1, default = AirTemp[1]),
                  Rain_lag1 = dplyr::lag(Rain, 1, default = Rain[1]),
                  MaxTemp_lag1 = dplyr::lag(MaxTemp_C, 1, default = MaxTemp_C[1]),
                  MinTemp_lag1 = dplyr::lag(MinTemp_C, 1, default = MinTemp_C[1])) |> 
    dplyr::ungroup()
  
  
  #------------------------------------------------------------------------------#
  #      Thornthwaite-Mather Water Balance Model for Forecasting Inflow          #
  #------------------------------------------------------------------------------#      
  
  
  # Ported to v2: v1 downloaded the Roanoke River USGS gage (dataRetrieval) here only as a
  # template and then replaced its flow with NA and its location and area with the BVR
  # watershed's; the template's rows are not used (the water balance runs on the weather rows).
  myflowgage <- list(area = 2.27, #km
                     declat = 37.31321,
                     declon = -79.81535)
  
  #set coordinates to plot DEM raster
  # degdist=sqrt(myflowgage$area*4)/200
  # mybbox = matrix(c(
  #   myflowgage$declon - degdist, myflowgage$declon + degdist, 
  #   myflowgage$declat - degdist, myflowgage$declat + degdist), 
  #   ncol = 2, byrow = TRUE)
  
  #streams <- rgdal::readOGR(paste0(soil_file_dir, "03010101/Shape/NHDFlowline.dbf")) 
  #streams <- foreign::read.dbf(paste0(soil_file_dir, "03010101/Shape/NHDFlowline.dbf"), as.is = FALSE) 
  
  #mysoil <- soilDB::mapunit_geom_by_ll_bbox(mybbox)
  #writeOGR(obj=mysoil, dsn="soils", layer="mysoil", driver="ESRI Shapefile")
  #mysoil <- rgdal::readOGR(paste0(soil_file_dir,  "/wss_aoi_2021-03-22_13-16-30/spatial/soilmu_a_aoi.dbf"))
  #mysoil <- foreign::read.dbf(paste0(soil_file_dir,  "/wss_aoi_2021-03-22_13-16-30/spatial/soilmu_a_aoi.dbf"), as.is = FALSE)
  
  # Associate mukey with cokey from component
  #mukey_statement <- soilDB::format_SQL_in_statement(unique(mysoil$MUKEY))
  #q_mu2co = paste("SELECT mukey,cokey FROM component WHERE mukey IN ", mukey_statement, sep="")
  #mu2co = soilDB::SDA_query(q_mu2co)
  
  # Second associate cokey with ksat_r,awc_r,hzdepb_r from chorizon
  #cokey_statement = soilDB::format_SQL_in_statement(unique(mu2co$cokey))
  #q_co2ch = paste("SELECT cokey,ksat_r,awc_r,hzdepb_r  FROM chorizon WHERE cokey IN ", cokey_statement, sep="")
 #co2ch = soilDB::SDA_query(q_co2ch)
  
  # Aggregate max values of ksat_r,awc_r, and hzdepb_r
  #mu2ch=merge(mu2co,co2ch)
  #mu2chmax=aggregate(mu2ch,list(mu2ch$mukey),max)
  
  #set projection
  #sp::proj4string(streams)
  #sp::proj4string(mysoil) <- "+proj=longlat +datum=NAD83 +no_defs +ellps=GRS80 +towgs84=0,0,0"
  
  
  ############ --- CODE CHUNK DOES NOT WORK BUT IS NOT IMPERATIVE FOR CODE TO RUN -----#########
  # Use the spatial extents from our stream to download elevation raster.
  #mydem <- elevatr::get_elev_raster(mysoil, z = 11, src ="aws",clip="bbox")
  ##############################################################################################
  
  # For initializing slopes, we store the summary stats for terrain slope
  #slope_sum <- summary(terrain(mydem, opt='slope',unit = "radians"))
  
  # 3 Functions to calculate SWE and excess when soil is drying, wetting, and wetting above capacity
  soildrying<-function(AWprev,dP,AWC){
    AW<-AWprev*exp(dP/AWC)
    excess<-0.0
    c(AW,excess)
  }
  
  soil_wetting_above_capacity<-function(AWprev,dP,AWC){
    AW<-AWC
    excess<-AWprev+dP-AWC
    c(AW,excess)
  }
  
  soilwetting<-function(AWprev,dP,AWC){
    AW<-AWprev+dP
    excess<-0.0
    c(AW,excess)
  }
  
  if(forecast_start_day > as.Date('2020-09-24')){
    z <- 2
  }else(z <- 1)
  
  
  ### RUN THROUGH ENSEMBLE MEMBERS TO CREATE INFLOW FORECAST ###
  forecast_df <- data.frame()
  
  for (ens in unique(noaa_future_met$ensemble)){
    
    print(ens)
    
    curr_met_daily <- noaa_future_met |>
      dplyr::mutate(mdate = lubridate::as_date(date)) |> 
      dplyr::filter(ensemble == ens) |> 
      dplyr::mutate(FLOW = NA,
                    TEMP = NA) |> 
      dplyr::select(-date)
    
    # Merge the NOAA weather data with flow gage to use as our base HRU data structure
    # (Ported to v2: the weather rows themselves; v1's right_join kept exactly these rows.)
    myflowgage$TMWB <- curr_met_daily
    
    #myflowgage$TMWB <- merge(myflowgage$flowdata, curr_met_daily)
    
    #initialize parameters
    myflowgage$TMWB$AWC=0.13*400 #AWC=.13; 0.12 and 0.16 were the values obtained from USDA web soil survey
    # z=2000mm --> this one is hard because it really changes Qpred a LOT - calibrate this parameter? trees generally have <3500 mm roots...
    myflowgage$TMWB$dP = 0 # Net precip
    myflowgage$TMWB$ET = 0 # Evapotranspiration
    myflowgage$TMWB$Albedo=.23
    myflowgage$TMWB$PET = 0 # Potential evapotranspiration
    myflowgage$TMWB$AW =  100 # Available water
    myflowgage$TMWB$SnowMelt_mm = 0 
    myflowgage$TMWB$SnowfallWatEq_mm = 0 # New snow
    myflowgage$TMWB$SnowWaterEq_mm = 0  # Snow depth
    myflowgage$TMWB$ExcessOut = 0 # Excess going out (runoff)
    myflowgage$TMWB$Drainage = 0
    myflowgage$TMWB$Qpred=NA
    myflowgage$TMWB$Qpred[1]=0
    myflowgage$TMWB$S=NA
    myflowgage$TMWB$S[1]=0
    myflowgage$fcres=0.3  #typically ranges from 0.2-0.5
    myflowgage$SlopeRad=0.0 
    
    TMWBModel<-function(hru_list){  
      # hru_list is the same object we have been using till now to store all our
      # variables and parameters.
      myflowgage=hru_list
      attach(myflowgage)
      attach(TMWB)
      
      # Snow accumulation and melt, as well as PET only depend on the surface attributes, and as such, can run  at the beginning, independent of the daily calculated ET, TMWB, and the linear reservoir Storage Discharge (Qmm). 
      SNO_Energy <- snowmelt(Date = mdate, 
                             precip_mm = Rain_lag1, 
                             Tmax_C = MaxTemp_lag1-3, 
                             Tmin_C = MinTemp_lag1-3, 
                             lat_deg = myflowgage$declat,
                             slope = 0, 
                             aspect = 0, 
                             tempHt = 1, 
                             windHt = 2, 
                             groundAlbedo = 0.25,
                             SurfEmissiv = 0.95, 
                             windSp = 2, 
                             forest = 0, 
                             startingSnowDepth_m = 0,
                             startingSnowDensity_kg_m3=450)
      
      SnowMelt_mm=SNO_Energy$SnowMelt_mm     
      SnowWaterEq_mm=SNO_Energy$SnowWaterEq_mm 
      SnowfallWatEq_mm=SNO_Energy$SnowfallWatEq_mm
      myflowgage$TMWB$SnowMelt_mm=SnowMelt_mm
      myflowgage$TMWB$SnowWaterEq_mm=SnowWaterEq_mm
      myflowgage$TMWB$SnowfallWatEq_mm=SnowfallWatEq_mm
      myflowgage$TMWB$Albedo[myflowgage$TMWB$SnowfallWatEq_mm>0]=.95
      PET=pet_fromTemp(Jday=(1+as.POSIXlt(mdate)$yday),Tmax_C=MaxTemp_C,Tmin_C = MinTemp_C, lat_radians = myflowgage$declat*pi/180) * 1000
      myflowgage$TMWB$PET=PET
      
      
      # Those processes that are dependant on prior days conditions, we run as a loop through each of the days.
      for (t in 2:length(AW)){
        ET[t] = min (AW[t-1],PET[t]*AW[t-1]/AWC[t-1]) 
        # Calculating Net Precipitation 
        dP[t] = Rain_lag1[t] - SnowfallWatEq_mm[t] - ET[t] + SnowMelt_mm[t]
        # TMWB Solution
        if (dP[t]<=0) {
          values<-soildrying(AW[t-1],dP[t],AWC[t])
        } else if((dP[t]>0) & (AW[t-1]+dP[t])<=AWC[t]) {
          values<-soilwetting(AW[t-1],dP[t],AWC[t])
        } else{
          values <- soil_wetting_above_capacity(AW[t-1],dP[t],AWC[t])
        }
        AW[t]<-values[1] 
        ExcessOut[t]<-values[2] #this is essentially just runoff 
        if(Rain_lag1[t]>0) {Drainage[t]<- Rain_lag1[t] - ExcessOut[t] - ET[t]} #recharge equation from Shuler and Mariner 2020
        if(Drainage[t]<0){ Drainage[t]<- 0}
        S[t]=S[t-1]+ExcessOut[t] + Drainage[t]
        Qpred[t]=fcres*S[t]  #Q as calculated from TMWB model (seems to underestimate baseflow without adding in recharge component)
        S[t]<-S[t]-Qpred[t] 
        #print(t)
      } #end for loop
      
      # UPDATE all the calculated vectors for list to be returned from function
      # BEFORE DETACHING
      myflowgage$TMWB$SnowMelt_mm=SnowMelt_mm
      myflowgage$TMWB$SnowWaterEq_mm=SnowWaterEq_mm
      myflowgage$TMWB$SnowfallWatEq_mm=SnowfallWatEq_mm
      myflowgage$TMWB$Albedo[myflowgage$TMWB$SNO>0]=.95
      myflowgage$TMWB$dP=dP
      myflowgage$TMWB$AW=AW
      myflowgage$TMWB$ExcessOut=ExcessOut
      myflowgage$TMWB$Drainage=Drainage
      myflowgage$TMWB$S=S
      myflowgage$TMWB$PET=PET
      myflowgage$TMWB$ET=ET
      myflowgage$TMWB$Qpred=Qpred 
      detach(TMWB)
      detach(myflowgage)
      # Return the updated list.
      return(myflowgage)
    } # end tmwb model function
      
    # run the TMWBModel
    TMWBsol <- TMWBModel(myflowgage)
    # Convert area from km to m (10^6) and Qpred from mm to m (10^-3) 
    TMWBsol$TMWB$Qpred_m3pd=TMWBsol$TMWB$Qpred*TMWBsol$area*10^3 #* 0.05 #trying to manually scale down just to get glm to run - will eventually calibrate pars to get better inflow estimates
    # Convert Qpred_m3pd to Qpred_m3ps (1m3/s = 86400 m3/d)
    TMWBsol$TMWB$Qpred_m3ps=TMWBsol$TMWB$Qpred_m3pd/86400
    
    #plot(TMWBsol$TMWB$mdate,TMWBsol$TMWB$Qpred_m3ps,col="red", type='l')
    
    #forecasted inflow -- convert from [qm3/s --> qm3/day]
    #curr_met_daily$FLOW = TMWBsol$TMWB$Qpred_m3ps
    curr_met_daily$FLOW = TMWBsol$TMWB$Qpred_m3pd
    
    curr_met_daily$TEMP[1] <- curr_met_daily$AirTemp[1]  #pulled coeffs from old config file - should actually calculate these for bvr (not fcr)
    for(i in 2:nrow(curr_met_daily)){                                                  
      curr_met_daily$TEMP[i] = 0.20291 +
        0.94214 * curr_met_daily$AirTemp[i-1] +
        0.04278 * curr_met_daily$AirTemp_lag1[i] + 0.943
    }
    
    #change mdate col back to time
    curr_met_daily <- rename(curr_met_daily, time = mdate)
    
    curr_met_daily <- curr_met_daily |>
      dplyr::mutate(FLOW = ifelse(FLOW < 0.0, 0.0, FLOW))
    
    curr_met_daily <- curr_met_daily |>
      dplyr::mutate(SALT = 0.0) |>
      dplyr::select(time, FLOW, TEMP, SALT, AirTemp, Rain) |> #, OXY_oxy
      dplyr::mutate_at(dplyr::vars(c("FLOW", "TEMP", "SALT")), list(~round(., 4))) |> #,"OXY_oxy"
      dplyr::mutate(type = "inflow",
                    inflow_num = 1) |>
      slice(-1)
    
    curr_met_daily_output <- curr_met_daily |> #this assumes that outflow = inflow, but might want to think about this a bit
      dplyr::select(time, FLOW, TEMP) |> #, OXY_oxy
      dplyr::mutate(type = "outflow",
                    outflow_num = 1)
    
    forecast_date <- forecast_start_day
    end_date <- dplyr::last(curr_met_daily$time)
    
    # add a dummy row for the forecast_start_day for correct indexing within fcr forecast 
    curr_met_daily[nrow(curr_met_daily) + 1, 1] <- as.Date(forecast_start_day)
    curr_met_daily <- curr_met_daily[order(curr_met_daily$time),]
    
    
    met_ensemble_summarize <- curr_met_daily |> 
      group_by(time) |> 
      dplyr::summarize(FLOW = mean(FLOW, na.rm = TRUE), ## CHECK THIS UNIT (SUMMARIZED FROM HOURLY DATA)
                       TEMP = mean(TEMP, na.rm = TRUE),
                       SALT = max(SALT, na.rm = TRUE),
                       Rain = min(Rain, na.rm = TRUE),
                       .groups = 'drop') |> 
      ungroup() |> 
      mutate(ensemble = ens)
      
    ## ADD DF APPEND CALL HERE 
    forecast_df <- rbind(forecast_df, met_ensemble_summarize)
      
  } # end noaa ensemble for loop 
  
  ## format the output to match VERA submission
  # forecast_submit <- forecast_df |> 
  #   select(-Rain, -SALT) |> 
  #   rename(datetime = time, Flow_cms_mean = FLOW, Temp_C_mean = TEMP) |> 
  #   pivot_longer(!c(datetime, ensemble), names_to = "variable", values_to = "prediction") |> 
  #   mutate(reference_datetime = forecast_date, 
  #          model_id = model_name,
  #          site_id = site_id,
  #          parameter = ensemble,
  #          family = 'ensemble', 
  #          depth_m = NA, 
  #          duration = 'P1D',
  #          project_id = 'vera4cast'
  #          ) |> 
  #   select(datetime, reference_datetime, model_id, site_id, parameter, family, prediction, variable, depth_m, duration, project_id)
  # 
  
  return(forecast_df)
  #return(forecast_submit)
} #end function
