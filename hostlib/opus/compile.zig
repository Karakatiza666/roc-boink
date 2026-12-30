//! How build.zig compiles libopus: the decoder for the apps, and the encoder for `boink-sound`.
const std = @import("std");
const Module = std.Build.Module;

/// libopus counts with integers, so each processor gives the same samples and packets. Its parts for single processors
/// and its neural networks stay out.
const common = [_][]const u8{ "-DOPUS_BUILD", "-DOPUS_EXPORT=", "-DVAR_ARRAYS", "-DFIXED_POINT", "-DENABLE_RES24", "-DHAVE_LRINTF", "-fvisibility=hidden", "-ffunction-sections", "-fdata-sections", "-fno-sanitize=undefined" };

const both = [_][]const u8{
    "celt/bands.c",         "celt/celt.c",         "celt/cwrs.c",             "celt/entcode.c",                  "celt/entdec.c",                     "celt/entenc.c",
    "celt/kiss_fft.c",      "celt/laplace.c",      "celt/mathops.c",          "celt/mdct.c",                     "celt/modes.c",                      "celt/pitch.c",
    "celt/celt_lpc.c",      "celt/quant_bands.c",  "celt/rate.c",             "celt/vq.c",                       "celt/celt_decoder.c",               "silk/CNG.c",
    "silk/code_signs.c",    "silk/init_decoder.c", "silk/decode_core.c",      "silk/decode_frame.c",             "silk/decode_parameters.c",          "silk/decode_indices.c",
    "silk/decode_pulses.c", "silk/dec_API.c",      "silk/decoder_set_fs.c",   "silk/gain_quant.c",               "silk/NLSF_decode.c",                "silk/PLC.c",
    "silk/shell_coder.c",   "silk/tables_gain.c",  "silk/tables_LTP.c",       "silk/tables_NLSF_CB_NB_MB.c",     "silk/tables_NLSF_CB_WB.c",          "silk/tables_other.c",
    "silk/NLSF_unpack.c",   "silk/lin2log.c",      "silk/tables_pitch_lag.c", "silk/stereo_MS_to_LR.c",          "silk/tables_pulses_per_block.c",    "silk/bwexpander_32.c",
    "silk/bwexpander.c",    "silk/decode_pitch.c", "silk/log2lin.c",          "silk/LPC_analysis_filter.c",      "silk/LPC_inv_pred_gain.c",          "silk/table_LSF_cos.c",
    "silk/NLSF2A.c",        "silk/LPC_fit.c",      "silk/NLSF_stabilize.c",   "silk/pitch_est_tables.c",         "silk/resampler.c",                  "silk/resampler_private_AR2.c",
    "silk/resampler_rom.c", "silk/sort.c",         "silk/sum_sqr_shift.c",    "silk/stereo_decode_pred.c",       "silk/resampler_private_down_FIR.c", "silk/resampler_private_IIR_FIR.c",
    "src/opus.c",           "src/extensions.c",    "src/opus_decoder.c",      "silk/resampler_private_up2_HQ.c",
};

const encoder_only = [_][]const u8{
    "celt/celt_encoder.c",                  "silk/enc_API.c",                        "silk/encode_indices.c",                   "silk/encode_pulses.c",
    "silk/interpolate.c",                   "silk/LP_variable_cutoff.c",             "silk/NSQ.c",                              "silk/NSQ_del_dec.c",
    "silk/VAD.c",                           "silk/control_audio_bandwidth.c",        "silk/quant_LTP_gains.c",                  "silk/VQ_WMat_EC.c",
    "silk/HP_variable_cutoff.c",            "silk/NLSF_encode.c",                    "silk/NLSF_VQ.c",                          "silk/NLSF_del_dec_quant.c",
    "silk/process_NLSFs.c",                 "silk/stereo_LR_to_MS.c",                "silk/check_control_input.c",              "silk/control_SNR.c",
    "silk/init_encoder.c",                  "silk/control_codec.c",                  "silk/A2NLSF.c",                           "silk/ana_filt_bank_1.c",
    "silk/biquad_alt.c",                    "silk/inner_prod_aligned.c",             "silk/NLSF_VQ_weights_laroia.c",           "silk/resampler_down2_3.c",
    "silk/resampler_down2.c",               "silk/sigm_Q15.c",                       "silk/stereo_encode_pred.c",               "silk/stereo_find_predictor.c",
    "silk/stereo_quant_pred.c",             "silk/fixed/LTP_analysis_filter_FIX.c",  "silk/fixed/LTP_scale_ctrl_FIX.c",         "silk/fixed/corrMatrix_FIX.c",
    "silk/fixed/encode_frame_FIX.c",        "silk/fixed/find_LPC_FIX.c",             "silk/fixed/find_LTP_FIX.c",               "silk/fixed/find_pitch_lags_FIX.c",
    "silk/fixed/find_pred_coefs_FIX.c",     "silk/fixed/noise_shape_analysis_FIX.c", "silk/fixed/process_gains_FIX.c",          "silk/fixed/regularize_correlations_FIX.c",
    "silk/fixed/residual_energy16_FIX.c",   "silk/fixed/residual_energy_FIX.c",      "silk/fixed/warped_autocorrelation_FIX.c", "silk/fixed/apply_sine_window_FIX.c",
    "silk/fixed/autocorr_FIX.c",            "silk/fixed/burg_modified_FIX.c",        "silk/fixed/k2a_FIX.c",                    "silk/fixed/k2a_Q16_FIX.c",
    "silk/fixed/pitch_analysis_core_FIX.c", "silk/fixed/vector_ops_FIX.c",           "silk/fixed/schur64_FIX.c",                "silk/fixed/schur_FIX.c",
    "src/opus_encoder.c",                   "src/repacketizer.c",                    "src/analysis.c",                          "src/mlp.c",
    "src/mlp_data.c",
};

