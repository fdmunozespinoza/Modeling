import pandas as pd
import matplotlib.pyplot as plt

# Load CSV
df = pd.read_csv("../results/3-bus_example/dispatch_per_technology.csv")
df_load = pd.read_csv("../results/3-bus_example/aggregate_load.csv")

# Set "Periods" as index (needed for stacked area plots)
df = df.set_index("Periods")
df_load = df_load.set_index("Periods")

# Desired order of stack
order = ["ESS_ch", "Hydro","NG","Wind","Solar","ESS_dch"]

# Reorder DataFrame
df_ordered = df[order]

# Define a custom pastel palette (hex codes)
pastel_colors = {
    "ESS_ch": "#825fb0",   # soft lavender
    "Hydro": "#78c7d3",    # pastel blue
    "NG": "#af657a",       # 
    "Wind": "#6cafd1",     # light sky
    "Solar": "#dcd46c",    # pastel yellow
    "ESS_dch": "#825fb0"   # pink-lilac
}

# Build color list in the same order as "order"
colors = [pastel_colors[tech] for tech in order]

# plit into positive vs negative ---
positive = df_ordered.clip(lower=0)
negative = df_ordered.clip(upper=0)

fig, ax = plt.subplots(figsize=(10,6))

# Plot positive stack (generation)
ax.stackplot(df.index, positive.T, labels=order, colors=colors)

# Plot negative stack (charging) below x-axis
ax.stackplot(df.index, negative.T, colors=colors)

# Plot aggregate load as black line
ax.plot(df_load.index, df_load["Load"], color="black", linewidth=1.5, label="Load")

ax.axhline(0, color="black", linewidth=0.8)  # add zero line

ax.set_title("Dispatch by Technology")
ax.set_xlabel("Period")
ax.set_ylabel("MW")
plt.legend(title="Technology", bbox_to_anchor=(1.05, 1), loc="upper left")
plt.tight_layout()
plt.savefig("../results/3-bus_example/plots/dispatch_plot.pdf", bbox_inches="tight")
plt.close()