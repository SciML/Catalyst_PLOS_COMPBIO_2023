using JSON
using Test

ENV["GKSwstype"] = "100"
driver = isempty(ARGS) ?
    joinpath(dirname(@__DIR__), "Plots", "roadrunner_comparison.jl") : abspath(only(ARGS))

function write_timings(dir, edit; include_bcr)
    files = Dict{String, Any}()
    for (model, ode_method, ssa_method, species) in (
            ("multistate", "Vern6", "RSSA", 9),
            ("multisite2", "BS5", "RSSA", 66),
            ("egfr_net", "VCABM", "RSSACR", 356),
        )
        for (names, ode) in (
                (("roadrunner_ss_sim_ODE_$model", "catalyst_ss_sim_$(ode_method)_NoLinSolver_$model"), true),
                (("roadrunner_SSA_$model", "catalyst_Direct_$model", "catalyst_$(ssa_method)_$model"), false),
            )
            for name in names
                configuration = Dict{String, Any}("time_points" => 2, "state_count" => species)
                if ode
                    configuration["abstol"] = 1.0e-9
                    configuration["reltol"] = 1.0e-6
                end
                files["$name.json"] = Dict(
                    "medians" => [0.5, 0.75], "lengs" => [1.0, 2.0], "configuration" => configuration
                )
            end
        end
    end
    if include_bcr
        for file in ("roadrunner_ss_sim_ODE_BCR.json", "catalyst_CVODE_BDF_sparse_pc_GMRES_BCR.json")
            files[file] = Dict("medians" => [1.0])
        end
    end
    edit(files)
    for (file, data) in files
        open(io -> JSON.print(io, data), joinpath(dir, file), "w")
    end
    return
end

function run_comparison(edit = identity; include_bcr = false)
    return mktempdir() do root
        write_timings(mkpath(joinpath(root, "Benchmarking_results", "Threads_1")), edit; include_bcr)
        plot_dir = mkpath(joinpath(root, "Plots"))
        figures = mkpath(joinpath(plot_dir, "Benchmark_results"))
        plot_script = Module(gensym(:Comparison))
        message = cd(plot_dir) do
            try
                Base.include(plot_script, driver)
                nothing
            catch err
                sprint(showerror, err)
            end
        end
        return (; message, files = readdir(figures))
    end
end

@testset "RoadRunner comparison timing contract" begin
    @testset "matching inputs without BCR" begin
        result = run_comparison()
        @show result.message result.files
        @test isnothing(result.message)
        @test result.files == ["roadrunner_comparison_ode.png", "roadrunner_comparison_ssa.png"]
    end

    rr = "roadrunner_ss_sim_ODE_multistate.json"
    catalyst = "catalyst_ss_sim_Vern6_NoLinSolver_multistate.json"
    for file in (rr, catalyst)
        @testset "legacy input $file" begin
            result = run_comparison(files -> delete!(files[file], "configuration"); include_bcr = true)
            @test result.message isa String && occursin("$file is missing configuration metadata", result.message)
            @test isempty(result.files)
        end
    end
    for (field, value) in (
            "abstol" => 1.0e-8, "reltol" => 1.0e-5, "time_points" => 3, "state_count" => 8,
        )
        @testset "incompatible $field" begin
            result = run_comparison(files -> files[catalyst]["configuration"][field] = value; include_bcr = true)
            @test result.message isa String && occursin("Incompatible configuration.$field", result.message)
            @test isempty(result.files)
        end
    end
    @testset "incomplete ODE configuration" begin
        result = run_comparison(files -> delete!(files[rr]["configuration"], "abstol"); include_bcr = true)
        @test result.message isa String && occursin("invalid configuration.abstol", result.message)
        @test isempty(result.files)
    end
    @testset "different ODE horizons" begin
        result = run_comparison(files -> files[catalyst]["lengs"] = [1.0, 3.0]; include_bcr = true)
        @test result.message isa String && occursin("Mismatched ODE horizons", result.message)
        @test isempty(result.files)
    end
    @testset "ODE tolerances in SSA metadata" begin
        result = run_comparison(files -> files["roadrunner_SSA_multistate.json"]["configuration"]["abstol"] = 1.0e-9; include_bcr = true)
        @test result.message isa String && occursin("ODE tolerances in an SSA configuration", result.message)
        @test isempty(result.files)
    end
    @testset "incompatible SSA variant" begin
        result = run_comparison(files -> files["catalyst_RSSA_multisite2.json"]["configuration"]["state_count"] = 65; include_bcr = true)
        @test result.message isa String &&
            occursin("Incompatible configuration.state_count", result.message) &&
            occursin("catalyst_RSSA_multisite2.json", result.message)
        @test isempty(result.files)
    end
end