/// The packages that a build reads. Null until they are fetched.
pub const Sources = struct {
    opus: std.Build.LazyPath,
    stb: std.Build.LazyPath,
    dr_libs: std.Build.LazyPath,

    pub fn of(b: *std.Build) ?Sources {
        const opus = b.lazyDependency("opus", .{}) orelse return null;
        return .{ .opus = opus.path("."), .stb = b.dependency("stb", .{}).path("."), .dr_libs = b.dependency("dr_libs", .{}).path(".") };
    }
};

/// The decoder, for a module that has slice.zig.
pub fn addDecoder(b: *std.Build, m: *Module, s: Sources) void {
    addIncludes(b, m, s);
    const t = m.resolved_target.?.result;
    const all = common ++ .{ "-DDISABLE_FLOAT_API", "-Os" };
    // Android on arm64: the app library has the BTI property only when each object has it.
    const flags: []const []const u8 = if (t.abi.isAndroid() and t.cpu.arch == .aarch64) &(all ++ .{"-mbranch-protection=standard"}) else &all;
    m.addCSourceFiles(.{ .root = s.opus, .files = &both, .flags = flags });
}

/// hostlib/opus/NAME.zig with the encoder and the decoders of all source files.
/// `dir`: hostlib from the build root of `b`.
pub fn encoderModule(b: *std.Build, dir: std.Build.LazyPath, name: []const u8, s: Sources, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *Module {
    const options: Module.CreateOptions = .{ .root_source_file = dir.path(b, b.fmt("opus/{s}.zig", .{name})), .target = target, .optimize = optimize, .link_libc = true, .strip = if (optimize == .debug) null else true };
    const m = b.createModule(options);
    var decode_options = options;
    decode_options.root_source_file = dir.path(b, "media/decode.zig");
    const decode = b.createModule(decode_options);
    m.addImport("media_decode", decode);
    // The math of libm.zig in place of that of the C library, no instructions that add and multiply in one step, and
    // no SIMD: then each build machine makes the same bytes.
    const exact = common ++ .{ "-O2", "-ffp-contract=off", "-DDR_MP3_NO_SIMD", "-DSTB_VORBIS_NO_FAST_SCALED_FLOAT" };
    for ([_]*Module{ m, decode }) |x| {
        x.addIncludePath(dir.path(b, "opus/libm"));
        x.addIncludePath(s.stb);
        x.addIncludePath(s.dr_libs);
    }
    addIncludes(b, m, s);
    decode.addCSourceFile(.{ .file = dir.path(b, "media/decode.c"), .flags = &exact });
    m.addCSourceFile(.{ .file = dir.path(b, "opus/flac.c"), .flags = &exact });
    m.addCSourceFiles(.{ .root = s.opus, .files = &(both ++ encoder_only), .flags = &exact });
    return m;
}

fn addIncludes(b: *std.Build, m: *Module, s: Sources) void {
    for ([_][]const u8{ "include", "celt", "silk", "silk/fixed", "." }) |d| m.addIncludePath(s.opus.path(b, d));
}
