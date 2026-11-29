using JSON
using Statistics

const COMPARISON_RESULTS = "../Benchmarking_results/Threads_1"

function comparison_timings(files...; ode = false)
    fields = ode ? ("time_points", "state_count", "abstol", "reltol") : ("time_points", "state_count")
    timings = map(files) do file
        data = JSON.parsefile(joinpath(COMPARISON_RESULTS, file))
        config = get(data, "configuration", nothing)
        config isa AbstractDict ||
            error("$file is missing configuration metadata. Regenerate both timing sets on the same machine.")
        for field in fields
            value = get(config, field, nothing)
            expected_type = field in ("time_points", "state_count") ? Integer : Real
            (value isa expected_type && !(value isa Bool) && isfinite(value) && value > 0) ||
                error("$file has missing or invalid configuration.$field")
        end
        if !ode && (haskey(config, "abstol") || haskey(config, "reltol"))
            error("$file has ODE tolerances in an SSA configuration")
        end
        lengs = get(data, "lengs", nothing)
        medians = get(data, "medians", nothing)
        (lengs isa AbstractVector && medians isa AbstractVector && !isempty(lengs) && length(lengs) == length(medians)) ||
            error("$file must have matching, nonempty lengs and medians arrays")
        if ode
            all(t -> t isa Real && !(t isa Bool) && isfinite(t) && t > 0, lengs) ||
                error("$file must have positive, finite ODE horizons in lengs")
        end
        return (; file, config, lengs, medians)
    end

    reference = first(timings)
    for other in Base.tail(timings)
        for field in fields
            reference.config[field] == other.config[field] ||
                error("Incompatible configuration.$field in $(reference.file) and $(other.file): $(reference.config[field]) vs $(other.config[field])")
        end
        if ode
            reference.lengs == other.lengs ||
                error("Mismatched ODE horizons (lengs) in $(reference.file) and $(other.file): $(reference.lengs) vs $(other.lengs)")
        end
    end
    return timings
end

function ode_medians(model, method)
    rr, catalyst = comparison_timings(
        "roadrunner_ss_sim_ODE_$model.json",
        "catalyst_ss_sim_$(method)_NoLinSolver_$model.json";
        ode = true
    )
    return first(rr.medians), first(catalyst.medians)
end

function ssa_timings(model, method)
    return comparison_timings(
        "roadrunner_SSA_$model.json",
        "catalyst_Direct_$model.json",
        "catalyst_$(method)_$model.json"
    )
end

rr_ode_multistate, catalyst_ode_multistate = ode_medians("multistate", "Vern6")
rr_ode_multisite2, catalyst_ode_multisite2 = ode_medians("multisite2", "BS5")
rr_ode_egfr_net, catalyst_ode_egfr_net = ode_medians("egfr_net", "VCABM")

rr_multistate, catalyst_multistate_direct, catalyst_multistate = ssa_timings("multistate", "RSSA")
rr_multisite2, catalyst_multisite2_direct, catalyst_multisite2 = ssa_timings("multisite2", "RSSA")
rr_egfr_net, catalyst_egfr_net_direct, catalyst_egfr_net = ssa_timings("egfr_net", "RSSACR")

using Plots

### ---------- ---------- Make Figures ---------- ---------- ###
default(framestyle = :box, legendfontsize = 12, guidefontsize = 12, titlefontsize = 12, gridalpha = 0.2, gridlinewidth = 2, legend = :topleft)

# SSA comparison plot.
plot(catalyst_multistate.lengs, catalyst_multistate.medians; xaxis = :log10, yaxis = :log10, lw = 4, label = "Catalyst (RSSA, via JumpProcesses)")
plot!(rr_multistate.lengs, rr_multistate.medians, ; xaxis = :log10, yaxis = :log10, lw = 4, label = "RoadRunner (Direct)", title = "Multistate SSA benchmarks")
multistate_ssa_plot = plot!(catalyst_multistate.lengs, catalyst_multistate_direct.medians; xaxis = :log10, yaxis = :log10, lw = 4, label = "Catalyst (Direct, via JumpProcesses)", xguide = "Model (physical) final time (s)", yguide = "Simulation runtime (ms)")

