module ResultsIO

using JuMP
using DataFrames
using CSV
using FilePathsBase: dirname   # to extract folder names
using Base.Filesystem: mkpath  # to create folders if they don’t exist

# =====================================================
# EXPORT GENERATOR DISPATCH DISAGGREGATED
# =====================================================

"""
    export_dispatch_generators(data, vars; outfile="results/dispatch_generators.csv")

Export the generation dispatch disaggregated by *individual generator*.

- `data`  : struct containing sets (generators, periods, etc.)
- `vars`  : dictionary of JuMP variables from the optimization model
- `outfile`: path to the CSV file where results will be saved

Returns a DataFrame with dispatch per generator and period.
"""
function export_dispatch_generators(data, vars; outfile="results/dispatch_generators.csv")
    q = value.(vars[:q])  # JuMP container with generator dispatch (MW)

    # Create an empty DataFrame with "Periods" as first column
    df = DataFrame(Periods = data.set_periods)

    # For each generator, add a column with dispatch values across periods
    for g in data.set_generators
        df[!, Symbol(g)] = [q[g, t] for t in data.set_periods]
    end

    # Ensure output folder exists (e.g. ../results/3bus/)
    mkpath(dirname(outfile))

    # Write DataFrame to CSV
    CSV.write(outfile, df)

    println("Generator dispatch exported to $(outfile)")
    return df
end

# =====================================================
# EXPORT DISPATCH AGGREGATED PER TECHNOLOGY (INCLUDING STORAGE)
# =====================================================

"""
    export_dispatch_aggregated(data, vars; outfile="results/dispatch_aggregated.csv")

Export the generation dispatch aggregated by *technology*, including storage

- `data`  : struct containing sets (generators, periods, etc.)
- `vars`  : dictionary of JuMP variables from the optimization model
- `outfile`: path to the CSV file where results will be saved

Returns a DataFrame with dispatch per technology and period.
"""
function export_dispatch_per_technology(data, vars; outfile="results/dispatch_per_technology.csv")
    q = value.(vars[:q])  # JuMP container with generator dispatch (MW)
    ess_ch  = value.(vars[:ess_ch])   # charging power (MW)
    ess_dch = value.(vars[:ess_dch])  # discharging power (MW)
    
    # Distinct technologies from data
    techs = unique(values(data.GEN_TECH_TYPE))
        
    # Create an empty DataFrame with "Periods" as first column
    df = DataFrame(Periods = data.set_periods)

    # Add columns with aggregate dispatch levels for each generation technology
    for tech in techs
        genlist = [g for g in data.set_generators if data.GEN_TECH_TYPE[g] == tech]
        df[!, Symbol(tech)] = [
            sum(q[g,t] for g in genlist) for t in data.set_periods
        ]
    end

    # Add columns with aggregate ESS discharge (positive)
    df.ESS_dch = [
        sum(ess_dch[s,t] for s in data.set_storage) for t in data.set_periods
    ]

    # Add columns with aggregate ESS charge (negative)
    df.ESS_ch  = [
        -sum(ess_ch[s,t] for s in data.set_storage) for t in data.set_periods
    ]

    # Ensure output folder exists (e.g. ../results/3bus/)
    mkpath(dirname(outfile))

    # Write DataFrame to CSV
    CSV.write(outfile, df)

    println("Aggregate dispatch data exported to $(outfile)")
    return df
end



# =====================================================
# EXPORT STORAGE DISPATCH DISAGGREGATED
# =====================================================

