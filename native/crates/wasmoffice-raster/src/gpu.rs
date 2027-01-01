//! Vello WebGL2 GPU backend lifecycle, GLSL mask/blit/overlay passes, texture ownership,
//! G06 atomic staging-to-default-framebuffer presentation, and explicit zero-leak teardown.

#[cfg(not(target_arch = "wasm32"))]
pub fn gpu_feature_enabled() -> bool {
    true
}

#[cfg(all(feature = "gpu", not(target_arch = "wasm32")))]
pub fn create_scene(width: u16, height: u16) -> vello_gpu::Scene {
    vello_gpu::Scene::new(width, height)
}

#[cfg(all(feature = "webgpu", not(target_arch = "wasm32")))]
pub fn wgpu_backends_available() -> wgpu::Backends {
    wgpu::Backends::all()
}

#[cfg(all(feature = "gpu", target_arch = "wasm32"))]
mod webgl {
    use std::collections::HashMap;

    use vello_common::TextureId;
    use vello_common::color::AlphaColor;
    use vello_common::fearless_simd::Level;
    use vello_common::peniko::Fill;
    use vello_gpu::{
        RenderSettings, Resources, Scene, WebGlRenderOptions, WebGlRenderTarget, WebGlRenderer,
        WebGlTextureBindings,
    };
    use wasm_bindgen::JsCast;
    use web_sys::{
        HtmlCanvasElement, WebGl2RenderingContext, WebGlFramebuffer, WebGlProgram,
        WebGlRenderbuffer, WebGlShader, WebGlTexture, WebGlUniformLocation,
        WebGlVertexArrayObject,
    };

    use crate::asset_store::AssetStore;
    use crate::cpu_ops::*;
    use crate::error::RasterError;
    use crate::wosc::*;

    const FULLSCREEN_VS: &str = r#"#version 300 es
precision highp float;
uniform int u_flip_v;
out vec2 v_uv;
void main() {
    vec2 pos = vec2((gl_VertexID == 1) ? 3.0 : -1.0, (gl_VertexID == 2) ? 3.0 : -1.0);
    float u = pos.x * 0.5 + 0.5;
    float v = pos.y * 0.5 + 0.5;
    v_uv = (u_flip_v != 0) ? vec2(u, 1.0 - v) : vec2(u, v);
    gl_Position = vec4(pos, 0.0, 1.0);
}
"#;

    const LUMA_FS: &str = r#"#version 300 es
precision highp float;
in vec2 v_uv;
uniform sampler2D u_mask;
uniform int u_luminosity;
out vec4 fragColor;
void main() {
    vec4 px = texture(u_mask, v_uv);
    float a = px.a;
    float val = a;
    if (u_luminosity != 0) {
        if (a <= 0.0) {
            val = 0.0;
        } else {
            vec3 straight = clamp(px.rgb / a, 0.0, 1.0);
            val = clamp(dot(straight, vec3(0.299, 0.587, 0.114)) * a, 0.0, 1.0);
        }
    }
    // Premultiplied alpha mask for Compose::DestIn.
    fragColor = vec4(val, val, val, val);
}
"#;

    const BLIT_FS: &str = r#"#version 300 es
precision highp float;
in vec2 v_uv;
uniform sampler2D u_tex;
out vec4 fragColor;
void main() {
    fragColor = texture(u_tex, v_uv);
}
"#;

    const OVERLAY_VS: &str = r#"#version 300 es
precision highp float;
uniform vec4 u_rect;
uniform vec2 u_viewport;
void main() {
    vec2 corner = vec2(float(gl_VertexID & 1), float((gl_VertexID >> 1) & 1));
    vec2 ndc = ((u_rect.xy + corner * u_rect.zw) / u_viewport) * 2.0 - 1.0;
    gl_Position = vec4(ndc, 0.0, 1.0);
}
"#;

    const OVERLAY_FS: &str = r#"#version 300 es
precision highp float;
uniform vec4 u_color;
out vec4 fragColor;
void main() {
    fragColor = vec4(u_color.rgb * u_color.a, u_color.a);
}
"#;

    fn compile_shader(gl: &WebGl2RenderingContext, kind: u32, src: &str) -> Result<WebGlShader, String> {
        let sh = gl.create_shader(kind).ok_or("create_shader failed")?;
        gl.shader_source(&sh, src);
        gl.compile_shader(&sh);
        if !gl
            .get_shader_parameter(&sh, WebGl2RenderingContext::COMPILE_STATUS)
            .as_bool()
            .unwrap_or(false)
        {
            let log = gl.get_shader_info_log(&sh).unwrap_or_else(|| "shader compile failed".into());
            gl.delete_shader(Some(&sh));
            return Err(log);
        }
        Ok(sh)
    }

