#############################################
# Economic Dispatch Model
#############################################

This repository contains a simple Economic Dispatch (ED) model implemented in Julia using JuMP, together with input data, scripts to run the model, and Python plotting utilities. Other case studies can be tested using the same structure for input data. 

---------------------------------------------
#Repository Structure
---------------------------------------------

- src/			Contains Julia modules
	- ED_Module.jl: data loading and model formulation
	- ResultsIO.jl: result export and general metrics 

- data/					Input CSV files defining buses, generators, storage, loads, and periods
	- 3-bus_example/	Data for 3-bus test case

- results/				Output directory with CSV files 
	- 3-bus_example/
		- dispatch_gen.csv
		- dispatch_storage.csv
		- dispatch_per_technology.csv
		- lmps.csv
		- aggregate_load.csv
		- plots/ (PDF visualizations)

- scripts/
	- run_ED_3-bus_example.ipynb Jupyter notebook demonstrating how to build, solve, and export results
	- plots_ED_3-bus_example.py Python script for plotting dispatch results and aggregate load

---------------------------------------------
# Dependencies
---------------------------------------------

- Julia ≥ 1.11
- Packages: JuMP, GLPK, DataFrames, PrettyTables, CSV, Plots, Revise

---------------------------------------------
# Optional (for plotting)
---------------------------------------------

- Python ≥ 3.10
- Packages: pandas, matplotlib

---------------------------------------------
# Running the model
---------------------------------------------

Directly from the notebook "run_ED_3-bus_example.ipynb"
This will:
- Load the 3-bus example data
- Build and solve the ED model with GLPK
- Print summary statistics (# of buses, generators, storage, etc.)
- Export dispatch, LMPs, and general metrics to CSV

---------------------------------------------
# Plotting
---------------------------------------------

Run in Python:
python plots_ED_3-bus_example.py

This generates a stacked area chart of dispatch by technology and adds a line for aggregate load. 
The plot is saved as:
results/3-bus_example/plots/dispatch_plot.pdf
