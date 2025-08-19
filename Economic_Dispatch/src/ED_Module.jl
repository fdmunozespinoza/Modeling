module ED_Module

using JuMP, GLPK, CSV, DataFrames

export SystemData, load_data, build_model

"Container for all system sets and parameters"
struct SystemData
    set_nodes::Vector{String}
    set_generators::Vector{String}
    set_gen_technologies::Vector{String}
    set_lines::Vector{String}
    set_periods::Vector{Int}

    # Parameters
    PEAK_LOAD::Dict{String,Float64}                     # Peak load (MW) at each node
    K::Dict{String,Float64}                             # Installed capacity (MW) for each generator
    MC::Dict{String,Float64}                            # Marginal cost (USD/MWh) for each generator
    THERMAL_LIMIT::Dict{String,Float64}                 # Thermal limit (MW) for each line
    SUSCEPTANCE::Dict{String,Float64}                   # Line susceptance (p.u.)
    LOAD_PROFILES::Dict{Tuple{String,Int},Float64}      # Load profile (scaling factor) per node & period
    GEN_SCALING_FACTOR::Dict{Tuple{String,Int},Float64} # Generator scaling factor per generator & period
    GEN_TECH_TYPE::Dict{String, String}                 # Generator technology type

    # Topology
    set_gens_at_node::Dict{String,Vector{String}}       # Generators connected to each node
    set_lines_at_node::Dict{String,Vector{String}}      # Lines incident on each node
    set_nodes_at_line::Dict{String,Vector{String}}      # End nodes of each line
    line_node_incidence::Dict{Tuple{String,String},Int} # Incidence matrix (line,node) -> -1 or +1
   
    # Scalars
    H::Float64                                          # Scaling factor to annualize operations
    VOLL::Float64                                       # Value of Lost Load (USD/MWh)
    ref_bus::String                                     # Reference bus for angle fixing
    
    #Energy Storage Systems ESS
    set_storage::Vector{String}
    ESS_NODE::Dict{String,String}
    ESS_MAX_CAP::Dict{String,Float64}
    ESS_MAX_ENE::Dict{String,Float64}
    ESS_EFF_DCHG::Dict{String,Float64}
    ESS_EFF_CHG::Dict{String,Float64}
end