    fn link_program(gl: &WebGl2RenderingContext, vs_src: &str, fs_src: &str) -> Result<WebGlProgram, String> {
        let vs = compile_shader(gl, WebGl2RenderingContext::VERTEX_SHADER, vs_src)?;
        let fs = match compile_shader(gl, WebGl2RenderingContext::FRAGMENT_SHADER, fs_src) {
            Ok(s) => s,
            Err(e) => {
                gl.delete_shader(Some(&vs));
                return Err(e);
            }
        };
        let Some(prog) = gl.create_program() else {
            gl.delete_shader(Some(&vs));
            gl.delete_shader(Some(&fs));
            return Err("create_program failed".into());
        };
        gl.attach_shader(&prog, &vs);
        gl.attach_shader(&prog, &fs);
        gl.link_program(&prog);
        gl.delete_shader(Some(&vs));
        gl.delete_shader(Some(&fs));
        if !gl
            .get_program_parameter(&prog, WebGl2RenderingContext::LINK_STATUS)
            .as_bool()
            .unwrap_or(false)
        {
            let log = gl.get_program_info_log(&prog).unwrap_or_else(|| "program link failed".into());
            gl.delete_program(Some(&prog));
            return Err(log);
        }
        Ok(prog)
    }

    fn create_rgba_texture(
        gl: &WebGl2RenderingContext,
        w: u16,
        h: u16,
        data: Option<&[u8]>,
        linear: bool,
    ) -> Result<WebGlTexture, String> {
        let tex = gl.create_texture().ok_or("create_texture failed")?;
        gl.bind_texture(WebGl2RenderingContext::TEXTURE_2D, Some(&tex));
        gl.pixel_storei(WebGl2RenderingContext::UNPACK_PREMULTIPLY_ALPHA_WEBGL, 0);
        gl.pixel_storei(WebGl2RenderingContext::UNPACK_FLIP_Y_WEBGL, 0);
        let filter = if linear { WebGl2RenderingContext::LINEAR } else { WebGl2RenderingContext::NEAREST } as i32;
        gl.tex_parameteri(WebGl2RenderingContext::TEXTURE_2D, WebGl2RenderingContext::TEXTURE_WRAP_S, WebGl2RenderingContext::CLAMP_TO_EDGE as i32);
        gl.tex_parameteri(WebGl2RenderingContext::TEXTURE_2D, WebGl2RenderingContext::TEXTURE_WRAP_T, WebGl2RenderingContext::CLAMP_TO_EDGE as i32);
        gl.tex_parameteri(WebGl2RenderingContext::TEXTURE_2D, WebGl2RenderingContext::TEXTURE_MIN_FILTER, filter);
        gl.tex_parameteri(WebGl2RenderingContext::TEXTURE_2D, WebGl2RenderingContext::TEXTURE_MAG_FILTER, filter);
        gl.tex_image_2d_with_i32_and_i32_and_i32_and_format_and_type_and_opt_u8_array(
            WebGl2RenderingContext::TEXTURE_2D,
            0,
            WebGl2RenderingContext::RGBA8 as i32,
            i32::from(w),
            i32::from(h),
            0,
            WebGl2RenderingContext::RGBA,
            WebGl2RenderingContext::UNSIGNED_BYTE,
            data,
        )
        .map_err(|e| {
            gl.delete_texture(Some(&tex));
            format!("tex_image_2d failed: {e:?}")
        })?;
        Ok(tex)
    }

    fn create_depth_rb(gl: &WebGl2RenderingContext, w: u16, h: u16) -> Result<WebGlRenderbuffer, String> {
        let rb = gl.create_renderbuffer().ok_or("create_renderbuffer failed")?;
        gl.bind_renderbuffer(WebGl2RenderingContext::RENDERBUFFER, Some(&rb));
        gl.renderbuffer_storage(
            WebGl2RenderingContext::RENDERBUFFER,
            WebGl2RenderingContext::DEPTH_COMPONENT24,
            i32::from(w),
            i32::from(h),
        );
        Ok(rb)
    }

    struct LumaPass {
        program: WebGlProgram,
        u_flip_v: Option<WebGlUniformLocation>,
        u_mask: Option<WebGlUniformLocation>,
        u_luminosity: Option<WebGlUniformLocation>,
    }

    struct BlitPass {
        program: WebGlProgram,
        u_flip_v: Option<WebGlUniformLocation>,
        u_tex: Option<WebGlUniformLocation>,
    }

    struct OverlayPass {
        program: WebGlProgram,
        u_rect: Option<WebGlUniformLocation>,
        u_viewport: Option<WebGlUniformLocation>,
        u_color: Option<WebGlUniformLocation>,
    }

    struct MaskSlot {
        src_tex: WebGlTexture,
        out_tex: WebGlTexture,
        depth: WebGlRenderbuffer,
        texture_id: TextureId,
        width: u16,
        height: u16,
    }

