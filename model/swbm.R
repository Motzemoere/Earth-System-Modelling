# ==========================
# Section 1: Define Functions
# ==========================

prepro <- function(raw_data) {
  #' Preprocess data for SWBM
  #' Convert surface net radiation and, if present, the observations
  #' (runoff, soil moisture, latent heat flux) to mm. Convert time to date.
  #'
  #' @param raw_data raw input data (data.frame):
  #'   - snr: surface net radiation
  #'   - tp:  total precipitation
  #'   - ro:  runoff (optional)
  #'   - sm:  soil moisture at the surface (optional)
  #'   - le:  latent heat flux (optional)
  #' @return pre-processed data (data.frame); sm, ro, le only if in raw_data

  # Target unit is mm/day (1 mm of water on 1 m2 = 1 kg = 1 L).
  #
  # Model drivers (tp, snr) MUST be in mm/day: they are added to and
  # compared with soil moisture and c_s (both in mm).
  #
  # Observations (sm, ro, le) are not needed to run the model. Converting
  # them puts them on the same scale as the model output, e.g. for
  # plotting or comparing amounts.
  #
  # tp  [mm/day]   -> already in mm, no conversion.
  # snr [MJ/m2/day] -> / 2.26: as in the lecture, the factor lambda * rho_w
  #                   from the ET function (latent heat of vaporization
  #                   times water density) is approximated by 2.26. This
  #                   gives the depth of water the energy could evaporate.
  # sm  [m3/m3]    -> * 1000 mm: water depth in a 1 m deep soil column.
  #                   The observed layer is shallower than 1 m, so this is
  #                   a rescaling to the size of the modelled soil moisture,
  #                   not the true water content.
  # ro  [m/hour, daily mean] -> * 24 h * 1000 mm/m = mm/day.
  # le  [W/m2 = J/s/m2]      -> * 86400 s/day / 2,260,000 J/kg = kg/m2/day = mm/day
  #                             (same 2.26 approximation as for snr).
  data <- data.frame(
    time = as.POSIXct(raw_data$time),
    lat  = raw_data$latitude,
    long = raw_data$longitude,
    tp   = raw_data$`tp_[mm]`,
    snr  = raw_data$`snr_[MJ/m2]` * (1 / 2.26)
  )
  if ("sm_[m3/m3]" %in% names(raw_data)) data$sm <- raw_data$`sm_[m3/m3]` * 1000
  if ("ro_[m]"     %in% names(raw_data)) data$ro <- raw_data$`ro_[m]`     * 24000
  if ("le_[W/m2]"  %in% names(raw_data)) data$le <- raw_data$`le_[W/m2]`  * (86400 / 2260000)
  data
}


et_fraction <- function(b0, w_i, c_s, g) {
  #' Compute proportion of maximum ET that occurs given current soil moisture.
  #' Result is a value between 0 and b0.
  w_i <- pmin(w_i, c_s)  # soil moisture cannot exceed water holding capacity
  b0 * (w_i / c_s) ^ g
}


runoff_fraction <- function(w_i, c_s, a) {
  #' Compute runoff fraction.
  #' Result is capped at 1 (can't have more than 100% runoff).
  pmin((w_i / c_s) ^ a, 1)
}


predict_sm <- function(curr_moist, evapo, wrunoff, precip, rad) {
  #' Update soil moisture for next timestep.
  curr_moist + (precip - (evapo * rad) - (wrunoff * precip))
}


predict_ts <- function(data, config, n_days = NULL) {
  #' Run the SWBM for a given time series.
  #'
  #' @param data   input data (data.frame) with columns: time, tp, snr
  #' @param config named list of parameters:
  #'               - c_s: water holding capacity (mm)
  #'               - b0:  maximum of ET function
  #'               - g:   ET function shape (gamma)
  #'               - a:   runoff function shape (alpha)
  #' @param n_days time series length (default: NULL = use all rows)
  #' @return list with soil moisture, runoff, and ET (numeric vectors)

  if (is.null(n_days)) n_days <- nrow(data)

  # Initialize arrays for model outputs
  moists       <- numeric(n_days)
  et_fracs     <- numeric(n_days)
  runoff_fracs <- numeric(n_days)

  # Initial soil moisture (90% of soil water holding capacity)
  moists[1] <- 0.9 * config$c_s

  # Unpack parameters for convenience
  c_s <- config$c_s
  b0  <- config$b0
  g   <- config$g
  a   <- config$a

  for (i in seq_len(n_days)) {

    # Compute evapotranspiration fraction
    # what fraction of the available energy can actually drive evaporation right now?
    et_fracs[i] <- et_fraction(b0, moists[i], c_s, g)

    # Compute runoff fraction
    # what fraction of incoming rainfall will run off rather than soak in?
    runoff_fracs[i] <- runoff_fraction(moists[i], c_s, a)

    # Compute soil moisture for the next timestep
    if (i < n_days) {  # Avoid updating beyond the last index
      moists[i + 1] <- predict_sm(
        moists[i], et_fracs[i], runoff_fracs[i],
        data$tp[i], data$snr[i]
      )
    }
  }

  # Convert runoff and ET fractions to actual fluxes
  runoffs <- runoff_fracs * data$tp[seq_len(n_days)]   # fraction x precipitation
  ets     <- et_fracs     * data$snr[seq_len(n_days)]  # fraction x net radiation

  list(moists = moists, runoffs = runoffs, ets = ets)
}


# ==========================
# Section 2: Main Execution
# ==========================

# Load data from GitHub (offline: set DATA_URL to your local data folder, e.g. "data/")
DATA_URL <- "https://raw.githubusercontent.com/Motzemoere/Earth-System-Modelling/main/data/"
data <- read.csv(paste0(DATA_URL, "Data_swbm_Germany.csv"), check.names = FALSE)  # keep names like tp_[mm]

# Prepare the data
data_prepro <- prepro(data)

# Define initial parameters
config <- list(
  c_s = 420,   # soil water holding capacity in mm
  a   = 4,     # runoff function shape alpha
  g   = 0.5,   # ET function shape gamma
  b0  = 0.8    # maximum of ET function beta
)

# Run the SWBM model
outputs <- predict_ts(data_prepro, config)

# Mean model outputs over the whole timeseries
cat(sprintf("Soil moisture:      %.1f mm
",     mean(outputs$moists)))
cat(sprintf("Runoff:             %.2f mm/day
", mean(outputs$runoffs)))
cat(sprintf("Evapotranspiration: %.2f mm/day
", mean(outputs$ets)))