"""
    load_data(data_dir; voll=1000.0, ref_bus=nothing)

Load all system data from CSV files located in `data_dir`.
Builds sets, parameters, and topology dictionaries and returns them in a `SystemData` object.

Arguments:
- `data_dir`: folder with all input CSVs
- `voll`: Value of Lost Load (USD/MWh), default 1000
- `ref_bus`: optional, name of the reference bus. If not provided, the first bus is used.
"""
function load_data(data_dir::String; voll=1000.0, ref_bus::Union{Nothing,String}=nothing)
    # -------------------
    # BUS DATA
    # -------------------
    df_bus = CSV.read(joinpath(data_dir, "bus.csv"), DataFrame)
    set_nodes = String.(unique(df_bus.BusName))
    PEAK_LOAD = Dict(row.BusName => row.MWLoad for row in eachrow(df_bus))

    # -------------------
    # GENERATOR DATA
    # -------------------
    df_gen = CSV.read(joinpath(data_dir, "gen.csv"), DataFrame)
    set_generators = String.(unique(df_gen.GEN_ID))
    locations = Dict(row.GEN_ID => row.BUS_ID for row in eachrow(df_gen))
    set_gen_technologies = String.(unique(df_gen.TYPE))
    GEN_TECH_TYPE =  Dict(row.GEN_ID => row.TYPE for row in eachrow(df_gen))

    # Invert generator → node mapping to node → list of generators
    set_gens_at_node = Dict{String, Vector{String}}()
    for (gen, node) in locations
        push!(get!(set_gens_at_node, node, String[]), gen)
    end

    K  = Dict(row.GEN_ID => row.INSTALLED_CAP for row in eachrow(df_gen))   # Installed capacity
    MC = Dict(row.GEN_ID => row.HEAT_RATE * row.FUEL_COST for row in eachrow(df_gen)) # Marginal cost

    
    # -------------------
    # BRANCH DATA
    # -------------------
    df_branch = CSV.read(joinpath(data_dir, "branch.csv"), DataFrame)
    set_lines = String.(unique(df_branch.LINE_ID))
    THERMAL_LIMIT = Dict(row.LINE_ID => row.THERMAL_LIMIT for row in eachrow(df_branch))
    SUSCEPTANCE   = Dict(row.LINE_ID => row.S for row in eachrow(df_branch))

    line_node_incidence = Dict{Tuple{String,String}, Int}()
    set_lines_at_node   = Dict{String, Vector{String}}()
    set_nodes_at_line   = Dict{String, Vector{String}}()

    for row in eachrow(df_branch)
        line, from, to = row.LINE_ID, row.FROM_BUS, row.TO_BUS

        # Line-node incidence entries
        line_node_incidence[(line, from)] = -1
        line_node_incidence[(line, to)]   =  1

        # Lines incident to each node
        push!(get!(set_lines_at_node, from, String[]), line)
        push!(get!(set_lines_at_node, to,   String[]), line)

        # Nodes at each line
        set_nodes_at_line[line] = [from, to]
    end

    # -------------------
    # TIME SERIES
    # -------------------
    # Load profiles (values default to 0 if node is not listed)
    df_load = CSV.read(joinpath(data_dir, "time_series_load.csv"), DataFrame)
    set_periods = unique(df_load.Periods)
    LOAD_PROFILES = Dict((n,t) => 0.0 for n in set_nodes, t in set_periods)
    csv_nodes = names(df_load)[2:end]
    for row in eachrow(df_load), node in intersect(csv_nodes, set_nodes)
        LOAD_PROFILES[(node, row.Periods)] = row[node]
    end

    # Generator scaling factors (values default to 1 if generator not listed)
    df_genprof = CSV.read(joinpath(data_dir, "time_series_renewables.csv"), DataFrame)
    GEN_SCALING_FACTOR = Dict((g,t) => 1.0 for g in set_generators, t in df_genprof.Periods)
    csv_gens = names(df_genprof)[2:end]
    for row in eachrow(df_genprof), g in intersect(csv_gens, set_generators)
        GEN_SCALING_FACTOR[(g, row.Periods)] = row[g]
    end

    # -------------------
    # SCALARS
    # -------------------
    # Factor to scale the simulation to annual operations
    N_rep_hours = length(set_periods)
    H = 365*24 / N_rep_hours

    # Reference bus (default = first bus in set_nodes if not provided)
    ref_bus_final = isnothing(ref_bus) ? first(set_nodes) : ref_bus

    # -------------------
    # STORAGE DATA
    # -------------------    
    df_storage = CSV.read(joinpath(data_dir, "storage.csv"), DataFrame)
    set_storage     = String.(df_storage.ESS_ID)
    ESS_NODE        = Dict(row.ESS_ID => row.BUS_ID for row in eachrow(df_storage))
    ESS_MAX_CAP     = Dict(row.ESS_ID => row.POWER_RATING for row in eachrow(df_storage))
    ESS_MAX_ENE     = Dict(row.ESS_ID => row.ENERGY_RATING for row in eachrow(df_storage))
    ESS_EFF_CHG     = Dict(row.ESS_ID => row.EFF_CHG for row in eachrow(df_storage))
    ESS_EFF_DCHG    = Dict(row.ESS_ID => row.EFF_DCHG for row in eachrow(df_storage))
    
    return SystemData(
        set_nodes,
        set_generators,
        set_gen_technologies,
        set_lines,
        set_periods,
        PEAK_LOAD, K, MC, THERMAL_LIMIT, SUSCEPTANCE,
        LOAD_PROFILES, GEN_SCALING_FACTOR, GEN_TECH_TYPE,
        set_gens_at_node, set_lines_at_node, set_nodes_at_line, line_node_incidence,
        H, voll, ref_bus_final,
        set_storage, ESS_NODE, ESS_MAX_CAP, ESS_MAX_ENE, ESS_EFF_CHG, ESS_EFF_DCHG
    )
end

