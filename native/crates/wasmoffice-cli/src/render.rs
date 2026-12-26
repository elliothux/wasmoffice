//! `wasmoffice render` subcommand combining `Session::prepare_render_scene` with `wasmoffice-raster`.

use serde_json::{json, Value};
use wasmoffice_host::{
    atomic_write_bytes, check_output_path, Engine, Format, OpenSessionOptions, RenderSceneRequest,
    RenderTargetSpec, WriteOptions,
};
use wasmoffice_raster::{
    execute_flat_scene, execute_flat_scene_rgba, ExecuteOptions, RenderBackground,
    RenderBudgetLimits, RenderOutput,
};

use crate::args::{RenderArgs, RenderBackgroundArg, RenderFormatArg};
use crate::exit::{CliError, EXIT_BUDGET, EXIT_OK};
use crate::inspect::detect_format;

const PNG_SIGNATURE: &[u8; 8] = b"\x89PNG\r\n\x1a\n";

fn build_target_spec(format: Format, args: &RenderArgs) -> Result<(RenderTargetSpec, String), CliError> {
    let rect = args.rect.map(|r| [r.x, r.y, r.width, r.height]);
    match format {
        Format::Docx | Format::Pdf => {
            if args.slide.is_some() || args.sheet.is_some() || args.range.is_some() || args.sheet_page.is_some() {
                return Err(CliError::usage(
                    "invalid-target",
                    format!("{} render supports --page (and optional --rect), not --slide/--sheet", format.as_str().to_uppercase()),
                ));
            }
            let page = args.page.unwrap_or(1);
            let label = format!("{}:page:{page}", format.as_str());
            Ok((RenderTargetSpec::Page { page, rect }, label))
        }
        Format::Pptx => {
            if args.page.is_some() || args.sheet.is_some() || args.range.is_some() || args.sheet_page.is_some() {
                return Err(CliError::usage(
                    "invalid-target",
                    "PPTX render supports --slide (and optional --rect), not --page/--sheet",
                ));
            }
            let slide = args.slide.unwrap_or(1);
            let label = format!("pptx:slide:{slide}");
            Ok((RenderTargetSpec::Slide { slide, rect }, label))
        }
        Format::Xlsx => {
            if args.page.is_some() || args.slide.is_some() || args.rect.is_some() {
                return Err(CliError::usage(
                    "invalid-target",
                    "XLSX render supports --sheet [--range] [--sheet-page], not --page/--slide/--rect",
                ));
            }
            if let Some(page) = args.sheet_page {
                let sheet_id = args.sheet.clone().ok_or_else(|| {
                    CliError::usage("missing-sheet", "--sheet-page requires --sheet <id>")
                })?;
                let label = format!("xlsx:sheetPage:{sheet_id}:{page}");
                Ok((
                    RenderTargetSpec::SheetPage {
                        sheet_id,
                        page,
                        range: args.range.clone(),
                    },
                    label,
                ))
            } else {
                let label = format!(
                    "xlsx:sheet:{}",
                    args.sheet.as_deref().unwrap_or("")
                );
                Ok((
                    RenderTargetSpec::Sheet {
                        sheet_id: args.sheet.clone(),
                        range: args.range.clone(),
                        max_rows: None,
                        max_cols: None,
                    },
                    label,
                ))
            }
        }
        Format::Inspect | Format::Importer => Err(CliError::usage(
            "unsupported-format",
            format!("Cannot render {} format", format.as_str()),
        )),
    }
}

fn compute_dimensions(
    logical_width: f64,
    logical_height: f64,
    scale_arg: Option<f64>,
    max_edge_arg: Option<f64>,
) -> Result<(u32, u32, f64, bool), CliError> {
    if !logical_width.is_finite() || !logical_height.is_finite() || logical_width <= 0.0 || logical_height <= 0.0 {
        return Err(CliError::input(
            "empty-target",
            "Render target has empty or non-finite bounds",
        ));
    }
    let requested_scale = scale_arg.unwrap_or(1.0);
    if !requested_scale.is_finite() || requested_scale <= 0.0 {
        return Err(CliError::usage(
            "invalid-scale",
            format!("--scale must be a positive finite number (got {requested_scale})"),
        ));
    }
    if let Some(max_edge) = max_edge_arg {
        if !max_edge.is_finite() || max_edge <= 0.0 {
            return Err(CliError::usage(
                "invalid-max-edge",
                format!("--max-edge must be a positive finite number (got {max_edge})"),
            ));
        }
        let max_logical = logical_width.max(logical_height);
        let scale_factor = requested_scale.min(max_edge / max_logical);
        let max_edge_int = max_edge.floor().max(1.0);
        let wf = (logical_width * scale_factor).round().min(max_edge_int).max(1.0);
        let hf = (logical_height * scale_factor).round().min(max_edge_int).max(1.0);
        if wf > u32::MAX as f64 || hf > u32::MAX as f64 {
            return Err(CliError {
                exit_code: EXIT_BUDGET,
                code: "limit-exceeded".into(),
                message: "Computed render dimensions overflow u32".into(),
                part: String::new(),
                offset: -1,
            });
        }
        Ok((wf as u32, hf as u32, scale_factor, true))
    } else {
        let wf = (logical_width * requested_scale).ceil().max(1.0);
        let hf = (logical_height * requested_scale).ceil().max(1.0);
        if !wf.is_finite() || !hf.is_finite() || wf > u32::MAX as f64 || hf > u32::MAX as f64 {
            return Err(CliError {
                exit_code: EXIT_BUDGET,
                code: "limit-exceeded".into(),
                message: "Computed render dimensions overflow u32".into(),
                part: String::new(),
                offset: -1,
            });
        }
        Ok((wf as u32, hf as u32, requested_scale, false))
    }
}