    #[derive(Clone, Copy)]
    pub(crate) struct GpuImageEntry {
        pub(crate) texture_id: TextureId,
        pub(crate) width: u16,
        pub(crate) height: u16,
    }

    pub(crate) struct OwnedTexture {
        pub(crate) tex: WebGlTexture,
        pub(crate) entry: GpuImageEntry,
    }

    pub(crate) enum PendingGpuKind {
        Content,
        OverlayOnly,
    }

    /// Real Vello WebGL2 renderer with staging/content/presented surfaces and zero-leak Drop.
    pub struct WebGl2Backend {
        pub(crate) gl: WebGl2RenderingContext,
        pub(crate) renderer: Option<WebGlRenderer>,
        pub(crate) resources: Option<Resources>,
        pub(crate) bindings: WebGlTextureBindings,
        pub(crate) width: u16,
        pub(crate) height: u16,
        pub(crate) content_tex: Option<WebGlTexture>,
        pub(crate) presented_tex: Option<WebGlTexture>,
        pub(crate) staging_tex: Option<WebGlTexture>,
        pub(crate) overlay_staging_tex: Option<WebGlTexture>,
        pub(crate) render_depth: Option<WebGlRenderbuffer>,
        pub(crate) pending_kind: Option<PendingGpuKind>,
        fbo: Option<WebGlFramebuffer>,
        vao: Option<WebGlVertexArrayObject>,
        luma_pass: Option<LumaPass>,
        blit_pass: Option<BlitPass>,
        overlay_pass: Option<OverlayPass>,
        pub(crate) images: HashMap<(u64, u64), OwnedTexture>,
        tinted_images: HashMap<(u64, u64, Rgba8), OwnedTexture>,
        mask_slots: Vec<MaskSlot>,
        next_tex_id: u64,
        pub(crate) has_presented: bool,
        pub(crate) destroyed: bool,
    }

    impl WebGl2Backend {
        pub fn new(canvas: &HtmlCanvasElement, width: u16, height: u16) -> Result<Self, String> {
            canvas.set_width(u32::from(width));
            canvas.set_height(u32::from(height));
            let (renderer, resources) = WebGlRenderer::new_with(canvas, RenderSettings::default(), true)
                .map_err(|e| format!("WebGlRenderer::new_with: {e:?}"))?;
            let gl = canvas
                .get_context("webgl2")
                .map_err(|e| format!("get_context(webgl2): {e:?}"))?
                .ok_or("webgl2 context unavailable")?
                .dyn_into::<WebGl2RenderingContext>()
                .map_err(|_| "failed to cast webgl2 context")?;

            let mut backend = Self {
                gl,
                renderer: Some(renderer),
                resources: Some(resources),
                bindings: WebGlTextureBindings::new(),
                width,
                height,
                content_tex: None,
                presented_tex: None,
                staging_tex: None,
                overlay_staging_tex: None,
                render_depth: None,
                pending_kind: None,
                fbo: None,
                vao: None,
                luma_pass: None,
                blit_pass: None,
                overlay_pass: None,
                images: HashMap::new(),
                tinted_images: HashMap::new(),
                mask_slots: Vec::new(),
                next_tex_id: 1,
                has_presented: false,
                destroyed: false,
            };

            let init_res = (|| -> Result<(), String> {
                let lp = link_program(&backend.gl, FULLSCREEN_VS, LUMA_FS)?;
                backend.luma_pass = Some(LumaPass {
                    u_flip_v: backend.gl.get_uniform_location(&lp, "u_flip_v"),
                    u_mask: backend.gl.get_uniform_location(&lp, "u_mask"),
                    u_luminosity: backend.gl.get_uniform_location(&lp, "u_luminosity"),
                    program: lp,
                });
                let bp = link_program(&backend.gl, FULLSCREEN_VS, BLIT_FS)?;
                backend.blit_pass = Some(BlitPass {
                    u_flip_v: backend.gl.get_uniform_location(&bp, "u_flip_v"),
                    u_tex: backend.gl.get_uniform_location(&bp, "u_tex"),
                    program: bp,
                });
                let op = link_program(&backend.gl, OVERLAY_VS, OVERLAY_FS)?;
                backend.overlay_pass = Some(OverlayPass {
                    u_rect: backend.gl.get_uniform_location(&op, "u_rect"),
                    u_viewport: backend.gl.get_uniform_location(&op, "u_viewport"),
                    u_color: backend.gl.get_uniform_location(&op, "u_color"),
                    program: op,
                });
                backend.vao = Some(backend.gl.create_vertex_array().ok_or("create_vertex_array failed")?);
                backend.fbo = Some(backend.gl.create_framebuffer().ok_or("create_framebuffer failed")?);
                backend.content_tex = Some(create_rgba_texture(&backend.gl, width, height, None, false)?);
                backend.presented_tex = Some(create_rgba_texture(&backend.gl, width, height, None, false)?);
                backend.staging_tex = Some(create_rgba_texture(&backend.gl, width, height, None, false)?);
                backend.overlay_staging_tex = Some(create_rgba_texture(&backend.gl, width, height, None, false)?);
                backend.render_depth = Some(create_depth_rb(&backend.gl, width, height)?);
                Ok(())
            })();
            if let Err(err) = init_res {
                backend.destroy_gl_resources();
                return Err(err);
            }
            Ok(backend)
        }

