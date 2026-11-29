using BenchmarkTools
using JSON
using Test

backend, method = ARGS[1:2]
benchmark_dir = length(ARGS) == 3 ? abspath(ARGS[3]) : dirname(@__DIR__)
driver = joinpath(benchmark_dir, backend, lowercase(backend) * "_make_benchmark.jl")
is_ode = !(method in ("SSA", "Direct", "SortingDirect", "RSSA", "RSSACR"))

# Both input formats describe A → B with rate 0.2 and initial amounts (16, 8).
function write_model(dir)
    write(
        joinpath(dir, "transfer_no_obs.xml"), """
        <sbml xmlns="http://www.sbml.org/sbml/level2/version3" level="2" version="3">
          <model id="transfer">
            <listOfCompartments><compartment id="cell" size="1"/></listOfCompartments>
            <listOfSpecies>
              <species id="A" compartment="cell" initialAmount="16"/>
              <species id="B" compartment="cell" initialAmount="8"/>
            </listOfSpecies>
            <listOfParameters><parameter id="k" value="0.2"/></listOfParameters>
            <listOfReactions>
              <reaction id="transfer" reversible="false">
                <listOfReactants><speciesReference species="A"/></listOfReactants>
                <listOfProducts><speciesReference species="B"/></listOfProducts>
                <kineticLaw><math xmlns="http://www.w3.org/1998/Math/MathML">
                  <apply><times/><ci>k</ci><ci>A</ci></apply>
                </math></kineticLaw>
              </reaction>
            </listOfReactions>
          </model>
        </sbml>
        """
    )
    return write(
        joinpath(dir, "transfer_no_obs.net"), """
        begin parameters
          1 k 0.2
        end parameters
        begin species
          1 A() 16
          2 B() 8
        end species
        begin reactions
          1 1 2 k
        end reactions
        begin groups
        end groups
        """
    )
end

BenchmarkTools.DEFAULT_PARAMETERS.samples = 1
BenchmarkTools.DEFAULT_PARAMETERS.evals = 1
BenchmarkTools.DEFAULT_PARAMETERS.seconds = 0.01
original_project = dirname(Base.active_project())
empty!(ARGS)
append!(ARGS, ["transfer", method, "0", "0", "1", "NoLinSolver"])
if backend == "Catalyst" && is_ode
    push!(ARGS, "jac")
end

scratch = mktempdir()
runner_dir = mkpath(joinpath(scratch, backend))
results_dir = mkpath(joinpath(scratch, "Benchmarking_results", "Threads_$(Threads.nthreads())"))
for file in ("Project.toml", "Manifest.toml")
    symlink(joinpath(original_project, file), joinpath(runner_dir, file))
end
write_model(mkpath(joinpath(scratch, "Data")))
cd(() -> include(driver), runner_dir)

@testset "$backend $method benchmark contract" begin
    suffix = backend == "Catalyst" && is_ode ? "_jac_NoLinSolver" : ""
    result = JSON.parsefile(joinpath(results_dir, "$(lowercase(backend))_$method$(suffix)_transfer.json"))
    @test result["lengs"] == [1.0]
    @test length(result["medians"]) == 1
    @test all(timing -> isfinite(timing) && timing > 0, result["medians"])
    @test haskey(result, "configuration")
    config = get(result, "configuration", Dict())
    @test get(config, "time_points", nothing) == 2
    @test get(config, "state_count", nothing) == 2
    if is_ode
        @test get(config, "abstol", nothing) == 1.0e-9
        @test get(config, "reltol", nothing) == 1.0e-6
    else
        @test !haskey(config, "abstol")
        @test !haskey(config, "reltol")
    end

    if backend == "RoadRunner"
        @test get(config, "integrator", nothing) == (is_ode ? "cvode" : "gillespie")
        @test get(config, "selections", nothing) == ["time", "A", "B"]
        if is_ode
            effective_abstol = RoadRunner.getCurrentIntegratorParameterDouble(model, "absolute_tolerance")
            effective_reltol = RoadRunner.getCurrentIntegratorParameterDouble(model, "relative_tolerance")
            @show effective_abstol effective_reltol
            @test effective_abstol == 1.0e-9
            @test effective_reltol == 1.0e-6
        else
            RoadRunner.setSeed(model, 2026)
        end
        output = is_ode ? ode_simulate_model(model, 1.0) : ssa_simulate_model(model, 1.0)
        @show size(output)
        @test size(output) == (2, 3)
        @test size(output, 2) > 0 && RoadRunner.getTimeCourseSelectionList(model) == ["time", "A", "B"]
        times = size(output, 2) >= 1 ? output[:, 1] : Float64[]
        saved_states = [row[2:end] for row in eachrow(output)]
        RoadRunner.freeRRInstance(model)
    else
        if is_ode
            problem = remake(oprob; tspan = (0.0, 1.0))
            solution = solve_benchmark_ode(problem, solver; ode_options...)
            @test DiffEqBase.SciMLBase.successful_retcode(solution)
        else
            problem = remake(jprob; tspan = (0.0, 1.0))
            solution = solve_benchmark_ssa(problem; seed = 2026)
        end
        times, saved_states = solution.t, solution.u
    end

    @show times saved_states
    @test times == [0.0, 1.0]
    @test length(saved_states) == 2
    @test saved_states[1] == [16, 8]
    if is_ode
        a = 16 * exp(-0.2)
        expected = [a, 24 - a]
        @test length(saved_states[end]) == length(expected) &&
            all(isapprox.(saved_states[end], expected; atol = 1.0e-9, rtol = 1.0e-5))
    else
        @test length(saved_states[end]) == 2
        @test all(isinteger, saved_states[end])
        @test sum(saved_states[end]) == 24
        @test !isempty(saved_states[end]) && 0 <= first(saved_states[end]) <= 16
        @test saved_states[end] != saved_states[1]
    end
end
