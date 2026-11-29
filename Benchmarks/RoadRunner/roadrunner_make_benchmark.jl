### Preparations ###

# Activate local environment.
import Pkg
Pkg.activate(".")
println("Threads in use: $(Threads.nthreads())")

# Fetch packages.
using BenchmarkTools
using JSON
using RoadRunner
using Plots
using TimerOutputs

# Declares a serilization function.
function serialize_benchmarks(benchmarks, lengs, methodName, configuration)
    ss_sim && (methodName = "ss_sim_" * methodName)
    medians = map(bm -> median(bm.times) / 1000000, benchmarks)
    return open("../Benchmarking_results/Threads_$(Threads.nthreads())/roadrunner_$(methodName)_$(modelName).json", "w") do f
        JSON.print(f, Dict("benchmarks" => benchmarks, "medians" => medians, "lengs" => lengs, "configuration" => configuration))
    end
end

# Reads input selection.
if isempty(ARGS) # For running in VSCode
    modelName, methodName, minT, maxT, nT = ["multistate", "ODE", "1.301", "1.301", "1"]
    ss_sim = true
else
    modelName, methodName, minT, maxT, nT = ARGS[1:5]
    ss_sim = in("ss_sim", ARGS)
end

# Sets benchmarking lengths
lengs = 10 .^ (range(parse(Float64, minT), stop = parse(Float64, maxT), length = parse(Int64, nT)));

# Helper functions

# Load model.
begin
    filename = "../Data/$(modelName)_no_obs.xml"
    opened_file = open(filename)
    sbml_str = read(filename, String)
    close(opened_file)
    model = RoadRunner.createRRInstance()
    RoadRunner.loadSBML(model, sbml_str)
end

const BENCHMARK_TIME_POINTS = 2

function benchmark_model(model, lengs, methodName)
    methodName in ("ODE", "SSA") || error("Invalid method name given: $methodName")
    is_ode = methodName == "ODE"
    integrator = is_ode ? "cvode" : "gillespie"
    RoadRunner.setCurrentIntegrator(model, integrator)
    RoadRunner.setCurrentIntegratorParameterBoolean(model, "variable_step_size", 0)
    RoadRunner.setNumPoints(model, BENCHMARK_TIME_POINTS)
    RoadRunner.setTimeCourseSelectionList(model, join(["time"; RoadRunner.getFloatingSpeciesIds(model)], ","))
    selections = RoadRunner.getTimeCourseSelectionList(model)
    configuration = (
        integrator = RoadRunner.getCurrentIntegratorName(model),
        time_points = BENCHMARK_TIME_POINTS,
        state_count = length(selections) - 1,
        selections = selections,
    )

    if is_ode
        RoadRunner.setCurrentIntegratorParameterDouble(model, "absolute_tolerance", 1.0e-9)
        RoadRunner.setCurrentIntegratorParameterDouble(model, "relative_tolerance", 1.0e-6)
        abstol = RoadRunner.getCurrentIntegratorParameterDouble(model, "absolute_tolerance")
        reltol = RoadRunner.getCurrentIntegratorParameterDouble(model, "relative_tolerance")
        (abstol, reltol) == (1.0e-9, 1.0e-6) || error("Unexpected CVODE tolerances: abstol=$abstol, reltol=$reltol")
        configuration = (; configuration..., abstol, reltol)
    end

    simulate = is_ode ? ode_simulate_model : ssa_simulate_model
    benchmarks = map(lengs) do l
        @benchmark $simulate($model, $l)
    end
    return benchmarks, configuration
end

function ode_simulate_model(model, l)
    RoadRunner.resetRR(model)
    return RoadRunner.simulateEx(model, 0.0, l, BENCHMARK_TIME_POINTS)
end

function ssa_simulate_model(model, l)
    RoadRunner.resetRR(model)
    return RoadRunner.gillespieEx(model, 0.0, l)
end

### Benchmarking ###

# Proclaims benchmark begins.
println("\n-----     Beginning benchmarks for $(modelName) using $(methodName).     -----")

# Make benchmarks.
benchmarks, configuration = benchmark_model(model, lengs, methodName)
serialize_benchmarks(benchmarks, lengs, methodName, configuration)

# Proclaims benchmark over.
println("-----     Benchmark finished.     -----")