        pub fn width(&self) -> u16 {
            self.width
        }

        pub fn height(&self) -> u16 {
            self.height
        }

        /// Run a minimal clear + blit pass to verify WebGL2 init and error-free presentation.
        pub fn probe_minimal(&self) -> Result<(), String> {
            if self.destroyed {
                return Err("webgl backend disposed".into());
            }
            let fbo = self.fbo.as_ref().ok_or("missing fbo")?;
            let content = self.content_tex.as_ref().ok_or("missing content texture")?;
            self.drain_gl_errors();
            bind_color_target(&self.gl, fbo, content, self.width, self.height);
            self.gl.disable(WebGl2RenderingContext::DEPTH_TEST);
            self.gl.disable(WebGl2RenderingContext::SCISSOR_TEST);
            self.gl.clear_color(1.0, 1.0, 1.0, 1.0);
            self.gl.clear(WebGl2RenderingContext::COLOR_BUFFER_BIT);
            self.blit_texture_to_target(content, None, true)
                .map_err(|e| e.to_string())?;
            self.gl.flush();
            self.check_gl_error("probe_minimal")
                .map_err(|e| e.to_string())
        }

        pub fn has_image(&self, img_id: u64, img_ver: u64) -> bool {
            self.images.contains_key(&(img_id, img_ver))
        }

        pub fn upload_image(
            &mut self,
            img_id: u64,
            img_ver: u64,
            width: u16,
            height: u16,
            straight_rgba: &[u8],
        ) -> Result<(), String> {
            let premul = premultiply_rgba(straight_rgba);
            let tex = create_rgba_texture(&self.gl, width, height, Some(&premul), true)?;
            let tid = TextureId(self.next_tex_id);
            self.next_tex_id += 1;
            self.bindings.insert(tid, tex.clone(), width, height);
            let entry = GpuImageEntry { texture_id: tid, width, height };
            if let Some(old) = self.images.insert((img_id, img_ver), OwnedTexture { tex, entry }) {
                self.bindings.remove(old.entry.texture_id);
                self.gl.delete_texture(Some(&old.tex));
                let stale: Vec<_> = self
                    .tinted_images
                    .keys()
                    .copied()
                    .filter(|&(id, ver, _)| id == img_id && ver == img_ver)
                    .collect();
                for k in stale {
                    if let Some(tinted) = self.tinted_images.remove(&k) {
                        self.bindings.remove(tinted.entry.texture_id);
                        self.gl.delete_texture(Some(&tinted.tex));
                    }
                }
            }
            Ok(())
        }

        pub fn sync_assets(&mut self, assets: &AssetStore) -> Result<(), String> {
            for ((id, ver), img) in assets.iter_images() {
                if !self.images.contains_key(&(id, ver)) {
                    self.upload_image(id, ver, img.width, img.height, &img.straight_rgba)?;
                }
            }
            Ok(())
        }

        pub fn evict_images(&mut self, keys: &[(u64, u64)]) {
            for &(img_id, img_ver) in keys {
                if let Some(old) = self.images.remove(&(img_id, img_ver)) {
                    self.bindings.remove(old.entry.texture_id);
                    self.gl.delete_texture(Some(&old.tex));
                }
                let stale: Vec<_> = self
                    .tinted_images
                    .keys()
                    .copied()
                    .filter(|&(id, ver, _)| id == img_id && ver == img_ver)
                    .collect();
                for k in stale {
                    if let Some(tinted) = self.tinted_images.remove(&k) {
                        self.bindings.remove(tinted.entry.texture_id);
                        self.gl.delete_texture(Some(&tinted.tex));
                    }
                }
            }
        }

        pub(crate) fn drain_gl_errors(&self) {
            while self.gl.get_error() != WebGl2RenderingContext::NO_ERROR {}
        }

        pub(crate) fn check_gl_error(&self, ctx: &str) -> Result<(), RasterError> {
            let err = self.gl.get_error();
            if err != WebGl2RenderingContext::NO_ERROR {
                return Err(RasterError::StateError(format!("GL error in {ctx}: 0x{err:x}")));
            }
            Ok(())
        }