"""
    export_dispatch_storage(data, vars; outfile="results/dispatch_storage.csv")

Export the storage operation (charge, discharge, and SOC) disaggregated by storage unit.

- `data`  : struct containing storage sets
- `vars`  : dictionary of JuMP variables from the optimization model
- `outfile`: path to the CSV file where results will be saved

Returns a DataFrame with charge, discharge, and SOC per storage unit and period.
"""
function export_dispatch_storage(data, vars; outfile="results/dispatch_storage.csv")
    ess_ch  = value.(vars[:ess_ch])   # charging power (MW)
    ess_dch = value.(vars[:ess_dch])  # discharging power (MW)
    ess_soc = value.(vars[:ess_soc])  # state of charge (MWh)

    # Initialize DataFrame with "Periods" as index
    df = DataFrame(Periods = data.set_periods)

    # Add one column per storage unit and variable
    for s in data.set_storage
        df[!, Symbol("$(s)_ch")]   = [ess_ch[s, t]  for t in data.set_periods]
        df[!, Symbol("$(s)_dch")]  = [ess_dch[s, t] for t in data.set_periods]
        df[!, Symbol("$(s)_soc")]  = [ess_soc[s, t] for t in data.set_periods]
    end

    # Create folder if needed and save to CSV
    mkpath(dirname(outfile))
    CSV.write(outfile, df)

    println("Storage dispatch exported to $(outfile)")
    return df
end


# =====================================================
# EXPORT LOCATIONAL MARGINAL PRICES (LMPs)
# =====================================================

"""
    export_lmps(data, vars; outfile="results/dispatch_storage.csv")

Export LMPs per node per period

- `data`  : struct containing storage sets
- `vars`  : dictionary of JuMP variables from the optimization model
- `outfile`: path to the CSV file where results will be saved

Returns a DataFrame with LMPs per node per period.
"""
function export_lmps(data, con_supply_demand; outfile="results/LMPs.csv")
    supply_demand = con_supply_demand[:con_supply_demand]
    
    # Initialize DataFrame with "Periods" as index
    df = DataFrame(Periods = data.set_periods)

    # Add one column of LMPs per node
    for n in data.set_nodes
        df[!, Symbol(n)] = [dual(supply_demand[n,t])/data.H for t in data.set_periods]
    end
    CSV.write(outfile, df)
    
    println("LMPs exported to $(outfile)")
    return df
end



# =====================================================
# Compute general metrics
# =====================================================
"""
Compute general system metrics from the model and data.
- Computes total cost, curtailed demand, and curtailment for a user-specified list of renewable techs.
- Returns a DataFrame with results.
"""
function general_metrics(m, data, vars; curtailed_techs = String[])
    q = value.(vars[:q])     # generation dispatch
    u = value.(vars[:u])     # demand curtailment

    # ----------------------
    # System-wide metrics
    # ----------------------
    total_cost = objective_value(m) / 1e6  # million
    total_demand = sum(data.PEAK_LOAD[n] * data.LOAD_PROFILES[(n,t)] * data.H
                       for n in data.set_nodes, t in data.set_periods)

    curtailed_demand = sum(u[n,t] * data.H for n in data.set_nodes, t in data.set_periods)
    curtailed_demand_pct = 100 * curtailed_demand / total_demand

    # ----------------------
    # Curtailment by tech
    # ----------------------
    metrics = DataFrame(Metric = String[], Value = Float64[])

    push!(metrics, ("Total cost (M\$)", total_cost))
    push!(metrics, ("Curtailed demand (%)", curtailed_demand_pct))

    for tech in curtailed_techs
        dispatched = sum(q[i,t] * data.H
                         for i in data.set_generators, t in data.set_periods
                         if data.GEN_TECH_TYPE[i] == tech)

        potential = sum(data.K[i] * data.GEN_SCALING_FACTOR[(i,t)] * data.H
                        for i in data.set_generators, t in data.set_periods
                        if data.GEN_TECH_TYPE[i] == tech)

        curtail_pct = 100 * (1 - dispatched / potential)
        push!(metrics, ("Curtailed $(tech) (%)", curtail_pct))
    end

    return metrics
end
                    
"""
Export aggregate load time series to CSV (in MW per period). 
"""
function export_aggregate_load(data; outfile="results/aggregate_load.csv")
    load = [sum(data.PEAK_LOAD[n] * data.LOAD_PROFILES[(n,t)]
                for n in data.set_nodes) for t in data.set_periods]
    df = DataFrame(Periods = data.set_periods, Load = load)
    CSV.write(outfile, df)
    println("Aggregate load exported to $(outfile)")
    return df
end
                    
end # module