pub fn run(engine: &Engine, args: &RenderArgs) -> Result<(Value, i32), CliError> {
    // Reject bad destination paths, existing files without --force, and input aliases before work.
    check_output_path(Some(&args.file), &args.out, args.force).map_err(CliError::from)?;

    let format = detect_format(
        engine,
        &args.file,
        args.password.as_deref(),
        args.font_dir.as_deref(),
    )?;
    let (target_spec, target_label) = build_target_spec(format, args)?;

    let mut limits = RenderBudgetLimits::default();
    if let Some(max_edge_limit) = args.max_edge_limit {
        limits.max_edge = max_edge_limit;
    }
    if let Some(max_pixels) = args.max_pixels {
        limits.max_pixels = max_pixels;
    }
    if let Some(max_working_set) = args.max_working_set {
        limits.max_working_set_bytes = max_working_set;
    }
    limits.validate().map_err(CliError::from)?;

    let session = engine.open_session(format).map_err(CliError::from)?;
    if let Some(dir) = &args.font_dir {
        session.load_font_dir(dir).map_err(CliError::from)?;
    }
    let open_opts = OpenSessionOptions {
        password: args.password.clone(),
        filename: args.file.file_name().and_then(|s| s.to_str()).map(ToOwned::to_owned),
        profile: session.profile(),
        cancel: None,
    };
    session.open_file(&args.file, &open_opts).map_err(CliError::from)?;

    let transparent = args.background == RenderBackgroundArg::Transparent;
    let scene_req = RenderSceneRequest {
        target: target_spec,
        transparent,
        strict_fonts: args.strict_fonts,
        allow_hidden: args.allow_hidden,
        max_scene_bytes: None,
        max_image_bytes: None,
    };
    let packet = session
        .prepare_render_scene(&scene_req, None, None)
        .map_err(CliError::from)?;

    let (pixel_w, pixel_h, scale_factor, use_explicit_size) = compute_dimensions(
        packet.logical_width,
        packet.logical_height,
        args.scale,
        args.max_edge,
    )?;

    let background = match args.background {
        RenderBackgroundArg::White => RenderBackground::White,
        RenderBackgroundArg::Transparent => RenderBackground::Transparent,
    };
    let background_str = match args.background {
        RenderBackgroundArg::White => "white",
        RenderBackgroundArg::Transparent => "transparent",
    };
    let output_kind = match args.format {
        RenderFormatArg::Png => RenderOutput::Png,
        RenderFormatArg::Rgba => RenderOutput::Rgba,
    };
    let output_str = match args.format {
        RenderFormatArg::Png => "png",
        RenderFormatArg::Rgba => "rgba",
    };

    let exec_opts = ExecuteOptions {
        scale: if use_explicit_size { None } else { Some(scale_factor) },
        width: if use_explicit_size { Some(pixel_w) } else { None },
        height: if use_explicit_size { Some(pixel_h) } else { None },
        region_index: 0,
        target: Some(&target_label),
        outlines: Some(&packet.outlines),
        images: Some(&packet.images),
        background,
        limits,
        output: output_kind,
        cancel: None,
        tile_size: args.tile_size,
    };

    let (width, height, stride, bytes) = match args.format {
        RenderFormatArg::Png => {
            let rendered = execute_flat_scene(&packet.scene_bytes, &exec_opts).map_err(CliError::from)?;
            if !rendered.bytes.starts_with(PNG_SIGNATURE) {
                return Err(CliError::output(
                    "output-invalid-png",
                    "Rendered output is missing PNG signature header",
                ));
            }
            (rendered.width, rendered.height, rendered.stride, rendered.bytes)
        }
        RenderFormatArg::Rgba => {
            let rendered = execute_flat_scene_rgba(&packet.scene_bytes, &exec_opts).map_err(CliError::from)?;
            let expected = (rendered.width as usize)
                .checked_mul(rendered.height as usize)
                .and_then(|p| p.checked_mul(4))
                .ok_or_else(|| CliError::output("output-invalid-rgba", "RGBA byte length overflow"))?;
            if rendered.rgba.len() != expected {
                return Err(CliError::output(
                    "output-invalid-rgba",
                    format!("RGBA output length mismatch (expected {expected}, got {})", rendered.rgba.len()),
                ));
            }
            (rendered.width, rendered.height, rendered.stride, rendered.rgba)
        }
    };

    atomic_write_bytes(
        Some(&args.file),
        &args.out,
        &bytes,
        output_str,
        &WriteOptions { force: args.force },
    )
    .map_err(CliError::from)?;

    let sx = if use_explicit_size {
        width as f64 / packet.logical_width
    } else {
        scale_factor
    };
    let sy = if use_explicit_size {
        height as f64 / packet.logical_height
    } else {
        scale_factor
    };
    let t = packet.transform;
    let mut meta = json!({
        "format": format.as_str(),
        "target": packet.target_meta,
        "revision": packet.revision,
        "width": width,
        "height": height,
        "output": output_str,
        "background": background_str,
        "stride": stride,
        "transform": {
            "a": sx * t[0],
            "b": sy * t[1],
            "c": sx * t[2],
            "d": sy * t[3],
            "e": sx * t[4],
            "f": sy * t[5],
        },
        "fontSubstitutions": packet.font_substitutions,
        "degradations": packet.degradations,
        "bytesWritten": bytes.len(),
        "outputPath": args.out.display().to_string(),
    });
    if let Some(total) = packet.total_count {
        meta["totalCount"] = Value::from(total);
    }

    Ok((meta, EXIT_OK))
}