"""
    build_model(data; solver=GLPK.Optimizer)

Create and return a JuMP model using the information in `SystemData`.
"""
function build_model(data::SystemData; solver=GLPK.Optimizer)
    m = Model(solver)

    # -------------------
    # VARIABLES
    # -------------------
    @variable(m, q[i in data.set_generators, t in data.set_periods] >= 0) # Dispatch levels (MW)
    @variable(m, u[n in data.set_nodes, t in data.set_periods] >= 0)      # Load curtailment (MW)
    @variable(m, f[l in data.set_lines, t in data.set_periods])           # Power flows (MW)
    @variable(m, angle[n in data.set_nodes, t in data.set_periods])       # Voltage angles (rad)
    # ESS variables
    @variable(m, ess_ch[s in data.set_storage, t in data.set_periods] >= 0)   # charging power (MW)
    @variable(m, ess_dch[s in data.set_storage, t in data.set_periods] >= 0) # discharging power (MW)
    @variable(m, ess_soc[s in data.set_storage, t in data.set_periods] >= 0) # state of charge (MWh)

    # -------------------
    # OBJECTIVE FUNCTION
    # -------------------
    @objective(m, Min,
        sum(data.H * data.MC[i] * q[i,t] for i in data.set_generators, t in data.set_periods) +
        sum(data.VOLL * data.H * u[n,t] for n in data.set_nodes, t in data.set_periods)
    )

    # -------------------
    # CONSTRAINTS
    # -------------------

    # Supply = Demand balance at each node and period
    con_supply_demand=@constraint(m, [n in data.set_nodes, t in data.set_periods],
        sum(q[i,t] for i in data.set_gens_at_node[n]) +
        u[n,t] +
        sum(f[l,t] * data.line_node_incidence[(l,n)] for l in data.set_lines_at_node[n])+
        sum(ess_dch[s,t] for s in data.set_storage if data.ESS_NODE[s] == n)-
        sum(ess_ch[s,t]  for s in data.set_storage if data.ESS_NODE[s] == n)   ==
        data.PEAK_LOAD[n] * data.LOAD_PROFILES[(n,t)]
    )

    # Maximum generation output constraint
    con_max_generation=@constraint(m, [i in data.set_generators, t in data.set_periods],
        q[i,t] <= data.K[i] * data.GEN_SCALING_FACTOR[(i,t)]
    )
    # Maximum load curtailment per bus and period
    con_max_load_curtailment=@constraint(m, [n in data.set_nodes, t in data.set_periods],
        u[n,t] <= data.PEAK_LOAD[n] * data.LOAD_PROFILES[(n,t)]
    )
    # Line thermal limits (max and min)
    con_max_flow=@constraint(m, [l in data.set_lines, t in data.set_periods],  f[l,t] <=  data.THERMAL_LIMIT[l])
    con_min_flow=@constraint(m, [l in data.set_lines, t in data.set_periods], -f[l,t] <=  data.THERMAL_LIMIT[l])

    # Kirchhoff’s Voltage Law: flow = susceptance * angle difference
    con_KVL=@constraint(m, [l in data.set_lines, t in data.set_periods],
                f[l,t] == data.SUSCEPTANCE[l] * sum(angle[n,t]*data.line_node_incidence[(l,n)] for n in data.set_nodes_at_line[l])
    )

    # Reference bus (fix angle at one node to 0 to avoid degeneracy)
    con_reference=@constraint(m, [t in data.set_periods], angle[data.ref_bus, t] == 0)
            
    # ESS max power while charging
    con_ess_max_p_ch=@constraint(m, [s in data.set_storage, t in data.set_periods],
    ess_ch[s,t] <= data.ESS_MAX_CAP[s]
    )
    
    # ESS max power while discharging
    con_ess_max_p_dch=@constraint(m, [s in data.set_storage, t in data.set_periods],
    ess_dch[s,t] <= data.ESS_MAX_CAP[s]
    )
    
    # ESS max state of charge
    con_ess_max_soc=@constraint(m, [s in data.set_storage, t in data.set_periods],
    ess_soc[s,t] <= data.ESS_MAX_ENE[s]
    )
    
    # Energy balance
    for s in data.set_storage
        for t in data.set_periods
            if t == 1
                @constraint(m,
                    ess_soc[s,t] ==
                        data.ESS_EFF_CHG[s]   * ess_ch[s,t] -
                        (1/data.ESS_EFF_DCHG[s]) * ess_dch[s,t]
                )
            else
                @constraint(m,
                    ess_soc[s,t] ==
                        ess_soc[s,t-1] +
                        data.ESS_EFF_CHG[s]   * ess_ch[s,t] -
                        (1/data.ESS_EFF_DCHG[s]) * ess_dch[s,t]
                )
            end
        end
    end
    

    # Return the model and variables
    vars = Dict(:q => q, :u => u, :f => f, :angle => angle,
            :ess_ch => ess_ch, :ess_dch => ess_dch, :ess_soc => ess_soc
            )
    con_supply_demand = Dict(:con_supply_demand => con_supply_demand)

    return m, vars, con_supply_demand
end

end # module