plot(catalyst_multisite2.lengs, catalyst_multisite2.medians; xaxis = :log10, yaxis = :log10, lw = 4, label = "Catalyst (Direct, via JumpProcesses)")
plot!(rr_multisite2.lengs, rr_multisite2.medians, ; xaxis = :log10, yaxis = :log10, lw = 4, label = "RoadRunner (Direct)", xguide = "Model (physical) final time (s)", title = "Multisite2 SSA benchmarks", yguide = "Simulation runtime (ms)")
multisite2_ssa_plot = plot!(catalyst_multisite2.lengs, catalyst_multisite2_direct.medians; xaxis = :log10, yaxis = :log10, lw = 4, label = "Catalyst (Direct, via JumpProcesses)", xguide = "Model (physical) final time (s)", yguide = "Simulation runtime (ms)")

plot(catalyst_egfr_net.lengs, catalyst_egfr_net.medians; xaxis = :log10, yaxis = :log10, lw = 4, label = "JumpProcesses (RSSA)")
plot!(rr_egfr_net.lengs, rr_egfr_net.medians, ; xaxis = :log10, yaxis = :log10, lw = 4, label = "RoadRunner (Direct)", xguide = "Model (physical) final time (s)", title = "Egfr_net SSA benchmarks", yguide = "Simulation runtime (ms)")
egfr_net_ssa_plot = plot!(catalyst_egfr_net_direct.lengs, catalyst_egfr_net_direct.medians; xaxis = :log10, yaxis = :log10, lw = 4, legend = :bottomright, label = "Catalyst (Direct, via JumpProcesses)", xguide = "Model (physical) final time (s)", yguide = "Simulation runtime (ms)")

plot_ssa = plot(multistate_ssa_plot, multisite2_ssa_plot, egfr_net_ssa_plot, layout = (1, 3), size = (1500, 450), left_margin = 10Plots.Measures.mm, bottom_margin = 10Plots.Measures.mm, top_margin = 6Plots.Measures.mm)
savefig(plot_ssa, "Benchmark_results/roadrunner_comparison_ssa.png")

# ODE comparison plot.
plot([1], [catalyst_ode_multistate]; color = 1, label = "Catalyst (via OrdinaryDiffEq)", seriestype = :bar, fillrange = 0.09, yaxis = :log10)
multistate_ode_plot = plot!([2], [rr_ode_multistate]; color = 2, label = "RoadRunner", fillrange = 0.09, seriestype = :bar, yaxis = :log10, xtick = [], title = "Multistate ODE benchmarks", yguide = "Simulation runtime (ms)", ylimit = (0.09, 1.01))

plot([1], [catalyst_ode_multisite2]; color = 1, label = "Catalyst (via OrdinaryDiffEq)", seriestype = :bar, fillrange = 0.09, yaxis = :log10, ylimit = (0.09, 10.01))
multisite2_ode_plot = plot!([2], [rr_ode_multisite2]; color = 2, label = "RoadRunner", fillrange = 0.09, seriestype = :bar, yaxis = :log10, xtick = [], title = "Multisite2 ODE benchmarks", yguide = "Simulation runtime (ms)", ylimit = (0.09, 10.01))

plot([1], [catalyst_ode_egfr_net]; color = 1, label = "Catalyst (via OrdinaryDiffEq)", seriestype = :bar, yaxis = :log10, fillrange = 9.0, ylimit = (9.0, 1001.0))
egfr_net_ode_plot = plot!([2], [rr_ode_egfr_net]; color = 2, label = "RoadRunner", seriestype = :bar, yaxis = :log10, fillrange = 9.0, xtick = [], title = "Egfr_net ODE benchmarks", yguide = "Simulation runtime (ms)", ylimit = (9.0, 1001.0))

plot_ode = plot(multistate_ode_plot, multisite2_ode_plot, egfr_net_ode_plot, layout = (1, 3), size = (1500, 450), left_margin = 10Plots.Measures.mm, top_margin = 6Plots.Measures.mm)
savefig(plot_ode, "Benchmark_results/roadrunner_comparison_ode.png")