        pub(crate) fn ensure_tinted_image(
            &mut self,
            assets: &AssetStore,
            img_id: u64,
            img_ver: u64,
            color: Rgba8,
        ) -> Result<GpuImageEntry, RasterError> {
            let key = (img_id, img_ver, color);
            if let Some(owned) = self.tinted_images.get(&key) {
                return Ok(owned.entry);
            }
            let asset = assets.image(img_id, img_ver).ok_or_else(|| {
                RasterError::MissingResource(vec![ResourceRef::image(img_id, img_ver)])
            })?;
            let mut tinted = vec![0u8; asset.straight_rgba.len()];
            for (src, dst) in asset
                .straight_rgba
                .as_chunks::<4>()
                .0
                .iter()
                .zip(tinted.as_chunks_mut::<4>().0.iter_mut())
            {
                let mask_a = (u32::from(src[3]) * u32::from(color.a) + 127) / 255;
                dst[0] = ((u32::from(color.r) * mask_a + 127) / 255) as u8;
                dst[1] = ((u32::from(color.g) * mask_a + 127) / 255) as u8;
                dst[2] = ((u32::from(color.b) * mask_a + 127) / 255) as u8;
                dst[3] = mask_a as u8;
            }
            let tex = create_rgba_texture(&self.gl, asset.width, asset.height, Some(&tinted), false)
                .map_err(RasterError::StateError)?;
            let tid = TextureId(self.next_tex_id);
            self.next_tex_id += 1;
            self.bindings.insert(tid, tex.clone(), asset.width, asset.height);
            let entry = GpuImageEntry { texture_id: tid, width: asset.width, height: asset.height };
            self.tinted_images.insert(key, OwnedTexture { tex, entry });
            Ok(entry)
        }

        fn ensure_mask_slot(&mut self, idx: usize, w: u16, h: u16) -> Result<(), RasterError> {
            if self.mask_slots.get(idx).is_some_and(|s| s.width == w && s.height == h) {
                return Ok(());
            }
            let src_tex = create_rgba_texture(&self.gl, w, h, None, false).map_err(RasterError::StateError)?;
            let out_tex = create_rgba_texture(&self.gl, w, h, None, false).map_err(RasterError::StateError)?;
            let depth = create_depth_rb(&self.gl, w, h).map_err(RasterError::StateError)?;
            let tid = TextureId(self.next_tex_id);
            self.next_tex_id += 1;
            self.bindings.insert(tid, out_tex.clone(), w, h);
            let slot = MaskSlot { src_tex, out_tex, depth, texture_id: tid, width: w, height: h };
            if idx < self.mask_slots.len() {
                let old = std::mem::replace(&mut self.mask_slots[idx], slot);
                self.bindings.remove(old.texture_id);
                self.gl.delete_texture(Some(&old.src_tex));
                self.gl.delete_texture(Some(&old.out_tex));
                self.gl.delete_renderbuffer(Some(&old.depth));
            } else {
                self.mask_slots.push(slot);
            }
            Ok(())
        }

