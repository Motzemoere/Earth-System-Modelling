# ==========================
# Section 1: Import Libraries
# ==========================
import pandas as pd
import numpy as np
import matplotlib.pyplot as plt

# ==========================
# Section 2: Define Functions
# ==========================
def prepro(raw_data):
    """ Preprocess data for SWBM
    Convert surface net radiation and, if present, the observations
    (runoff, soil moisture, latent heat flux) to mm. Convert time to date.

    :param raw_data: raw input data (pandas df):
         -snr: surface net radiation
         -tp: total precipitation
         -ro: runoff (optional)
         -sm: soil moisture at the surface (optional)
         -le: latent heat flux (optional)
    :return: pre-processed data (pandas df); sm, ro, le only if in raw_data
    """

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
    data = {'time': pd.to_datetime(raw_data['time']),
            'lat': raw_data['latitude'],
            'long': raw_data['longitude'],
            'tp': raw_data['tp_[mm]'],
            'snr': raw_data['snr_[MJ/m2]'] * (1 / 2.26),
            }
    if 'sm_[m3/m3]' in raw_data:
        data['sm'] = raw_data['sm_[m3/m3]'] * 1000
    if 'ro_[m]' in raw_data:
        data['ro'] = raw_data['ro_[m]'] * 24000
    if 'le_[W/m2]' in raw_data:
        data['le'] = raw_data['le_[W/m2]'] * (86400 / 2260000)
    return pd.DataFrame(data)

def et_fraction(b0, w_i, c_s, g):
    """Compute proportion of maximum ET that occurs given current soil moisture."""
    w_i = np.minimum(w_i, c_s)  # soil moisture cannot exceed water holding capacity
    return b0 * (w_i / c_s) ** g

def runoff_fraction(w_i, c_s, a):
    """Compute runoff fraction."""
    return np.minimum((w_i / c_s) ** a, 1)

def predict_sm(curr_moist, evapo, wrunoff, precip, rad):
    """Update soil moisture for next step."""
    return curr_moist + (precip - (evapo * rad) - (wrunoff * precip))

def predict_ts(data, config, n_days=None):
    """Run the SWBM for given time series

    :param data: input data (pandas df) (time, tp, snr)
    :param config: parameters
                   - water holding capacity (c_s),
                   - maximum of ET function (b0),
                   - ET function shape (g),
                   - runoff function shape (a))
    :param n_days: time series length (default: None)
    :return: soil moisture, runoff, ET (for entire ts) (numpy arrays)
    """
    n_days = data.shape[0] if n_days is None else n_days

    # Initialize arrays for model outputs
    moists, runoff_fracs, et_fracs = np.zeros(n_days), np.zeros(n_days), np.zeros(n_days)

    # Initial soil moisture (90% of soil water holding capacity)
    moists[0] = 0.9 * config['c_s']
    
    # Parameters
    c_s = config['c_s']
    b0 = config['b0']
    g = config['g']
    a = config['a']

    for i in range(n_days):
        # Compute evapotranspiration fraction
        # what fraction of the available energy can actually drive evaporation right now?
        et_fracs[i] = et_fraction(b0, moists[i], c_s, g)

        # Compute runoff fraction
        # what fraction of incoming rainfall will run off rather than soak in?
        runoff_fracs[i] = runoff_fraction(moists[i], c_s, a)

        # Compute soil moisture for the next timestep
        if i < n_days - 1: # Avoid updating beyond the last index
            moists[i + 1] = predict_sm(moists[i], et_fracs[i], runoff_fracs[i],
                                    data['tp'][i], data['snr'][i])

    # Convert runoff and ET fractions to actual fluxes
    runoffs = runoff_fracs * np.asarray(data['tp'])[:n_days] # fraction × precipitation
    ets = et_fracs * np.asarray(data['snr'])[:n_days] # fraction × net radiation

    return moists, runoffs, ets

# ==========================
# Section 3: Main Execution
# ==========================

# Load data from GitHub (offline: set DATA_URL to your local data folder, e.g. 'data/')
DATA_URL = 'https://raw.githubusercontent.com/Motzemoere/Earth-System-Modelling/main/data/'
data = pd.read_csv(DATA_URL + 'Data_swbm_Germany.csv')

# Prepare the data
data_prepro = prepro(data)

# Define initial parameters
config = {
    'c_s': 420,    # soil water holding capacity in mm
    'a': 4,        # runoff function shape α
    'g': 0.5,      # ET function shape γ
    'b0': 0.8      # maximum of ET function β
}

# Run the SWBM model
moisture, runoff, et_flux = predict_ts(data_prepro, config)

# Mean model outputs over the whole timeseries
print(f"Soil moisture:      {moisture.mean():.1f} mm")
print(f"Runoff:             {runoff.mean():.2f} mm/day")
print(f"Evapotranspiration: {et_flux.mean():.2f} mm/day")