        pub(crate) fn render_mask_texture(
            &mut self,
            slot_idx: usize,
            mask_kind: MaskKind,
            mask_bounds: Rect,
            prims: &[MaskPrim],
            canvas_tf: Mat2D,
            bbox: [u16; 4],
        ) -> Result<TextureId, RasterError> {
            let [bx, by, bw, bh] = bbox;
            self.ensure_mask_slot(slot_idx, bw, bh)?;
            let (src_tex, out_tex, depth, tid) = {
                let s = &self.mask_slots[slot_idx];
                (s.src_tex.clone(), s.out_tex.clone(), s.depth.clone(), s.texture_id)
            };
            let mut mask_scene = Scene::new_with(bw, bh, Level::try_detect().unwrap_or(Level::baseline()));
            mask_scene.set_transform(to_affine(Mat2D::translate(-f64::from(bx), -f64::from(by)).multiply(canvas_tf)));
            for prim in prims {
                match prim {
                    MaskPrim::Rect { rect, color } => {
                        mask_scene.set_paint(to_alpha_color(*color, 1.0));
                        mask_scene.fill_rect(&to_krect(*rect));
                    }
                    MaskPrim::Radial { cx0, cy0, r0, cx1, cy1, r1, stops } => {
                        mask_scene.set_paint(build_radial_gradient(*cx0, *cy0, *r0, *cx1, *cy1, *r1, stops, 1.0));
                        mask_scene.fill_rect(&to_krect(mask_bounds));
                    }
                    MaskPrim::Path { even_odd, color, segs } => {
                        mask_scene.set_fill_rule(if *even_odd { Fill::EvenOdd } else { Fill::NonZero });
                        mask_scene.set_paint(to_alpha_color(*color, 1.0));
                        mask_scene.fill_path(&segs_to_bezpath(segs));
                    }
                }
            }
            let renderer = self.renderer.as_mut().ok_or_else(|| RasterError::StateError("webgl renderer disposed".into()))?;
            let resources = self.resources.as_mut().ok_or_else(|| RasterError::StateError("webgl resources disposed".into()))?;
            let target = renderer
                .create_texture_target(&src_tex, Some(&depth), bw, bh)
                .map_err(|e| RasterError::StateError(format!("mask target: {e:?}")))?;
            let mut opts = WebGlRenderOptions::default();
            opts.clear_color = AlphaColor::TRANSPARENT;
            opts.flip_y = false;
            renderer
                .render(
                    &mask_scene,
                    resources,
                    WebGlRenderTarget::Texture(&target),
                    &self.bindings,
                    opts,
                )
                .map_err(|e| RasterError::StateError(format!("mask render: {e:?}")))?;

            let fbo = self.fbo.as_ref().ok_or_else(|| RasterError::StateError("missing fbo".into()))?;
            let vao = self.vao.as_ref().ok_or_else(|| RasterError::StateError("missing vao".into()))?;
            let luma = self.luma_pass.as_ref().ok_or_else(|| RasterError::StateError("missing luma pass".into()))?;
            bind_color_target(&self.gl, fbo, &out_tex, bw, bh);
            self.gl.disable(WebGl2RenderingContext::DEPTH_TEST);
            self.gl.disable(WebGl2RenderingContext::BLEND);
            self.gl.disable(WebGl2RenderingContext::SCISSOR_TEST);
            self.gl.use_program(Some(&luma.program));
            self.gl.bind_vertex_array(Some(vao));
            self.gl.uniform1i(luma.u_flip_v.as_ref(), 0);
            self.gl.active_texture(WebGl2RenderingContext::TEXTURE0);
            self.gl.bind_texture(WebGl2RenderingContext::TEXTURE_2D, Some(&src_tex));
            self.gl.uniform1i(luma.u_mask.as_ref(), 0);
            self.gl.uniform1i(luma.u_luminosity.as_ref(), i32::from(matches!(mask_kind, MaskKind::Luminosity)));
            self.gl.draw_arrays(WebGl2RenderingContext::TRIANGLES, 0, 3);
            self.gl.bind_vertex_array(None);
            self.gl.bind_framebuffer(WebGl2RenderingContext::FRAMEBUFFER, None);
            Ok(tid)
        }

        pub(crate) fn blit_texture_to_target(
            &self,
            src: &WebGlTexture,
            dst: Option<&WebGlTexture>,
            flip_v: bool,
        ) -> Result<(), RasterError> {
            let fbo = self.fbo.as_ref().ok_or_else(|| RasterError::StateError("missing fbo".into()))?;
            let vao = self.vao.as_ref().ok_or_else(|| RasterError::StateError("missing vao".into()))?;
            let blit = self.blit_pass.as_ref().ok_or_else(|| RasterError::StateError("missing blit pass".into()))?;
            if let Some(dst_tex) = dst {
                bind_color_target(&self.gl, fbo, dst_tex, self.width, self.height);
            } else {
                self.gl.bind_framebuffer(WebGl2RenderingContext::FRAMEBUFFER, None);
                self.gl.viewport(0, 0, i32::from(self.width), i32::from(self.height));
            }
            self.gl.disable(WebGl2RenderingContext::DEPTH_TEST);
            self.gl.disable(WebGl2RenderingContext::BLEND);
            self.gl.disable(WebGl2RenderingContext::SCISSOR_TEST);
            self.gl.use_program(Some(&blit.program));
            self.gl.bind_vertex_array(Some(vao));
            self.gl.uniform1i(blit.u_flip_v.as_ref(), i32::from(flip_v));
            self.gl.active_texture(WebGl2RenderingContext::TEXTURE0);
            self.gl.bind_texture(WebGl2RenderingContext::TEXTURE_2D, Some(src));
            self.gl.uniform1i(blit.u_tex.as_ref(), 0);
            self.gl.draw_arrays(WebGl2RenderingContext::TRIANGLES, 0, 3);
            self.gl.bind_vertex_array(None);
            self.gl.bind_framebuffer(WebGl2RenderingContext::FRAMEBUFFER, None);
            Ok(())
        }

        pub(crate) fn draw_overlays_into(&self, dst: &WebGlTexture, overlays: &[OverlayItem]) -> Result<(), RasterError> {
            if overlays.is_empty() {
                return Ok(());
            }
            let fbo = self.fbo.as_ref().ok_or_else(|| RasterError::StateError("missing fbo".into()))?;
            let vao = self.vao.as_ref().ok_or_else(|| RasterError::StateError("missing vao".into()))?;
            let ov_pass = self.overlay_pass.as_ref().ok_or_else(|| RasterError::StateError("missing overlay pass".into()))?;
            bind_color_target(&self.gl, fbo, dst, self.width, self.height);
            self.gl.disable(WebGl2RenderingContext::DEPTH_TEST);
            self.gl.disable(WebGl2RenderingContext::SCISSOR_TEST);
            self.gl.enable(WebGl2RenderingContext::BLEND);
            self.gl.blend_func(WebGl2RenderingContext::ONE, WebGl2RenderingContext::ONE_MINUS_SRC_ALPHA);
            self.gl.use_program(Some(&ov_pass.program));
            self.gl.bind_vertex_array(Some(vao));
            self.gl.uniform2f(ov_pass.u_viewport.as_ref(), f32::from(self.width), f32::from(self.height));
            for ov in overlays {
                if ov.rect.is_empty() || ov.color.a == 0 {
                    continue;
                }
                self.gl.uniform4f(ov_pass.u_rect.as_ref(), ov.rect.x as f32, ov.rect.y as f32, ov.rect.w as f32, ov.rect.h as f32);
                self.gl.uniform4f(
                    ov_pass.u_color.as_ref(),
                    f32::from(ov.color.r) / 255.0,
                    f32::from(ov.color.g) / 255.0,
                    f32::from(ov.color.b) / 255.0,
                    f32::from(ov.color.a) / 255.0,
                );
                self.gl.draw_arrays(WebGl2RenderingContext::TRIANGLE_STRIP, 0, 4);
            }
            self.gl.disable(WebGl2RenderingContext::BLEND);
            self.gl.bind_vertex_array(None);
            self.gl.bind_framebuffer(WebGl2RenderingContext::FRAMEBUFFER, None);
            Ok(())
        }

        /// Stage an overlay-only update into `overlay_staging_tex` without modifying presented state.
        pub fn stage_overlay_only(
            &mut self,
            overlays: &[OverlayItem],
            fail_on_alloc: bool,
            fail_on_commit: bool,
        ) -> Result<(), RasterError> {
            self.pending_kind = None;
            if self.destroyed {
                return Err(RasterError::StateError("webgl backend disposed".into()));
            }
            if fail_on_alloc {
                return Err(RasterError::InjectedFault("allocation fault on overlay".into()));
            }
            self.drain_gl_errors();
            let content = self
                .content_tex
                .clone()
                .ok_or_else(|| RasterError::StateError("missing content texture".into()))?;
            let ov_staging = self
                .overlay_staging_tex
                .clone()
                .ok_or_else(|| RasterError::StateError("missing overlay staging texture".into()))?;
            self.blit_texture_to_target(&content, Some(&ov_staging), false)?;
            self.draw_overlays_into(&ov_staging, overlays)?;
            self.check_gl_error("stage_overlay_only")?;
            if fail_on_commit {
                return Err(RasterError::InjectedFault("commit fault on overlay".into()));
            }
            self.pending_kind = Some(PendingGpuKind::OverlayOnly);
            Ok(())
        }

        /// Blit staged `overlay_staging_tex` to default framebuffer and verify `NO_ERROR` without swapping.
        pub fn publish_staged(&mut self, fail_on_commit: bool) -> Result<(), RasterError> {
            if self.destroyed {
                self.pending_kind = None;
                return Err(RasterError::StateError("webgl backend disposed".into()));
            }
            if self.pending_kind.is_none() {
                return Err(RasterError::StateError("no staged webgl2 frame".into()));
            }
            if fail_on_commit {
                self.pending_kind = None;
                return Err(RasterError::InjectedFault("atomic commit fault".into()));
            }
            self.drain_gl_errors();
            let ov_staging = self
                .overlay_staging_tex
                .clone()
                .ok_or_else(|| RasterError::StateError("missing overlay staging texture".into()))?;
            self.blit_texture_to_target(&ov_staging, None, true)?;
            self.gl.flush();
            if let Err(err) = self.check_gl_error("publish_staged") {
                self.pending_kind = None;
                return Err(err);
            }
            Ok(())
        }

        /// Promote the already-published staged textures into `content_tex` and `presented_tex`.
        pub fn commit_staged(&mut self) -> Result<(), RasterError> {
            let kind = self
                .pending_kind
                .take()
                .ok_or_else(|| RasterError::StateError("no staged webgl2 frame".into()))?;
            if matches!(kind, PendingGpuKind::Content) {
                let staged = self
                    .staging_tex
                    .take()
                    .ok_or_else(|| RasterError::StateError("missing staging texture".into()))?;
                let old_content = self.content_tex.replace(staged);
                self.staging_tex = old_content;
            }
            let ov_staging = self
                .overlay_staging_tex
                .take()
                .ok_or_else(|| RasterError::StateError("missing overlay staging texture".into()))?;
            let old_presented = self.presented_tex.replace(ov_staging);
            self.overlay_staging_tex = old_presented;
            self.has_presented = true;
            Ok(())
        }

        pub fn discard_staged(&mut self) {
            self.pending_kind = None;
        }

        /// Atomic overlay-only update: zero content rasterization, never touches default FB on fault.
        pub fn commit_overlay_only(
            &mut self,
            overlays: &[OverlayItem],
            fail_on_alloc: bool,
            fail_on_commit: bool,
        ) -> Result<(), RasterError> {
            self.stage_overlay_only(overlays, fail_on_alloc, fail_on_commit)?;
            self.publish_staged(false)?;
            self.commit_staged()
        }

        /// Read top-down straight RGBA8 pixels from the atomically committed `presented_tex`.
        pub fn read_rgba(&self) -> Result<Vec<u8>, String> {
            if self.destroyed {
                return Err("webgl backend disposed".into());
            }
            let w = usize::from(self.width);
            let h = usize::from(self.height);
            if !self.has_presented {
                return Ok(vec![255u8; w * h * 4]);
            }
            let fbo = self.fbo.as_ref().ok_or("missing fbo")?;
            let presented = self.presented_tex.as_ref().ok_or("missing presented texture")?;
            bind_color_target(&self.gl, fbo, presented, self.width, self.height);
            let mut buf = vec![0u8; w * h * 4];
            let res = self.gl.read_pixels_with_opt_u8_array(
                0,
                0,
                i32::from(self.width),
                i32::from(self.height),
                WebGl2RenderingContext::RGBA,
                WebGl2RenderingContext::UNSIGNED_BYTE,
                Some(&mut buf),
            );
            self.gl.bind_framebuffer(WebGl2RenderingContext::FRAMEBUFFER, None);
            res.map_err(|e| format!("read_pixels failed: {e:?}"))?;
            // `presented_tex` is rendered with `flip_y = false`, so row 0 is already top-down.
            Ok(unpremultiply_rgba(&buf))
        }

        /// Explicitly delete every wrapper GL object and drop `WebGlRenderer` + `Resources`.
        pub fn destroy_gl_resources(&mut self) {
            if self.destroyed {
                return;
            }
            self.destroyed = true;
            self.pending_kind = None;
            for (_, img) in self.images.drain() {
                self.bindings.remove(img.entry.texture_id);
                self.gl.delete_texture(Some(&img.tex));
            }
            for (_, img) in self.tinted_images.drain() {
                self.bindings.remove(img.entry.texture_id);
                self.gl.delete_texture(Some(&img.tex));
            }
            for slot in self.mask_slots.drain(..) {
                self.bindings.remove(slot.texture_id);
                self.gl.delete_texture(Some(&slot.src_tex));
                self.gl.delete_texture(Some(&slot.out_tex));
                self.gl.delete_renderbuffer(Some(&slot.depth));
            }
            for tex in [
                self.content_tex.take(),
                self.presented_tex.take(),
                self.staging_tex.take(),
                self.overlay_staging_tex.take(),
            ]
            .into_iter()
            .flatten()
            {
                self.gl.delete_texture(Some(&tex));
            }
            if let Some(rb) = self.render_depth.take() {
                self.gl.delete_renderbuffer(Some(&rb));
            }
            if let Some(fbo) = self.fbo.take() {
                self.gl.delete_framebuffer(Some(&fbo));
            }
            if let Some(vao) = self.vao.take() {
                self.gl.delete_vertex_array(Some(&vao));
            }
            if let Some(p) = self.luma_pass.take() {
                self.gl.delete_program(Some(&p.program));
            }
            if let Some(p) = self.blit_pass.take() {
                self.gl.delete_program(Some(&p.program));
            }
            if let Some(p) = self.overlay_pass.take() {
                self.gl.delete_program(Some(&p.program));
            }
            // Drop vello_gpu renderer & resources so all internal GL objects are RAII-deleted.
            drop(self.resources.take());
            drop(self.renderer.take());
        }
    }

    impl Drop for WebGl2Backend {
        fn drop(&mut self) {
            self.destroy_gl_resources();
        }
    }

    fn bind_color_target(gl: &WebGl2RenderingContext, fbo: &WebGlFramebuffer, tex: &WebGlTexture, w: u16, h: u16) {
        gl.bind_framebuffer(WebGl2RenderingContext::FRAMEBUFFER, Some(fbo));
        gl.framebuffer_texture_2d(
            WebGl2RenderingContext::FRAMEBUFFER,
            WebGl2RenderingContext::COLOR_ATTACHMENT0,
            WebGl2RenderingContext::TEXTURE_2D,
            Some(tex),
            0,
        );
        gl.framebuffer_renderbuffer(
            WebGl2RenderingContext::FRAMEBUFFER,
            WebGl2RenderingContext::DEPTH_ATTACHMENT,
            WebGl2RenderingContext::RENDERBUFFER,
            None,
        );
        gl.viewport(0, 0, i32::from(w), i32::from(h));
    }
}

#[cfg(all(feature = "gpu", target_arch = "wasm32"))]
pub(crate) use webgl::PendingGpuKind;
#[cfg(all(feature = "gpu", target_arch = "wasm32"))]
pub use webgl::WebGl2Backend;
